import Foundation
import Darwin

/// An in-process PTP/IP camera simulator. Port of ptp-core/.../demo/DemoPtpServer.kt.
public final class DemoPtpServer {
    private var listenerFD: Int32 = -1
    private let runningLock = NSLock()
    private var running = true
    private var connectionCounter: Int64 = 0
    private let lock = NSRecursiveLock()
    private let eventWriteLock = NSRecursiveLock()

    private var objects: [Int: DemoObject] = [:]
    private var vendorEvents: [PtpEventRecord] = []
    private var eventMonitors: [SocketChannel] = []
    private var nextHandle = 1
    private var pendingCommand: Session?
    private var activeSession: Session?

    // Test hooks. They are consumed by the next matching request.
    public var failNextInit = false
    public var sessionAlreadyOpenOnce = false
    public var busyNextCommand = false
    public var partialUnsupported = false
    public var dropNextPartialAfterBytes: Int64 = -1
    public var strictPartialLimit = false
    public var lastSessionOpenCount = 0
    public private(set) var pairingMode = false
    public private(set) var paired = false
    public private(set) var pairingCompleteCount = 0

    public let pairingCode = "1472"

    public let port: Int
    public let host = "127.0.0.1"

    public var connectionCount: Int64 {
        runningLock.lock(); defer { runningLock.unlock() }
        return connectionCounter
    }

    public init(requestedPort: Int = 0, initialObjects: Int = 120, rejectGuid: [UInt8]? = nil) throws {
        self.rejectGuid = rejectGuid
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw PtpIOError("demo server socket() failed: errno \(errno)") }
        listenerFD = fd
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        #if canImport(Darwin)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(requestedPort).bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bindResult != 0 {
            let e = errno
            _ = Darwin.close(fd)
            listenerFD = -1
            throw PtpIOError("demo server bind failed: errno \(e)")
        }
        if Darwin.listen(fd, 16) != 0 {
            let e = errno
            _ = Darwin.close(fd)
            listenerFD = -1
            throw PtpIOError("demo server listen failed: errno \(e)")
        }
        var bound = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getsockname(fd, sa, &boundLen)
            }
        }
        self.port = Int(UInt16(bigEndian: bound.sin_port))
        for _ in 0..<initialObjects {
            _ = try addObjectInternal(name: nil, forceProtected: nil, requestedExt: nil)
        }
    }

    private let rejectGuid: [UInt8]?

    // MARK: - Public controls

    @discardableResult
    public func start() -> DemoPtpServer {
        let t = Thread { [weak self] in self?.acceptLoop() }
        t.name = "demo-ptp-accept"
        t.start()
        return self
    }

    public func snapshotObjects() -> [DemoObject] {
        lock.lock(); defer { lock.unlock() }
        return objects.keys.sorted().compactMap { objects[$0] }
    }

    public func snapshotHandles() -> [Int] {
        lock.lock(); defer { lock.unlock() }
        return objects.keys.sorted()
    }

    public func snapshotVendorEvents() -> [PtpEventRecord] {
        lock.lock(); defer { lock.unlock() }
        return vendorEvents
    }

    @discardableResult
    public func addPhoto(name: String? = nil, ext: String = "JPG", forceProtected: Bool? = nil) throws -> Int {
        try addObjectInternal(name: name, forceProtected: forceProtected, requestedExt: ext)
    }

    public func setProtected(handle: Int, protected: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard let old = objects[handle] else { return }
        objects[handle] = old.withProtection(protected ? 1 : 0)
    }

    public func queueVendorEvent(code: Int, param: Int64) {
        lock.lock(); defer { lock.unlock() }
        vendorEvents.append(PtpEventRecord(code: code, param: param))
    }

    public func pushEvent(code: Int, _ params: Int64...) {
        let writer = LeWriter().u16(code).u32(0)
        for p in params { writer.u32(p) }
        let payload = writer.toBytes()
        lock.lock()
        let targets = eventMonitors
        lock.unlock()
        for out in targets {
            eventWriteLock.lock()
            try? PtpPackets.write(out, type: Ptp.PACKET_EVENT, payload: payload)
            eventWriteLock.unlock()
        }
    }

    @discardableResult
    public func simulateCapture(ext: String = "JPG") throws -> Int {
        let handle = try addPhoto(ext: ext)
        queueVendorEvent(code: Ptp.EVENT_OBJECT_ADDED, param: Int64(handle))
        pushEvent(code: Ptp.EVENT_OBJECT_ADDED, Int64(handle))
        return handle
    }

    public func forceDisconnectClients() {
        let s = activeSession
        s?.closeQuietly()
        lock.lock()
        let monitors = eventMonitors
        eventMonitors = []
        lock.unlock()
        for out in monitors { out.close() }
    }

    private func isRunning() -> Bool {
        runningLock.lock(); defer { runningLock.unlock() }
        return running
    }

    private func addObjectInternal(name: String?, forceProtected: Bool?, requestedExt: String?) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        let handle = nextHandle
        nextHandle += 1
        let ext = requestedExt ?? DemoPtpServer.FORMAT_CYCLE[(handle - 1) % DemoPtpServer.FORMAT_CYCLE.count]
        let fileName: String
        if let name = name {
            fileName = name
        } else {
            let padded = String(format: "%04d", handle)
            fileName = "DSC_\(padded).\(ext)"
        }
        let format: Int
        switch ext {
        case "JPG", "JPEG": format = Ptp.FORMAT_EXIF_JPEG
        case "NEF": format = Ptp.FORMAT_NEF
        case "HEIF", "HEIC": format = Ptp.FORMAT_HEIF
        case "MOV": format = Ptp.FORMAT_MOV
        case "MP4": format = Ptp.FORMAT_MP4
        default: format = Ptp.FORMAT_EXIF_JPEG
        }
        let size: Int64
        switch ext {
        case "NEF": size = 620_000 + Int64(handle % 5) * 30_000
        case "HEIF", "HEIC": size = 140_000 + Int64(handle % 3) * 12_000
        case "MOV": size = 2_600_000
        case "MP4": size = 4_000_000
        default: size = 180_000 + Int64(handle % 7) * 15_000
        }
        let protected = forceProtected ?? (handle % 17 == 0)
        let captureDate = DemoPtpServer.captureFormatter.string(
            from: DemoPtpServer.baseTime.addingTimeInterval(Double(handle) * 7 * 60)
        )
        let isVideo = DemoPtpServer.VIDEO_EXTS.contains(ext)
        objects[handle] = DemoObject(
            handle: handle,
            storageId: DemoPtpServer.CARD_STORAGE_ID,
            name: fileName,
            ext: ext,
            format: format,
            protection: protected ? 1 : 0,
            size: size,
            captureDate: captureDate,
            width: isVideo ? 3840 : 5568,
            height: isVideo ? 2160 : 3712
        )
        return handle
    }

    // MARK: - Accept loop

    private func acceptLoop() {
        while isRunning() {
            var pfd = pollfd(fd: listenerFD, events: Int16(POLLIN), revents: 0)
            let pr = poll(&pfd, 1, 200)
            if pr <= 0 { continue }
            let cfd = Darwin.accept(listenerFD, nil, nil)
            if cfd < 0 { continue }
            var tv = timeval(tv_sec: 15, tv_usec: 0)
            _ = setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            let channel = SocketChannel(acceptedFD: cfd)
            do {
                let first = try PtpPackets.read(channel)
                switch first.type {
                case Ptp.PACKET_INIT_COMMAND_REQUEST:
                    try handleInitCommand(channel, first.payload)
                case Ptp.PACKET_INIT_EVENT_REQUEST:
                    try handleInitEvent(channel, first.payload)
                default:
                    channel.close()
                }
            } catch {
                channel.close()
            }
        }
    }

    private func handleInitCommand(_ channel: SocketChannel, _ payload: [UInt8]) throws {
        let requestedGuid = Array(payload.prefix(16))
        var reject = failNextInit
        if let rg = rejectGuid, rg != requestedGuid { reject = true }
        if failNextInit { failNextInit = false }
        if reject {
            try PtpPackets.write(channel, type: Ptp.PACKET_INIT_FAIL, payload: LeWriter().u32(1).toBytes())
            channel.close()
            return
        }
        lock.lock()
        activeSession?.closeQuietly()
        eventMonitors.removeAll()
        lock.unlock()
        runningLock.lock()
        connectionCounter += 1
        let conn = connectionCounter
        runningLock.unlock()
        let session = Session(connectionNumber: conn, command: channel)
        pendingCommand = session
        activeSession = session
        let ack = LeWriter()
            .u32(conn)
            .write(DemoPtpServer.CAMERA_GUID)
            .write(Array(DemoPtpServer.CAMERA_NAME.data(using: .utf16LittleEndian) ?? Data()))
            .u16(0)
            .toBytes()
        try PtpPackets.write(channel, type: Ptp.PACKET_INIT_COMMAND_ACK, payload: ack)
    }

    private func handleInitEvent(_ channel: SocketChannel, _ payload: [UInt8]) throws {
        let conn: Int64 = payload.count >= 4 ? ((try? LeReader(payload).u32()) ?? -1) : -1
        guard let pending = pendingCommand, pending.connectionNumber == conn else {
            try PtpPackets.write(channel, type: Ptp.PACKET_INIT_FAIL, payload: LeWriter().u32(1).toBytes())
            channel.close()
            return
        }
        pendingCommand = nil
        pending.event = channel
        try channel.setReadTimeout(ms: 0)
        lock.lock()
        eventMonitors.append(channel)
        lock.unlock()
        try PtpPackets.write(channel, type: Ptp.PACKET_INIT_EVENT_ACK, payload: [])
        let t = Thread { [weak self] in self?.runCommandLoop(pending) }
        t.name = "demo-ptp-session-\(pending.connectionNumber)"
        t.start()
    }

    // MARK: - Command loop

    private struct DropConnection: Error {}

    private func runCommandLoop(_ session: Session) {
        defer {
            session.closeQuietly()
            lock.lock()
            if let ev = session.event, let idx = eventMonitors.firstIndex(where: { $0 === ev }) {
                eventMonitors.remove(at: idx)
            }
            lock.unlock()
        }
        while isRunning() && !session.command.isClosed {
            do {
                let packet = try PtpPackets.read(session.command)
                if packet.type != Ptp.PACKET_COMMAND_REQUEST { continue }
                let r = LeReader(packet.payload)
                _ = try r.u32()
                let opcode = try r.u16()
                let tx = try r.u32()
                var params: [Int64] = []
                while r.remaining >= 4 { params.append(try r.u32()) }

                if busyNextCommand {
                    busyNextCommand = false
                    sendResponse(session, opcode, tx, Ptp.RESP_DEVICE_BUSY)
                    continue
                }
                do {
                    try handleCommand(session, opcode: opcode, tx: tx, params: params)
                } catch let d as DropConnection {
                    throw d
                } catch let e as PtpException {
                    sendResponse(session, opcode, tx, e.code)
                    continue
                }
                sendResponse(session, opcode, tx, Ptp.RESP_OK)
            } catch let d as DropConnection {
                _ = d // Simulated Wi-Fi loss: close without END_DATA or response.
                break
            } catch {
                break
            }
        }
    }

    private func param(_ params: [Int64], _ index: Int, default def: Int64? = nil, error: Int) throws -> Int64 {
        if index < params.count { return params[index] }
        if let def = def { return def }
        throw PtpException(error)
    }

    private func handleCommand(_ session: Session, opcode: Int, tx: Int64, params: [Int64]) throws {
        switch opcode {
        case Ptp.OP_OPEN_SESSION:
            if sessionAlreadyOpenOnce {
                sessionAlreadyOpenOnce = false
                throw PtpException(Ptp.RESP_SESSION_ALREADY_OPEN)
            }
            lock.lock()
            lastSessionOpenCount += 1
            lock.unlock()
        case Ptp.OP_CLOSE_SESSION:
            break
        case Ptp.OP_GET_DEVICE_INFO:
            sendData(session, opcode, tx, deviceInfoBytes())
        case Ptp.OP_GET_STORAGE_IDS:
            sendData(session, opcode, tx, LeWriter().u32(2).u32(DemoPtpServer.CARD_STORAGE_ID).u32(DemoPtpServer.SDRAM_STORAGE_ID).toBytes())
        case Ptp.OP_NIKON_STORAGE_IDS:
            sendData(session, opcode, tx, LeWriter().u32(1).u32(DemoPtpServer.CARD_STORAGE_ID).toBytes())
        case Ptp.OP_GET_STORAGE_INFO:
            let sid = try param(params, 0, error: Ptp.RESP_INVALID_STORAGE_ID)
            sendData(session, opcode, tx, storageInfoBytes(sid))
        case Ptp.OP_GET_OBJECT_HANDLES:
            let sid = try param(params, 0, error: Ptp.RESP_INVALID_STORAGE_ID)
            if sid != DemoPtpServer.CARD_STORAGE_ID && sid != DemoPtpServer.SDRAM_STORAGE_ID {
                throw PtpException(Ptp.RESP_INVALID_STORAGE_ID)
            }
            lock.lock()
            let handles: [Int] = sid == DemoPtpServer.SDRAM_STORAGE_ID ? [] : objects.keys.sorted()
            lock.unlock()
            let w = LeWriter().u32(Int64(handles.count))
            for h in handles { w.u32(Int64(h)) }
            sendData(session, opcode, tx, w.toBytes())
        case Ptp.OP_GET_OBJECT_INFO:
            let handle = Int(truncatingIfNeeded: try param(params, 0, error: Ptp.RESP_INVALID_OBJECT_HANDLE))
            lock.lock()
            let obj = objects[handle]
            lock.unlock()
            guard let obj = obj else { throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE) }
            sendData(session, opcode, tx, objectInfoBytes(obj))
        case Ptp.OP_GET_THUMB:
            let handle = Int(truncatingIfNeeded: try param(params, 0, error: Ptp.RESP_INVALID_OBJECT_HANDLE))
            lock.lock()
            let exists = objects[handle] != nil
            lock.unlock()
            guard exists else { throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE) }
            sendData(session, opcode, tx, DemoMedia.THUMB_JPEG)
        case Ptp.OP_NIKON_LARGE_THUMB:
            let handle = Int(truncatingIfNeeded: try param(params, 0, error: Ptp.RESP_INVALID_OBJECT_HANDLE))
            lock.lock()
            let exists = objects[handle] != nil
            lock.unlock()
            guard exists else { throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE) }
            sendData(session, opcode, tx, DemoMedia.LARGE_JPEG)
        case Ptp.OP_GET_OBJECT:
            let handle = Int(truncatingIfNeeded: try param(params, 0, error: Ptp.RESP_INVALID_OBJECT_HANDLE))
            lock.lock()
            let obj = objects[handle]
            lock.unlock()
            guard let obj = obj else { throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE) }
            try sendObjectRange(session, opcode, tx, obj, offset: 0, length: obj.size, allowDrop: false)
        case Ptp.OP_GET_PARTIAL_OBJECT:
            let handle = Int(truncatingIfNeeded: try param(params, 0, error: Ptp.RESP_INVALID_OBJECT_HANDLE))
            let offset = try param(params, 1, default: 0, error: Ptp.RESP_INVALID_PARAMETER)
            let maxLen = try param(params, 2, default: 0, error: Ptp.RESP_INVALID_PARAMETER)
            lock.lock()
            let obj = objects[handle]
            lock.unlock()
            guard let obj = obj else { throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE) }
            if offset >= obj.size { throw PtpException(Ptp.RESP_INVALID_PARAMETER) }
            var len = min(maxLen, obj.size - offset)
            if strictPartialLimit { len = min(len, 64 * 1024) }
            try sendObjectRange(session, opcode, tx, obj, offset: offset, length: len, allowDrop: true)
        case Ptp.OP_NIKON_GET_EVENT:
            lock.lock()
            let count = min(vendorEvents.count, 128)
            let w = LeWriter().u16(count)
            if count > 0 {
                for _ in 0..<count {
                    let e = vendorEvents.removeFirst()
                    w.u16(e.code).u32(e.param)
                }
            }
            let bytes = w.toBytes()
            lock.unlock()
            sendData(session, opcode, tx, bytes)
        case Ptp.OP_NIKON_PAIRING_MODE:
            let mode = try param(params, 0, error: Ptp.RESP_INVALID_PARAMETER)
            if mode != 9 && mode != 13 { throw PtpException(Ptp.RESP_INVALID_PARAMETER) }
            lock.lock()
            pairingMode = (mode == 9)
            lock.unlock()
        case Ptp.OP_NIKON_GET_PAIRING_CODE:
            if !pairingMode { throw PtpException(Ptp.RESP_GENERAL_ERROR) }
            sendData(session, opcode, tx, pairingCodePayload())
        case Ptp.OP_NIKON_COMPLETE_PAIRING:
            let decision = try param(params, 0, error: Ptp.RESP_INVALID_PARAMETER)
            if decision != Int64(Ptp.RESP_OK) { throw PtpException(Ptp.RESP_INVALID_PARAMETER) }
            lock.lock()
            if !paired { pairingCompleteCount += 1 }
            paired = true
            pairingMode = false
            lock.unlock()
        case Ptp.OP_DELETE_OBJECT:
            let handle = Int(truncatingIfNeeded: try param(params, 0, error: Ptp.RESP_INVALID_OBJECT_HANDLE))
            lock.lock()
            guard let obj = objects[handle] else {
                lock.unlock()
                throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE)
            }
            if obj.protection != 0 {
                lock.unlock()
                throw PtpException(Ptp.RESP_OBJECT_WRITE_PROTECTED)
            }
            objects.removeValue(forKey: handle)
            lock.unlock()
            queueVendorEvent(code: Ptp.EVENT_OBJECT_REMOVED, param: Int64(handle))
            pushEvent(code: Ptp.EVENT_OBJECT_REMOVED, Int64(handle))
        case Ptp.OP_SET_OBJECT_PROTECTION:
            let handle = Int(truncatingIfNeeded: try param(params, 0, error: Ptp.RESP_INVALID_OBJECT_HANDLE))
            let value = Int(truncatingIfNeeded: try param(params, 1, default: 0, error: Ptp.RESP_INVALID_PARAMETER))
            setProtected(handle: handle, protected: value != 0)
        default:
            throw PtpException(Ptp.RESP_OPERATION_NOT_SUPPORTED)
        }
    }

    private func sendResponse(_ session: Session, _ opcode: Int, _ tx: Int64, _ code: Int) {
        let payload = LeWriter().u16(code).u32(tx).toBytes()
        session.writeLock.lock()
        try? PtpPackets.write(session.command, type: Ptp.PACKET_COMMAND_RESPONSE, payload: payload)
        session.writeLock.unlock()
    }

    private func sendData(_ session: Session, _ opcode: Int, _ tx: Int64, _ data: [UInt8]) {
        session.writeLock.lock()
        defer { session.writeLock.unlock() }
        do {
            try PtpPackets.write(session.command, type: Ptp.PACKET_START_DATA,
                                 payload: LeWriter().u32(tx).u64(Int64(data.count)).toBytes())
            if data.isEmpty {
                try PtpPackets.write(session.command, type: Ptp.PACKET_END_DATA, payload: LeWriter().u32(tx).toBytes())
                return
            }
            var offset = 0
            while offset < data.count {
                let n = min(64 * 1024, data.count - offset)
                let last = offset + n >= data.count
                var packet = LeWriter().u32(tx).toBytes()
                packet.append(contentsOf: data[offset..<(offset + n)])
                try PtpPackets.write(session.command, type: last ? Ptp.PACKET_END_DATA : Ptp.PACKET_DATA, payload: packet)
                offset += n
            }
        } catch {
            // Broken pipe: the command loop will notice on its next read.
        }
    }

    /// Streams generated object bytes in [offset, offset+length). If a drop fault is armed, sends
    /// the configured prefix and throws DropConnection without END_DATA or a response.
    private func sendObjectRange(_ session: Session, _ opcode: Int, _ tx: Int64, _ obj: DemoObject,
                                 offset: Int64, length: Int64, allowDrop: Bool) throws {
        var dropAt: Int64 = -1
        if allowDrop && dropNextPartialAfterBytes >= 0 {
            let v = dropNextPartialAfterBytes
            dropNextPartialAfterBytes = -1
            dropAt = min(v, length)
        }
        session.writeLock.lock()
        defer { session.writeLock.unlock() }
        try PtpPackets.write(session.command, type: Ptp.PACKET_START_DATA,
                             payload: LeWriter().u32(tx).u64(length).toBytes())
        var sent: Int64 = 0
        let packetSize: Int64 = 64 * 1024
        if dropAt >= 0 {
            let toSend = min(dropAt, length)
            while sent < toSend {
                let n = Int(min(packetSize, toSend - sent))
                var payload = LeWriter().u32(tx).toBytes()
                payload.append(contentsOf: DemoMedia.range(obj, offset: offset + sent, length: n))
                try PtpPackets.write(session.command, type: Ptp.PACKET_DATA, payload: payload)
                sent += Int64(n)
            }
            throw DropConnection()
        }
        if length == 0 {
            try PtpPackets.write(session.command, type: Ptp.PACKET_END_DATA, payload: LeWriter().u32(tx).toBytes())
            return
        }
        while sent < length {
            let n = Int(min(packetSize, length - sent))
            let last = sent + Int64(n) >= length
            var payload = LeWriter().u32(tx).toBytes()
            payload.append(contentsOf: DemoMedia.range(obj, offset: offset + sent, length: n))
            try PtpPackets.write(session.command, type: last ? Ptp.PACKET_END_DATA : Ptp.PACKET_DATA, payload: payload)
            sent += Int64(n)
        }
    }

    // MARK: - Dataset builders

    private func pairingCodePayload() -> [UInt8] {
        let digits = pairingCode.compactMap { $0.wholeNumberValue }.map { UInt8($0) }
        var payload = [UInt8](repeating: 0, count: 20 + digits.count)
        payload[16] = UInt8(digits.count & 0xFF)
        payload[17] = UInt8((digits.count >> 8) & 0xFF)
        for (i, d) in digits.enumerated() { payload[20 + i] = d }
        return payload
    }

    private func writeU16Array(_ w: LeWriter, _ values: [Int]) {
        w.u32(Int64(values.count))
        for v in values { w.u16(v) }
    }

    private func deviceInfoBytes() -> [UInt8] {
        let w = LeWriter()
            .u16(100)
            .u32(10)
            .u16(100)
            .ptpString("Z50II Connect demo camera")
            .u16(0)
        var ops = [
            Ptp.OP_GET_DEVICE_INFO, Ptp.OP_OPEN_SESSION, Ptp.OP_CLOSE_SESSION,
            Ptp.OP_GET_STORAGE_IDS, Ptp.OP_GET_STORAGE_INFO, Ptp.OP_GET_OBJECT_HANDLES,
            Ptp.OP_GET_OBJECT_INFO, Ptp.OP_GET_OBJECT, Ptp.OP_GET_THUMB,
            Ptp.OP_SET_OBJECT_PROTECTION, Ptp.OP_NIKON_GET_EVENT, Ptp.OP_NIKON_LARGE_THUMB,
            Ptp.OP_NIKON_STORAGE_IDS, Ptp.OP_NIKON_PAIRING_MODE,
            Ptp.OP_NIKON_GET_PAIRING_CODE, Ptp.OP_NIKON_COMPLETE_PAIRING,
        ]
        if !partialUnsupported { ops.append(Ptp.OP_GET_PARTIAL_OBJECT) }
        writeU16Array(w, ops)
        writeU16Array(w, [
            Ptp.EVENT_OBJECT_ADDED, Ptp.EVENT_OBJECT_REMOVED, Ptp.EVENT_OBJECT_INFO_CHANGED,
            Ptp.EVENT_STORE_ADDED, Ptp.EVENT_STORE_REMOVED, Ptp.EVENT_DEVICE_PROP_CHANGED,
            Ptp.EVENT_OBJECT_ADDED_IN_SDRAM, Ptp.EVENT_NIKON_OBJECT_ADDED_VARIANT,
        ])
        writeU16Array(w, [])
        writeU16Array(w, [Ptp.FORMAT_EXIF_JPEG, Ptp.FORMAT_NEF, Ptp.FORMAT_MOV])
        writeU16Array(w, [Ptp.FORMAT_EXIF_JPEG, Ptp.FORMAT_NEF, Ptp.FORMAT_HEIF, Ptp.FORMAT_MOV, Ptp.FORMAT_MP4])
        w.ptpString("NIKON CORPORATION")
            .ptpString("NIKON Z 50II")
            .ptpString("C 1.11")
            .ptpString("DEMO00000001")
        return w.toBytes()
    }

    private func storageInfoBytes(_ storageId: Int64) -> [UInt8] {
        let w = LeWriter()
        if storageId == DemoPtpServer.SDRAM_STORAGE_ID {
            w.u16(4).u16(0).u16(0).u64(64 * 1024 * 1024).u64(64 * 1024 * 1024).u32(0)
                .ptpString("SDRAM").ptpString("")
        } else {
            w.u16(2).u16(2).u16(0)
                .u64(128 * 1024 * 1024 * 1024)
                .u64(48 * 1024 * 1024 * 1024)
                .u32(8453)
                .ptpString("SD card")
                .ptpString("Z50II-128G")
        }
        return w.toBytes()
    }

    private func objectInfoBytes(_ obj: DemoObject) -> [UInt8] {
        let w = LeWriter()
            .u32(obj.storageId)
            .u16(obj.format)
            .u16(obj.protection)
            .u32(obj.size)
            .u16(Ptp.FORMAT_EXIF_JPEG)
            .u32(Int64(DemoMedia.THUMB_JPEG.count))
            .u32(160)
            .u32(120)
            .u32(Int64(obj.width))
            .u32(Int64(obj.height))
            .u32(0) // image bit depth
            .u32(0) // parent
            .u16(0) // association type
            .u32(0) // association desc
            .u32(Int64(obj.handle))
            .ptpString(obj.name)
            .ptpString(obj.captureDate)
            .ptpString(obj.captureDate)
            .ptpString("")
        return w.toBytes()
    }

    // MARK: - Close

    public func close() {
        runningLock.lock()
        if !running {
            runningLock.unlock()
            return
        }
        running = false
        runningLock.unlock()
        if listenerFD >= 0 {
            _ = Darwin.close(listenerFD)
            listenerFD = -1
        }
        activeSession?.closeQuietly()
        pendingCommand?.closeQuietly()
    }

    // MARK: - Types

    private final class Session {
        let connectionNumber: Int64
        let command: SocketChannel
        var event: SocketChannel?
        let writeLock = NSRecursiveLock()

        init(connectionNumber: Int64, command: SocketChannel) {
            self.connectionNumber = connectionNumber
            self.command = command
        }

        func closeQuietly() {
            command.close()
            event?.close()
        }
    }

    public struct DemoObject: Equatable {
        public let handle: Int
        public let storageId: Int64
        public let name: String
        public let ext: String
        public let format: Int
        public let protection: Int
        public let size: Int64
        public let captureDate: String
        public let width: Int
        public let height: Int

        func withProtection(_ p: Int) -> DemoObject {
            DemoObject(handle: handle, storageId: storageId, name: name, ext: ext, format: format,
                       protection: p, size: size, captureDate: captureDate, width: width, height: height)
        }
    }

    public struct PtpEventRecord: Equatable {
        public let code: Int
        public let param: Int64

        public init(code: Int, param: Int64) {
            self.code = code
            self.param = param
        }
    }

    public static let CARD_STORAGE_ID: Int64 = 0x00010001
    public static let SDRAM_STORAGE_ID: Int64 = 0xFFFFFFFF
    public static let CAMERA_GUID: [UInt8] = [
        0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x12,
        0x34, 0x56, 0x78, 0x01, 0x02, 0x03, 0x04, 0x05,
    ]
    private static let CAMERA_NAME = "NIKON Z 50II"
    private static let baseTime: Date = {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 12; comps.day = 1
        comps.hour = 8; comps.minute = 0; comps.second = 30
        return Calendar.current.date(from: comps) ?? Date(timeIntervalSince1970: 0)
    }()
    private static let captureFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        return f
    }()
    private static let FORMAT_CYCLE: [String] = [
        "JPG", "JPG", "JPG", "JPG", "JPG", "JPG", "JPG", "JPG", "JPG", "JPG",
        "JPG", "NEF", "NEF", "NEF", "NEF", "JPG", "HEIF", "MOV", "JPG", "MP4",
    ]
    private static let VIDEO_EXTS: Set<String> = ["MOV", "MP4"]
}

public enum DemoMedia {
    /// Smallest valid 1x1 JPEG, enough for tests that verify JPEG decoding.
    public static let THUMB_JPEG: [UInt8] = [
        0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46,
        0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00,
        0xFF, 0xDB, 0x00, 0x43, 0x00,
        0x08, 0x06, 0x06, 0x07, 0x06, 0x05, 0x08, 0x07, 0x07, 0x07, 0x09, 0x09, 0x08,
        0x0A, 0x0C, 0x14, 0x0D, 0x0C, 0x0B, 0x0B, 0x0C, 0x19, 0x12, 0x13, 0x0F, 0x14,
        0x1D, 0x1A, 0x1F, 0x1E, 0x1D, 0x1A, 0x1C, 0x1C, 0x20, 0x24, 0x2E, 0x27, 0x20,
        0x22, 0x2C, 0x23, 0x1C, 0x1C, 0x28, 0x37, 0x29, 0x2C, 0x30, 0x31, 0x34, 0x34,
        0x34, 0x1F, 0x27, 0x39, 0x3D, 0x38, 0x32, 0x3C, 0x2E, 0x33, 0x34, 0x32,
        0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01,
        0x01, 0x11, 0x00,
        0xFF, 0xC4, 0x00, 0x1F, 0x00, 0x00, 0x01, 0x05, 0x01, 0x01,
        0x01, 0x01, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B,
        0xFF, 0xC4, 0x00, 0xB5, 0x10, 0x00, 0x02, 0x01, 0x03,
        0x03, 0x02, 0x04, 0x03, 0x05, 0x05, 0x04, 0x04, 0x00, 0x00, 0x01, 0x7D,
        0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06,
        0x13, 0x51, 0x61, 0x07, 0x22, 0x71, 0x14, 0x32, 0x81, 0x91,
        0xA1, 0x08, 0x23, 0x42, 0xB1, 0xC1, 0x15, 0x52,
        0xD1, 0xF0, 0x24, 0x33, 0x62, 0x72, 0x82, 0x09,
        0x0A, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2A,
        0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47,
        0x48, 0x49, 0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5A, 0x63,
        0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6A, 0x73, 0x74, 0x75, 0x76, 0x77,
        0x78, 0x79, 0x7A, 0x83, 0x84, 0x85, 0x86,
        0x87, 0x88, 0x89, 0x8A, 0x92,
        0x93, 0x94, 0x95, 0x96, 0x97,
        0x98, 0x99, 0x9A, 0xA2, 0xA3,
        0xA4, 0xA5, 0xA6, 0xA7, 0xA8,
        0xA9, 0xAA, 0xB2, 0xB3, 0xB4,
        0xB5, 0xB6, 0xB7, 0xB8, 0xB9,
        0xBA, 0xC2, 0xC3, 0xC4, 0xC5,
        0xC6, 0xC7, 0xC8, 0xC9, 0xCA,
        0xD2, 0xD3, 0xD4, 0xD5, 0xD6,
        0xD7, 0xD8, 0xD9, 0xDA, 0xE1,
        0xE2, 0xE3, 0xE4, 0xE5, 0xE6,
        0xE7, 0xE8, 0xE9, 0xEA, 0xF1,
        0xF2, 0xF3, 0xF4, 0xF5, 0xF6,
        0xF7, 0xF8, 0xF9, 0xFA,
        0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F,
        0x00, 0xD2, 0xCF, 0x20, 0xFF, 0xD9,
    ]

    public static let LARGE_JPEG: [UInt8] = THUMB_JPEG + (0..<4096).map { UInt8(0x20 + ($0 & 0x3F)) }

    /// Deterministic bytes with file-signature headers so integrity checks are meaningful.
    public static func range(_ obj: DemoPtpServer.DemoObject, offset: Int64, length: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: length)
        let header: [UInt8]
        switch obj.ext {
        case "JPG", "JPEG": header = [0xFF, 0xD8, 0xFF, 0xE0]
        case "NEF": header = [0x49, 0x49, 0x2A, 0x00]
        case "HEIF", "HEIC": header = [0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63]
        case "MOV": header = [0x00, 0x00, 0x00, 0x14, 0x66, 0x74, 0x79, 0x70, 0x71, 0x74, 0x20, 0x20]
        case "MP4": header = [0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6D, 0x70, 0x34, 0x32]
        default: header = []
        }
        for i in 0..<length {
            let pos = offset + Int64(i)
            if pos < Int64(header.count) {
                out[i] = header[Int(pos)]
            } else if obj.ext == "JPG" && pos == obj.size - 2 {
                out[i] = 0xFF
            } else if obj.ext == "JPG" && pos == obj.size - 1 {
                out[i] = 0xD9
            } else {
                out[i] = UInt8(truncatingIfNeeded: Int64(obj.handle) * 31 + pos * 17)
            }
        }
        return out
    }
}