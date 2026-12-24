import Foundation

/// PTP/IP and PTP constants that are useful to the client and the probe.
/// Ported 1:1 from ptp-core/.../PtpProtocol.kt.
public enum Ptp {
    public static let DEFAULT_PORT = 15740

    // PTP/IP packet types
    public static let PACKET_INIT_COMMAND_REQUEST = 1
    public static let PACKET_INIT_COMMAND_ACK = 2
    public static let PACKET_INIT_EVENT_REQUEST = 3
    public static let PACKET_INIT_EVENT_ACK = 4
    public static let PACKET_INIT_FAIL = 5
    public static let PACKET_COMMAND_REQUEST = 6
    public static let PACKET_COMMAND_RESPONSE = 7
    public static let PACKET_EVENT = 8
    public static let PACKET_START_DATA = 9
    public static let PACKET_DATA = 10
    public static let PACKET_CANCEL = 11
    public static let PACKET_END_DATA = 12
    public static let PACKET_PROBE_REQUEST = 13
    public static let PACKET_PROBE_RESPONSE = 14

    // PTP operations
    public static let OP_GET_DEVICE_INFO = 0x1001
    public static let OP_OPEN_SESSION = 0x1002
    public static let OP_CLOSE_SESSION = 0x1003
    public static let OP_GET_STORAGE_IDS = 0x1004
    public static let OP_GET_STORAGE_INFO = 0x1005
    public static let OP_GET_NUM_OBJECTS = 0x1006
    public static let OP_GET_OBJECT_HANDLES = 0x1007
    public static let OP_GET_OBJECT_INFO = 0x1008
    public static let OP_GET_OBJECT = 0x1009
    public static let OP_GET_THUMB = 0x100A
    public static let OP_DELETE_OBJECT = 0x100B
    public static let OP_SET_OBJECT_PROTECTION = 0x1012
    public static let OP_GET_DEVICE_PROP_DESC = 0x1014
    public static let OP_GET_DEVICE_PROP_VALUE = 0x1015
    public static let OP_SET_DEVICE_PROP_VALUE = 0x1016
    public static let OP_GET_PARTIAL_OBJECT = 0x101B

    // Nikon vendor operations used by Z-series bodies.
    public static let OP_NIKON_GET_EVENT = 0x90C7
    public static let OP_NIKON_LARGE_THUMB = 0x90C4
    public static let OP_NIKON_STORAGE_IDS = 0x9209
    public static let OP_NIKON_GET_CAMERA_STATUS = 0x9203
    public static let OP_NIKON_TRANSFER_LIST_LOCK = 0x9407
    public static let OP_NIKON_TRANSFER_LIST = 0x9408
    public static let OP_NIKON_PAIRING_MODE = 0x9439
    public static let OP_NIKON_GET_PAIRING_CODE = 0x952B
    public static let OP_NIKON_COMPLETE_PAIRING = 0x935A

    // Response codes
    public static let RESP_OK = 0x2001
    public static let RESP_GENERAL_ERROR = 0x2002
    public static let RESP_SESSION_NOT_OPEN = 0x2003
    public static let RESP_INVALID_TRANSACTION_ID = 0x2004
    public static let RESP_OPERATION_NOT_SUPPORTED = 0x2005
    public static let RESP_PARAMETER_NOT_SUPPORTED = 0x2006
    public static let RESP_INCOMPLETE_TRANSFER = 0x2007
    public static let RESP_INVALID_STORAGE_ID = 0x2008
    public static let RESP_INVALID_OBJECT_HANDLE = 0x2009
    public static let RESP_STORE_NOT_AVAILABLE = 0x2010
    public static let RESP_SPECIFICATION_BY_FORMAT_NOT_SUPPORTED = 0x2011
    public static let RESP_NO_VALID_OBJECT_INFO = 0x2012
    public static let RESP_DEVICE_BUSY = 0x2019
    public static let RESP_TRANSACTION_CANCELLED = 0x201B
    public static let RESP_INVALID_OBJECT_PROP_FORMAT = 0x201C
    public static let RESP_INVALID_PARAMETER = 0x201D
    public static let RESP_SESSION_ALREADY_OPEN = 0x201E
    public static let RESP_ACCESS_DENIED = 0x200F
    public static let RESP_STORE_FULL = 0x200C
    public static let RESP_OBJECT_WRITE_PROTECTED = 0x201F

    // Events
    public static let EVENT_OBJECT_ADDED = 0x4002
    public static let EVENT_OBJECT_REMOVED = 0x4003
    public static let EVENT_STORE_ADDED = 0x4004
    public static let EVENT_STORE_REMOVED = 0x4005
    public static let EVENT_DEVICE_PROP_CHANGED = 0x4006
    public static let EVENT_OBJECT_INFO_CHANGED = 0x4007
    public static let EVENT_OBJECT_ADDED_IN_SDRAM = 0xC101
    public static let EVENT_NIKON_OBJECT_ADDED_VARIANT = 0x400D

    // Object format codes
    public static let FORMAT_EXIF_JPEG = 0x3801
    public static let FORMAT_TIFF = 0x380D
    public static let FORMAT_HEIF = 0x3810
    public static let FORMAT_NEF = 0xB101
    public static let FORMAT_NEF_LEGACY = 0x3811
    public static let FORMAT_MOV = 0x300D
    public static let FORMAT_MOV_LEGACY = 0x300B
    public static let FORMAT_MP4 = 0x300C

    public static func responseName(_ code: Int) -> String {
        switch code {
        case RESP_OK: return "OK"
        case RESP_GENERAL_ERROR: return "GeneralError"
        case RESP_SESSION_NOT_OPEN: return "SessionNotOpen"
        case RESP_OPERATION_NOT_SUPPORTED: return "OperationNotSupported"
        case RESP_INCOMPLETE_TRANSFER: return "IncompleteTransfer"
        case RESP_INVALID_OBJECT_HANDLE: return "InvalidObjectHandle"
        case RESP_DEVICE_BUSY: return "DeviceBusy"
        case RESP_TRANSACTION_CANCELLED: return "TransactionCancelled"
        case RESP_INVALID_PARAMETER: return "InvalidParameter"
        case RESP_SESSION_ALREADY_OPEN: return "SessionAlreadyOpen"
        case RESP_ACCESS_DENIED: return "AccessDenied"
        case RESP_STORE_FULL: return "StoreFull"
        case RESP_OBJECT_WRITE_PROTECTED: return "ObjectWriteProtected"
        case RESP_STORE_NOT_AVAILABLE: return "StoreNotAvailable"
        default: return "0x" + String(code, radix: 16)
        }
    }

    public static func eventName(_ code: Int) -> String {
        switch code {
        case EVENT_OBJECT_ADDED: return "ObjectAdded"
        case EVENT_OBJECT_REMOVED: return "ObjectRemoved"
        case EVENT_STORE_ADDED: return "StoreAdded"
        case EVENT_STORE_REMOVED: return "StoreRemoved"
        case EVENT_DEVICE_PROP_CHANGED: return "DevicePropChanged"
        case EVENT_OBJECT_INFO_CHANGED: return "ObjectInfoChanged"
        case EVENT_OBJECT_ADDED_IN_SDRAM: return "ObjectAddedInSDRAM"
        case EVENT_NIKON_OBJECT_ADDED_VARIANT: return "ObjectAddedVariant"
        default: return "0x" + String(code, radix: 16)
        }
    }
}

public struct PtpException: Error, LocalizedError, CustomStringConvertible {
    public let code: Int
    public let message: String

    public init(_ code: Int, _ message: String? = nil) {
        self.code = code
        self.message = message ?? "PTP \(Ptp.responseName(code)) (0x\(String(code, radix: 16)))"
    }

    public var errorDescription: String? { message }
    public var description: String { message }
}

public struct PtpIpException: Error, LocalizedError, CustomStringConvertible {
    public let packetType: Int
    public let errorCode: Int
    public let message: String

    public init(packetType: Int, errorCode: Int, message: String) {
        self.packetType = packetType
        self.errorCode = errorCode
        self.message = message
    }

    public var errorDescription: String? { message }
    public var description: String { message }
}

/// Generic protocol I/O failure (mirrors the IOException branches of the Kotlin client).
public struct PtpIOError: Error, LocalizedError, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
    public var description: String { message }
}

public struct PtpPacket {
    public let type: Int
    public let payload: [UInt8]

    public init(type: Int, payload: [UInt8]) {
        self.type = type
        self.payload = payload
    }
}

// MARK: - Little-endian reader / writer

public final class LeReader {
    private let data: [UInt8]
    public private(set) var pos: Int = 0

    public init(_ data: [UInt8]) {
        self.data = data
    }

    public var remaining: Int { data.count - pos }

    private func need(_ n: Int) throws {
        if n < 0 || pos + n > data.count {
            throw PtpIOError("Dataset truncated: need \(n) at \(pos) of \(data.count)")
        }
    }

    public func u8() throws -> Int {
        try need(1)
        let v = Int(data[pos])
        pos += 1
        return v
    }

    public func u16() throws -> Int {
        try need(2)
        let v = Int(data[pos]) | (Int(data[pos + 1]) << 8)
        pos += 2
        return v
    }

    public func u32() throws -> Int64 {
        try need(4)
        let v = Int64(data[pos])
            | (Int64(data[pos + 1]) << 8)
            | (Int64(data[pos + 2]) << 16)
            | (Int64(data[pos + 3]) << 24)
        pos += 4
        return v
    }

    public func i32() throws -> Int {
        Int(Int32(truncatingIfNeeded: try u32()))
    }

    public func u64() throws -> Int64 {
        let lo = try u32()
        let hi = try u32()
        return Int64(bitPattern: (UInt64(truncatingIfNeeded: hi) << 32) | UInt64(truncatingIfNeeded: lo))
    }

    public func bytes(_ n: Int) throws -> [UInt8] {
        try need(n)
        let out = Array(data[pos..<(pos + n)])
        pos += n
        return out
    }

    public func skip(_ n: Int) throws {
        try need(n)
        pos += n
    }

    /// PTP string: one byte character count (including trailing NUL), then UTF-16LE characters.
    public func ptpString() throws -> String {
        let count = try u8()
        if count == 0 { return "" }
        let raw = try bytes(count * 2)
        let s = String(data: Data(raw), encoding: .utf16LittleEndian) ?? ""
        var out = s
        while out.hasSuffix("\u{0}") { out.removeLast() }
        return out
    }

    public func u16Array() throws -> [Int] {
        let count = try u32()
        if count > Int64(remaining / 2) {
            throw PtpIOError("Bad PTP u16 array count \(count) (remaining \(remaining) bytes)")
        }
        var out: [Int] = []
        out.reserveCapacity(Int(count))
        for _ in 0..<Int(count) { out.append(try u16()) }
        return out
    }

    public func u32Array() throws -> [Int64] {
        let count = try u32()
        if count > Int64(remaining / 4) {
            throw PtpIOError("Bad PTP u32 array count \(count) (remaining \(remaining) bytes)")
        }
        var out: [Int64] = []
        out.reserveCapacity(Int(count))
        for _ in 0..<Int(count) { out.append(try u32()) }
        return out
    }
}

public final class LeWriter {
    private var out: [UInt8] = []

    public init() {}

    @discardableResult
    public func u8(_ v: Int) -> LeWriter {
        out.append(UInt8(truncatingIfNeeded: v))
        return self
    }

    @discardableResult
    public func u16(_ v: Int) -> LeWriter {
        out.append(UInt8(truncatingIfNeeded: v))
        out.append(UInt8(truncatingIfNeeded: v >> 8))
        return self
    }

    @discardableResult
    public func u32(_ v: Int64) -> LeWriter {
        let u = UInt64(bitPattern: v)
        out.append(UInt8(truncatingIfNeeded: u))
        out.append(UInt8(truncatingIfNeeded: u >> 8))
        out.append(UInt8(truncatingIfNeeded: u >> 16))
        out.append(UInt8(truncatingIfNeeded: u >> 24))
        return self
    }

    @discardableResult
    public func u32(_ v: Int) -> LeWriter {
        u32(Int64(v) & 0xFFFFFFFF)
    }

    @discardableResult
    public func u64(_ v: Int64) -> LeWriter {
        let u = UInt64(bitPattern: v)
        u32(Int64(u & 0xFFFFFFFF))
        u32(Int64((u >> 32) & 0xFFFFFFFF))
        return self
    }

    @discardableResult
    public func write(_ bytes: [UInt8]) -> LeWriter {
        out.append(contentsOf: bytes)
        return self
    }

    @discardableResult
    public func ptpString(_ value: String) -> LeWriter {
        let scalars = Array(value.unicodeScalars.prefix(254)).filter { $0.value != 0 }
        if scalars.isEmpty {
            u8(0)
        } else {
            u8(scalars.count + 1)
            var s = ""
            s.unicodeScalars.append(contentsOf: scalars)
            out.append(contentsOf: Array(s.data(using: .utf16LittleEndian) ?? Data()))
            out.append(0)
            out.append(0)
        }
        return self
    }

    public func toBytes() -> [UInt8] { out }
}

// MARK: - PTP/IP packet framing

public enum PtpPackets {
    public static func read(_ ch: SocketChannel) throws -> PtpPacket {
        let header = try ch.readExact(8)
        let hr = LeReader(header)
        let length = try hr.u32()
        _ = try hr.u32() // packet type sits in the second half of the header
        let type = Int((try LeReader(Array(header[4..<8])).u32()) & 0xFFFFFFFF)
        if length < 8 || length > 128 * 1024 * 1024 {
            throw PtpIOError("Invalid PTP/IP packet length: \(length)")
        }
        let payload = try ch.readExact(Int(length - 8))
        return PtpPacket(type: type, payload: payload)
    }

    public static func write(_ ch: SocketChannel, type: Int, payload: [UInt8]) throws {
        let header = LeWriter().u32(Int64(8 + payload.count)).u32(type).toBytes()
        try ch.writeAll(header)
        if !payload.isEmpty { try ch.writeAll(payload) }
    }
}

// MARK: - PTP data types

public struct PtpDeviceInfo {
    public let standardVersion: Int
    public let vendorExtensionId: Int64
    public let vendorExtensionVersion: Int
    public let vendorExtensionDesc: String
    public let functionalMode: Int
    public let operationsSupported: Set<Int>
    public let eventsSupported: Set<Int>
    public let devicePropertiesSupported: Set<Int>
    public let captureFormats: [Int]
    public let imageFormats: [Int]
    public let manufacturer: String
    public let model: String
    public let deviceVersion: String
    public let serialNumber: String

    public func supportsOperation(_ op: Int) -> Bool { operationsSupported.contains(op) }
    public func supportsEvent(_ event: Int) -> Bool { eventsSupported.contains(event) }
}

public struct PtpStorageInfo {
    public var id: Int64 = 0
    public var storageType: Int = 0
    public var filesystemType: Int = 0
    public var accessCapability: Int = 0
    public var maxCapacity: Int64 = 0
    public var freeSpace: Int64 = 0
    public var freeSpaceInImages: Int64 = 0
    public var description: String = ""
    public var volumeLabel: String = ""

    public init(id: Int64 = 0, storageType: Int = 0, filesystemType: Int = 0,
                accessCapability: Int = 0, maxCapacity: Int64 = 0, freeSpace: Int64 = 0,
                freeSpaceInImages: Int64 = 0, description: String = "", volumeLabel: String = "") {
        self.id = id
        self.storageType = storageType
        self.filesystemType = filesystemType
        self.accessCapability = accessCapability
        self.maxCapacity = maxCapacity
        self.freeSpace = freeSpace
        self.freeSpaceInImages = freeSpaceInImages
        self.description = description
        self.volumeLabel = volumeLabel
    }

    public var isSdram: Bool {
        description.lowercased().contains("sdram")
            || volumeLabel.lowercased().contains("sdram")
            || id == 0xFFFFFFFF
    }

    public var isUsableCard: Bool { !isSdram && (maxCapacity > 0 || freeSpace > 0) }
}

public struct PtpObjectInfo {
    public var handle: Int
    public var storageId: Int64 = 0
    public var format: Int = 0
    public var protectionStatus: Int = 0
    public var compressedSize: Int64 = 0
    public var thumbFormat: Int = 0
    public var thumbCompressedSize: Int64 = 0
    public var thumbPixWidth: Int64 = 0
    public var thumbPixHeight: Int64 = 0
    public var imagePixWidth: Int64 = 0
    public var imagePixHeight: Int64 = 0
    public var parentObject: Int64 = 0
    public var associationType: Int = 0
    public var associationDesc: Int64 = 0
    public var sequenceNumber: Int64 = 0
    public var filename: String = ""
    public var captureDate: String = ""
    public var modificationDate: String = ""
    public var keywords: String = ""

    public var isFolder: Bool { associationType == 0x0001 || format == 0x3001 }
    public var isProtected: Bool { protectionStatus != 0 }
    public var ext: String {
        guard let dot = filename.lastIndex(of: ".") else { return "" }
        return String(filename[filename.index(after: dot)...]).uppercased()
    }
}

public struct PtpEvent {
    public let code: Int
    public let transactionId: Int64
    public let params: [Int64]

    public init(code: Int, transactionId: Int64 = 0, params: [Int64] = []) {
        self.code = code
        self.transactionId = transactionId
        self.params = params
    }
}

public struct PtpInitAck {
    public let connectionNumber: Int64
    public let cameraGuid: [UInt8]
    public let cameraName: String

    public init(connectionNumber: Int64, cameraGuid: [UInt8], cameraName: String) {
        self.connectionNumber = connectionNumber
        self.cameraGuid = cameraGuid
        self.cameraName = cameraName
    }
}

// MARK: - Dataset parsers

public enum PtpDatasets {
    private static let dateRegex = try! NSRegularExpression(
        pattern: "^(\\d{4})(\\d{2})(\\d{2})T(\\d{2})(\\d{2})(\\d{2})(?:\\.(\\d+))?"
    )
    private static let formats = [
        "yyyyMMdd'T'HHmmss.SSS", "yyyyMMdd'T'HHmmss",
        "yyyyMMdd'T'HHmmss.S", "yyyy-MM-dd'T'HH:mm:ss",
    ]

    /// Decodes the payload of Nikon's GetPtpipPairingCode (0x952B): 16-byte header,
    /// u32 digit count, then single-byte digits (e.g. 1,4,7,2 -> "1472").
    public static func parsePairingCode(_ data: [UInt8]) -> String {
        if data.count < 24 { return "" }
        let count = Int(data[16]) | (Int(data[17]) << 8)
        if !(1...8).contains(count) { return "" }
        let start = 20
        if data.count < start + count { return "" }
        var s = ""
        for i in 0..<count {
            let d = Int(data[start + i])
            if !(0...9).contains(d) { return "" }
            s += String(d)
        }
        return s
    }

    public static func parseDeviceInfo(_ data: [UInt8]) throws -> PtpDeviceInfo {
        let r = LeReader(data)
        let std = try r.u16()
        let vendorId = try r.u32()
        let vendorVersion = try r.u16()
        let vendorDesc = try r.ptpString()
        let functionalMode = try r.u16()
        let ops = Set(try r.u16Array())
        let events = Set(try r.u16Array())
        let props = Set(try r.u16Array())
        let capture = try r.u16Array()
        let formats = try r.u16Array()
        let manufacturer = try r.ptpString()
        let model = try r.ptpString()
        let version = try r.ptpString()
        let serial = try r.ptpString()
        return PtpDeviceInfo(
            standardVersion: std, vendorExtensionId: vendorId, vendorExtensionVersion: vendorVersion,
            vendorExtensionDesc: vendorDesc, functionalMode: functionalMode,
            operationsSupported: ops, eventsSupported: events, devicePropertiesSupported: props,
            captureFormats: capture, imageFormats: formats, manufacturer: manufacturer,
            model: model, deviceVersion: version, serialNumber: serial
        )
    }

    public static func parseStorageIds(_ data: [UInt8]) throws -> [Int64] {
        try LeReader(data).u32Array()
    }

    public static func parseStorageInfo(id: Int64, _ data: [UInt8]) throws -> PtpStorageInfo {
        let r = LeReader(data)
        let type = try r.u16()
        let fs = try r.u16()
        let access = try r.u16()
        let max = try r.u64()
        let free = try r.u64()
        let freeImages = try r.u32()
        let desc = try r.ptpString()
        let label = (try? r.ptpString()) ?? ""
        return PtpStorageInfo(
            id: id, storageType: type, filesystemType: fs, accessCapability: access,
            maxCapacity: max, freeSpace: free, freeSpaceInImages: freeImages,
            description: desc, volumeLabel: label
        )
    }

    public static func parseObjectHandles(_ data: [UInt8]) throws -> [Int] {
        try LeReader(data).u32Array().map { Int(truncatingIfNeeded: $0) }
    }

    public static func parseObjectInfo(handle: Int, storageId: Int64 = 0, _ data: [UInt8]) throws -> PtpObjectInfo {
        let r = LeReader(data)
        let sid = try r.u32()
        let format = try r.u16()
        let protection = try r.u16()
        let compressed = try r.u32()
        let thumbFormat = try r.u16()
        let thumbSize = try r.u32()
        let thumbW = try r.u32()
        let thumbH = try r.u32()
        let imgW = try r.u32()
        let imgH = try r.u32()
        _ = try r.u32() // ImageBitDepth precedes ParentObject
        let parent = try r.u32()
        let assocType = try r.u16()
        let assocDesc = try r.u32()
        let sequence = try r.u32()
        let filename = try r.ptpString()
        let capture = (try? r.ptpString()) ?? ""
        let modified = (try? r.ptpString()) ?? ""
        let keywords = (try? r.ptpString()) ?? ""
        _ = storageId
        return PtpObjectInfo(
            handle: handle, storageId: sid, format: format, protectionStatus: protection,
            compressedSize: compressed, thumbFormat: thumbFormat, thumbCompressedSize: thumbSize,
            thumbPixWidth: thumbW, thumbPixHeight: thumbH, imagePixWidth: imgW, imagePixHeight: imgH,
            parentObject: parent, associationType: assocType, associationDesc: assocDesc,
            sequenceNumber: sequence, filename: filename, captureDate: capture,
            modificationDate: modified, keywords: keywords
        )
    }

    public static func parseEvent(_ payload: [UInt8]) -> PtpEvent {
        if payload.count < 6 { return PtpEvent(code: 0) }
        let r = LeReader(payload)
        guard let code = try? r.u16(), let tx = try? r.u32() else { return PtpEvent(code: 0) }
        var params: [Int64] = []
        while r.remaining >= 4 {
            guard let p = try? r.u32() else { break }
            params.append(p)
        }
        return PtpEvent(code: code, transactionId: tx, params: params)
    }

    /// Parses Nikon's 0x90C7 queue: u16 count followed by (u16 code, u32 param) records.
    public static func parseNikonEvents(_ data: [UInt8]) -> [PtpEvent] {
        if data.count < 2 { return [] }
        let r = LeReader(data)
        guard let rawCount = try? r.u16() else { return [] }
        let count = min(rawCount, 128)
        var out: [PtpEvent] = []
        out.reserveCapacity(count)
        for _ in 0..<count {
            if r.remaining < 6 { return out }
            guard let code = try? r.u16(), let param = try? r.u32() else { return out }
            out.append(PtpEvent(code: code, transactionId: 0, params: [param]))
        }
        return out
    }

    public static func parseCaptureTimeMs(_ captureDate: String) -> Int64? {
        let trimmed = captureDate.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        let ns = trimmed as NSString
        guard let m = dateRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String {
            let r = m.range(at: i)
            if r.location == NSNotFound || r.location + r.length > ns.length { return "" }
            return ns.substring(with: r)
        }
        guard let year = Int(group(1)), let month = Int(group(2)), let day = Int(group(3)),
              let hour = Int(group(4)), let minute = Int(group(5)), let second = Int(group(6)) else { return nil }
        let rawFrac = group(7)
        let fracStr = (rawFrac.isEmpty ? "0" : rawFrac)
        let padded = fracStr.padding(toLength: max(3, fracStr.count), withPad: "0", startingAt: 0)
        let millis = Int(padded.prefix(3)) ?? 0
        var comps = DateComponents()
        comps.year = year; comps.month = month; comps.day = day
        comps.hour = hour; comps.minute = minute; comps.second = second
        guard let base = Calendar.current.date(from: comps) else { return nil }
        return Int64((base.timeIntervalSince1970 + Double(millis) / 1000.0) * 1000.0)
    }

    public static func parseDateTimeOrNull(_ value: String) -> Int64? {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone.current
        for p in formats {
            fmt.dateFormat = p
            if let d = fmt.date(from: value) {
                return Int64(d.timeIntervalSince1970 * 1000)
            }
        }
        return parseCaptureTimeMs(value)
    }
}