import Foundation

/// Blocking PTP/IP client for Nikon Z-series bodies. Port of ptp-core/.../PtpIpClient.kt.
///
/// A single recursive lock serialises every command transaction, matching the camera's single
/// command channel. The event socket has its own reader thread and never issues commands.
public final class PtpIpClient {
    public let host: String
    public let port: Int
    private let friendlyName: String
    private let guid: [UInt8]
    private let connectTimeoutMs: Int
    private let readTimeoutMs: Int
    private let onEvent: (PtpEvent) -> Void
    private let onDisconnect: (Error?) -> Void

    private let lock = NSRecursiveLock()
    private let stateLock = NSLock()
    private var closed = false
    private var eventThreadStarted = false
    private var disconnectNotified = false

    private var commandSocket: SocketChannel?
    private var eventSocket: SocketChannel?
    private var cmdIO: SocketChannel?
    private var eventIO: SocketChannel?
    private var eventWriteLock = NSLock()

    private var nextTransactionId = 1
    private var sessionOpen = false

    public private(set) var initAck: PtpInitAck?

    public var isClosed: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return closed
    }

    public var isSessionOpen: Bool { sessionOpen && !isClosed }

    public var eventsAvailable: Bool {
        stateLock.lock()
        let started = eventThreadStarted
        stateLock.unlock()
        return started && eventSocket?.isClosed == false
    }

    public init(
        host: String,
        port: Int = Ptp.DEFAULT_PORT,
        friendlyName: String = "Z50II Connect",
        guid: [UInt8] = PtpIpClient.DEFAULT_GUID,
        connectTimeoutMs: Int = 5_000,
        readTimeoutMs: Int = 20_000,
        onEvent: @escaping (PtpEvent) -> Void = { _ in },
        onDisconnect: ((Error?) -> Void)? = nil
    ) {
        self.host = host
        self.port = port
        self.friendlyName = friendlyName
        self.guid = guid
        self.connectTimeoutMs = connectTimeoutMs
        self.readTimeoutMs = readTimeoutMs
        self.onEvent = onEvent
        self.onDisconnect = onDisconnect ?? { _ in }
    }

    // MARK: - Connect

    @discardableResult
    public func connect() throws -> PtpInitAck {
        if isClosed { throw PtpIOError("Client already closed") }
        let control = SocketChannel()
        try control.connect(host: host, port: port, connectTimeoutMs: connectTimeoutMs, readTimeoutMs: readTimeoutMs)
        // Nikon firmware drops connections that send PTP/IP data immediately after SYN-ACK.
        Thread.sleep(forTimeInterval: 0.35)
        commandSocket = control
        cmdIO = control

        // Init_Command_Request: 16-byte GUID + UTF-16LE friendly name + u16 0 + u32 0x00010000.
        var guid16 = [UInt8](repeating: 0, count: 16)
        for i in 0..<min(16, guid.count) { guid16[i] = guid[i] }
        let nameBytes = Array(friendlyName.data(using: .utf16LittleEndian) ?? Data())
        let initPayload = LeWriter()
            .write(guid16)
            .write(nameBytes)
            .u16(0)
            .u32(0x00010000)
            .toBytes()
        try PtpPackets.write(control, type: Ptp.PACKET_INIT_COMMAND_REQUEST, payload: initPayload)
        let ackPacket = try PtpPackets.read(control)
        if ackPacket.type == Ptp.PACKET_INIT_FAIL {
            let code = ackPacket.payload.count >= 4 ? Int(Int32(truncatingIfNeeded: (try? LeReader(ackPacket.payload).u32()) ?? -1)) : -1
            throw PtpIpException(packetType: ackPacket.type, errorCode: code, message: "相机拒绝 PTP/IP 初始化（错误码 \(code)）")
        }
        if ackPacket.type != Ptp.PACKET_INIT_COMMAND_ACK {
            throw PtpIpException(packetType: ackPacket.type, errorCode: -1, message: "相机返回了意外的握手包类型 \(ackPacket.type)")
        }
        let ar = LeReader(ackPacket.payload)
        let connNumber = try ar.u32()
        var camGuid = try ar.bytes(min(16, max(0, ar.remaining)))
        if camGuid.count < 16 { camGuid += [UInt8](repeating: 0, count: 16 - camGuid.count) }
        let camName = try PtpIpClient.readNullTerminatedUtf16(ar)
        let ack = PtpInitAck(connectionNumber: connNumber, cameraGuid: camGuid, cameraName: camName)
        initAck = ack

        // Init_Event_Request on a second TCP connection. Best effort.
        let evt = SocketChannel()
        do {
            try evt.connect(host: host, port: port, connectTimeoutMs: connectTimeoutMs, readTimeoutMs: 8_000)
            Thread.sleep(forTimeInterval: 0.35)
            try PtpPackets.write(evt, type: Ptp.PACKET_INIT_EVENT_REQUEST, payload: LeWriter().u32(connNumber).toBytes())
            let eventAck = try PtpPackets.read(evt)
            if eventAck.type != Ptp.PACKET_INIT_EVENT_ACK {
                throw PtpIpException(packetType: eventAck.type, errorCode: -1, message: "事件通道握手失败：包类型 \(eventAck.type)")
            }
            try evt.setReadTimeout(ms: 0)
            eventSocket = evt
            eventIO = evt
            startEventReader(evt)
        } catch {
            if isClosed { throw error }
            evt.close()
            eventSocket = nil
            eventIO = nil
        }
        // Nikon bodies can be slow to answer after the first session command.
        try control.setReadTimeout(ms: max(readTimeoutMs, 45_000))
        return ack
    }

    private func startEventReader(_ socket: SocketChannel) {
        stateLock.lock()
        if eventThreadStarted {
            stateLock.unlock()
            return
        }
        eventThreadStarted = true
        stateLock.unlock()

        let thread = Thread { [weak self] in
            guard let self = self else { return }
            var failure: Error?
            do {
                guard let input = self.eventIO else { throw PtpIOError("Event socket not ready") }
                while !self.isClosed && !socket.isClosed {
                    let packet = try PtpPackets.read(input)
                    if packet.type == Ptp.PACKET_EVENT {
                        let event = PtpDatasets.parseEvent(packet.payload)
                        if event.code != 0 { try? self.onEvent(event) }
                    } else if packet.type == Ptp.PACKET_PROBE_REQUEST {
                        if let out = self.eventIO {
                            self.eventWriteLock.lock()
                            try? PtpPackets.write(out, type: Ptp.PACKET_PROBE_RESPONSE, payload: [])
                            self.eventWriteLock.unlock()
                        }
                    }
                }
            } catch {
                failure = error
            }
            self.stateLock.lock()
            var notify = false
            if !self.closed && !self.disconnectNotified {
                self.disconnectNotified = true
                notify = true
            }
            self.stateLock.unlock()
            if notify {
                try? self.onDisconnect(failure)
            }
        }
        thread.name = "ptp-event-reader"
        thread.start()
    }

    // MARK: - Session & commands

    public func openSession(sessionId: Int64 = 1) throws {
        do {
            _ = try transact(Ptp.OP_OPEN_SESSION, [sessionId])
            sessionOpen = true
        } catch let e as PtpException {
            if e.code == Ptp.RESP_SESSION_ALREADY_OPEN {
                _ = try? transact(Ptp.OP_CLOSE_SESSION, [])
                _ = try transact(Ptp.OP_OPEN_SESSION, [sessionId])
                sessionOpen = true
            } else {
                throw e
            }
        }
    }

    public func closeSession() {
        if !isClosed && sessionOpen {
            _ = try? transact(Ptp.OP_CLOSE_SESSION, [])
        }
        sessionOpen = false
    }

    public func getDeviceInfo() throws -> PtpDeviceInfo {
        try PtpDatasets.parseDeviceInfo(transact(Ptp.OP_GET_DEVICE_INFO, [], maxCapture: 4 * 1024 * 1024))
    }

    public func getStorageIds() throws -> [Int64] {
        try PtpDatasets.parseStorageIds(transact(Ptp.OP_GET_STORAGE_IDS, [], maxCapture: 64 * 1024))
    }

    public func getNikonStorageIds() throws -> [Int64] {
        try PtpDatasets.parseStorageIds(transact(Ptp.OP_NIKON_STORAGE_IDS, [], maxCapture: 64 * 1024))
    }

    public func getStorageInfo(_ storageId: Int64) throws -> PtpStorageInfo {
        let bytes = try transact(Ptp.OP_GET_STORAGE_INFO, [storageId], maxCapture: 256 * 1024)
        return try PtpDatasets.parseStorageInfo(id: storageId, bytes)
    }

    public func getObjectHandles(_ storageId: Int64, format: Int = 0, parent: Int64 = 0) throws -> [Int] {
        let bytes = try transact(
            Ptp.OP_GET_OBJECT_HANDLES,
            [storageId, Int64(format), parent],
            maxCapture: 16 * 1024 * 1024
        )
        return try PtpDatasets.parseObjectHandles(bytes)
    }

    public func getObjectInfo(_ handle: Int) throws -> PtpObjectInfo {
        let bytes = try transact(Ptp.OP_GET_OBJECT_INFO, [Int64(UInt32(truncatingIfNeeded: handle))], maxCapture: 256 * 1024)
        return try PtpDatasets.parseObjectInfo(handle: handle, storageId: 0, bytes)
    }

    public func getThumb(_ handle: Int) throws -> [UInt8] {
        try transact(Ptp.OP_GET_THUMB, [Int64(UInt32(truncatingIfNeeded: handle))], maxCapture: 32 * 1024 * 1024)
    }

    public func getLargeThumbnail(_ handle: Int) throws -> [UInt8] {
        try transact(Ptp.OP_NIKON_LARGE_THUMB, [Int64(UInt32(truncatingIfNeeded: handle))], maxCapture: 32 * 1024 * 1024)
    }

    @discardableResult
    public func getObject(handle: Int, sink: @escaping ([UInt8]) throws -> Void) throws -> Int64 {
        var written: Int64 = 0
        _ = try transact(Ptp.OP_GET_OBJECT, [Int64(UInt32(truncatingIfNeeded: handle))], sink: { chunk in
            try sink(chunk)
            written += Int64(chunk.count)
        })
        return written
    }

    /// Downloads `length` bytes starting at `offset` with GetPartialObject, streaming to `sink`.
    @discardableResult
    public func getPartialObject(handle: Int, offset: Int64, length: Int, sink: @escaping ([UInt8]) throws -> Void) throws -> Int64 {
        if offset < 0 || offset > 0xFFFFFFFF {
            throw PtpIOError("Offset \(offset) exceeds PTP GetPartialObject range")
        }
        var written: Int64 = 0
        _ = try transact(
            Ptp.OP_GET_PARTIAL_OBJECT,
            [Int64(UInt32(truncatingIfNeeded: handle)), offset, Int64(length) & 0xFFFFFFFF],
            sink: { chunk in
                try sink(chunk)
                written += Int64(chunk.count)
            }
        )
        return written
    }

    /// Deletes an object; if protected, clears protection first and retries.
    public func deleteObject(handle: Int) throws {
        let h = Int64(UInt32(truncatingIfNeeded: handle))
        do {
            _ = try transact(Ptp.OP_DELETE_OBJECT, [h])
        } catch let e as PtpException {
            if e.code == Ptp.RESP_OBJECT_WRITE_PROTECTED || e.code == Ptp.RESP_ACCESS_DENIED {
                _ = try transact(Ptp.OP_SET_OBJECT_PROTECTION, [h, 0])
                _ = try transact(Ptp.OP_DELETE_OBJECT, [h])
            } else {
                throw e
            }
        }
    }

    public func getNikonEventQueue() throws -> [PtpEvent] {
        let bytes = try transact(Ptp.OP_NIKON_GET_EVENT, [], maxCapture: 64 * 1024)
        return PtpDatasets.parseNikonEvents(bytes)
    }

    /// Registers this phone as a smart device (0x9439 → 0x952B → 0x935A → 0x9439).
    public func pairAsSmartDevice() throws -> String {
        _ = try transact(Ptp.OP_NIKON_PAIRING_MODE, [9])
        defer {
            _ = try? transact(Ptp.OP_NIKON_PAIRING_MODE, [13])
        }
        var code = ""
        if let bytes = try? transact(Ptp.OP_NIKON_GET_PAIRING_CODE, [], maxCapture: 4096) {
            code = PtpDatasets.parsePairingCode(bytes)
        }
        _ = try transact(Ptp.OP_NIKON_COMPLETE_PAIRING, [Int64(Ptp.RESP_OK)])
        return code
    }

    public func ping() throws {
        _ = try transact(Ptp.OP_GET_STORAGE_IDS, [], maxCapture: 64 * 1024)
    }

    // MARK: - Transaction engine

    private func transact(
        _ opcode: Int,
        _ params: [Int64],
        sink: (([UInt8]) throws -> Void)? = nil,
        maxCapture: Int = 32 * 1024 * 1024
    ) throws -> [UInt8] {
        lock.lock()
        defer { lock.unlock() }
        if isClosed { throw PtpIOError("PTP/IP client is closed") }
        guard let io = cmdIO else { throw PtpIOError("Command socket is not connected") }
        let tx = nextTransactionId
        nextTransactionId += 1
        let writer = LeWriter()
            .u32(1)
            .u16(opcode)
            .u32(tx)
        for p in params { writer.u32(p) }
        let request = writer.toBytes()

        try PtpPackets.write(io, type: Ptp.PACKET_COMMAND_REQUEST, payload: request)
        var captured: [UInt8]? = sink == nil ? [] : nil
        var dataSeen: Int64 = 0
        while true {
            let packet = try PtpPackets.read(io)
            switch packet.type {
            case Ptp.PACKET_START_DATA:
                if packet.payload.count >= 12 {
                    let sr = LeReader(packet.payload)
                    let dataTx = try sr.u32()
                    let total = try sr.u64()
                    if dataTx == tx && total > Int64(maxCapture) && sink == nil {
                        throw PtpIOError("PTP data reply of \(total) bytes exceeds limit (\(maxCapture) bytes)")
                    }
                }
            case Ptp.PACKET_DATA, Ptp.PACKET_END_DATA:
                if packet.payload.count < 4 { throw PtpIOError("Malformed PTP/IP data packet") }
                let dataTx = try LeReader(packet.payload).u32()
                if dataTx != tx { continue } // stale fragment from an earlier transaction
                let len = packet.payload.count - 4
                if len > 0 {
                    dataSeen += Int64(len)
                    let chunk = Array(packet.payload[4...])
                    if let sink = sink {
                        try sink(chunk)
                    } else {
                        if dataSeen > Int64(maxCapture) {
                            throw PtpIOError("PTP data reply exceeds limit (\(maxCapture) bytes)")
                        }
                        captured!.append(contentsOf: chunk)
                    }
                }
            case Ptp.PACKET_COMMAND_RESPONSE:
                let raw = packet.payload
                if raw.count < 6 {
                    throw PtpIOError(
                        "PTP/IP command response too short (\(raw.count) bytes: \(PtpIpClient.hex(raw))); " +
                        "op=0x\(String(opcode, radix: 16)), tx=\(tx)"
                    )
                }
                let r = LeReader(raw)
                let code = try r.u16()
                let respTx = try r.u32()
                var respParams: [Int64] = []
                while r.remaining >= 4 {
                    guard let p = try? r.u32() else { break }
                    respParams.append(p)
                }
                if code != Ptp.RESP_OK {
                    let paramText = respParams.isEmpty ? "" : ", params=[" + respParams.map { "0x" + String($0, radix: 16) }.joined(separator: ", ") + "]"
                    throw PtpException(
                        code,
                        "PTP \(Ptp.responseName(code)) (op=0x\(String(opcode, radix: 16)), tx=\(respTx)/\(tx)" + paramText + ")"
                    )
                }
                return captured ?? []
            default:
                break // Ignore unrelated packets such as a late cancel ack.
            }
        }
    }

    // MARK: - Close

    public func close() {
        stateLock.lock()
        if closed {
            stateLock.unlock()
            return
        }
        closed = true
        stateLock.unlock()
        sessionOpen = false
        commandSocket?.close()
        eventSocket?.close()
        commandSocket = nil
        eventSocket = nil
        cmdIO = nil
        eventIO = nil
    }
}

extension PtpIpClient {
    /// Fixed initiator GUID advertised by Nikon's own app.
    public static let DEFAULT_GUID: [UInt8] = [
        0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
        0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF,
    ]

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public static func parseGuid(_ text: String) throws -> [UInt8] {
        let clean = text.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isHex = clean.count == 32 && clean.allSatisfy { ch in
            if ch.isNumber { return true }
            let lower = ch.lowercased()
            return lower >= "a" && lower <= "f"
        }
        if !isHex { throw PtpIOError("GUID must be 32 hex characters") }
        var out: [UInt8] = []
        let chars = Array(clean)
        for i in 0..<16 {
            let pair = String(chars[i * 2...i * 2 + 1])
            out.append(UInt8(pair, radix: 16) ?? 0)
        }
        return out
    }

    private static func readNullTerminatedUtf16(_ r: LeReader) throws -> String {
        var bytes: [UInt8] = []
        while r.remaining >= 2 {
            let lo = try r.u8()
            let hi = try r.u8()
            if lo == 0 && hi == 0 { break }
            bytes.append(UInt8(lo))
            bytes.append(UInt8(hi))
        }
        let s = String(data: Data(bytes), encoding: .utf16LittleEndian) ?? ""
        var out = s
        while out.hasSuffix("\u{0}") { out.removeLast() }
        return out
    }
}