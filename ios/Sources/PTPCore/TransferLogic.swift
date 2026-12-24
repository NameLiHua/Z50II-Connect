import Foundation
import CryptoKit

public enum ObjectKind: String {
    case image = "IMAGE"
    case video = "VIDEO"
    case other = "OTHER"
}

/// File-type rules shared by the indexer, filters, live capture and media publishing.
public enum MediaKinds {
    private static let JPEG_EXTS: Set<String> = ["JPG", "JPEG"]
    private static let HEIF_EXTS: Set<String> = ["HEIF", "HIF", "HEIC"]
    private static let RAW_EXTS: Set<String> = ["NEF", "NRW", "DNG"]
    private static let TIF_EXTS: Set<String> = ["TIF", "TIFF"]
    private static let VIDEO_EXTS: Set<String> = ["MOV", "MP4", "M4V", "AVI", "MKV"]

    public static func extensionOf(_ filename: String, _ formatCode: Int) -> String {
        let fromName: String
        if let dot = filename.lastIndex(of: ".") {
            fromName = String(filename[filename.index(after: dot)...]).uppercased()
        } else {
            fromName = ""
        }
        if !fromName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && fromName.count <= 5 {
            return fromName
        }
        switch formatCode {
        case Ptp.FORMAT_EXIF_JPEG: return "JPG"
        case Ptp.FORMAT_NEF, Ptp.FORMAT_NEF_LEGACY: return "NEF"
        case Ptp.FORMAT_HEIF: return "HEIF"
        case Ptp.FORMAT_MOV, Ptp.FORMAT_MOV_LEGACY: return "MOV"
        case Ptp.FORMAT_MP4: return "MP4"
        case Ptp.FORMAT_TIFF: return "TIF"
        default: return "BIN"
        }
    }

    public static func kindOf(_ ext: String, _ formatCode: Int = 0) -> ObjectKind {
        let e = ext.uppercased()
        if VIDEO_EXTS.contains(e) { return .video }
        if JPEG_EXTS.contains(e) || HEIF_EXTS.contains(e) || RAW_EXTS.contains(e) || TIF_EXTS.contains(e) {
            return .image
        }
        switch formatCode {
        case Ptp.FORMAT_MOV, Ptp.FORMAT_MOV_LEGACY, Ptp.FORMAT_MP4: return .video
        case Ptp.FORMAT_EXIF_JPEG, Ptp.FORMAT_NEF, Ptp.FORMAT_NEF_LEGACY, Ptp.FORMAT_HEIF, Ptp.FORMAT_TIFF: return .image
        default: return .other
        }
    }

    public static func isRaw(_ ext: String) -> Bool { RAW_EXTS.contains(ext.uppercased()) }
    public static func isHeif(_ ext: String) -> Bool { HEIF_EXTS.contains(ext.uppercased()) }
    public static func isJpeg(_ ext: String) -> Bool { JPEG_EXTS.contains(ext.uppercased()) }
    public static func isVideo(_ ext: String) -> Bool { VIDEO_EXTS.contains(ext.uppercased()) }

    public static func mimeType(_ ext: String) -> String {
        switch ext.uppercased() {
        case "JPG", "JPEG": return "image/jpeg"
        case "HEIF", "HIF", "HEIC": return "image/heif"
        case "NEF", "NRW", "DNG": return "image/x-nikon-nef"
        case "TIF", "TIFF": return "image/tiff"
        case "MOV": return "video/quicktime"
        case "MP4", "M4V": return "video/mp4"
        case "AVI": return "video/x-msvideo"
        case "MKV": return "video/x-matroska"
        default: return "application/octet-stream"
        }
    }

    public static func mediaStoreCollection(_ ext: String) -> MediaCollection {
        switch kindOf(ext) {
        case .video: return .video
        case .image:
            return (isRaw(ext) || ext.lowercased() == "tif" || ext.lowercased() == "tiff") ? .downloads : .images
        case .other: return .downloads
        }
    }

    public static func relativeDir(_ ext: String) -> String {
        switch kindOf(ext) {
        case .video: return "Movies/Z50II Connect"
        case .image:
            return (isRaw(ext) || ext.lowercased() == "tif" || ext.lowercased() == "tiff")
                ? "Download/Z50II Connect/RAW"
                : "Pictures/Z50II Connect"
        case .other: return "Download/Z50II Connect"
        }
    }
}

public enum MediaCollection {
    case images, video, downloads
}

public enum TransferFormat: String, CaseIterable {
    case all = "ALL"
    case jpeg = "JPEG"
    case raw = "RAW"

    public var label: String {
        switch self {
        case .all: return "全部静态照片"
        case .jpeg: return "仅 JPEG / HEIF"
        case .raw: return "仅 RAW (NEF)"
        }
    }

    public var name: String { rawValue }

    /// Whether an object kind/extension passes the auto-transfer format filter.
    public func accepts(_ kind: ObjectKind, _ ext: String) -> Bool {
        if kind != .image { return false }
        switch self {
        case .all: return true
        case .jpeg: return MediaKinds.isJpeg(ext) || MediaKinds.isHeif(ext)
        case .raw: return MediaKinds.isRaw(ext)
        }
    }

    /// Manual/UI format filter (photos only; videos are handled by the unified browse filters).
    public func acceptsManual(_ kind: ObjectKind, _ ext: String) -> Bool {
        guard kind == .image else { return false }
        switch self {
        case .all: return true
        case .jpeg: return MediaKinds.isJpeg(ext) || MediaKinds.isHeif(ext)
        case .raw: return MediaKinds.isRaw(ext)
        }
    }

    public static func fromName(_ name: String?) -> TransferFormat {
        guard let name = name else { return .all }
        return TransferFormat(rawValue: name) ?? .all
    }
}

public struct ObjectMeta: Equatable {
    public let storageId: Int64
    public let handle: Int
    public let filename: String
    public let formatCode: Int
    public let size: Int64
    public let protection: Int
    public let ext: String
    public let kind: ObjectKind
    public let fingerprint: String

    public init(
        storageId: Int64,
        handle: Int,
        filename: String,
        formatCode: Int,
        size: Int64,
        protection: Int,
        ext: String? = nil,
        kind: ObjectKind? = nil,
        fingerprint: String? = nil
    ) {
        let resolvedExt = ext ?? MediaKinds.extensionOf(filename, formatCode)
        self.storageId = storageId
        self.handle = handle
        self.filename = filename
        self.formatCode = formatCode
        self.size = size
        self.protection = protection
        self.ext = resolvedExt
        self.kind = kind ?? MediaKinds.kindOf(resolvedExt, formatCode)
        self.fingerprint = fingerprint ?? LogicalFingerprint.of(filename: filename, size: size)
    }

    public var isProtected: Bool { protection != 0 }
}

public enum LogicalFingerprint {
    /// Stable identity across handle changes: filename + byte size.
    public static func of(filename: String, size: Int64) -> String {
        let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(Sha256.hex("\(trimmed)|\(size)").prefix(32))
    }
}

public enum Sha256 {
    public static func hex(_ text: String) -> String {
        hex(Array(text.utf8))
    }

    public static func hex(_ bytes: [UInt8]) -> String {
        digest(bytes).map { String(format: "%02x", $0) }.joined()
    }

    public static func digest(_ bytes: [UInt8]) -> [UInt8] {
        Array(SHA256.hash(data: Data(bytes)))
    }

    public static func ofFile(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 256 * 1024) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

public struct ValidationResult {
    public let exists: Bool
    public let sizeOk: Bool
    public let headerOk: Bool
    public let detail: String

    public init(exists: Bool, sizeOk: Bool, headerOk: Bool, detail: String) {
        self.exists = exists
        self.sizeOk = sizeOk
        self.headerOk = headerOk
        self.detail = detail
    }

    public var ok: Bool { exists && sizeOk && headerOk }
}

public enum MediaValidator {
    /// Verifies size and file signature (exact PTP byte count + container header, JPEG EOI).
    public static func validate(fileURL: URL, ext: String, expectedSize: Int64) -> ValidationResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            return ValidationResult(exists: false, sizeOk: false, headerOk: false, detail: "文件不存在")
        }
        let attrs = try? fm.attributesOfItem(atPath: fileURL.path)
        let actual = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        if actual != expectedSize {
            return ValidationResult(exists: true, sizeOk: false, headerOk: false, detail: "大小不一致：实际 \(actual)，应为 \(expectedSize)")
        }
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return ValidationResult(exists: true, sizeOk: true, headerOk: false, detail: "文件读取失败")
        }
        defer { try? handle.close() }
        let headerLen = Int(min(32, actual))
        let headerData = (try? handle.read(upToCount: headerLen)) ?? Data()
        let header = Array(headerData)
        let e = ext.uppercased()
        var headerOk: Bool
        switch e {
        case "JPG", "JPEG":
            headerOk = header.count >= 3 && header[0] == 0xFF && header[1] == 0xD8 && header[2] == 0xFF
        case "NEF", "NRW":
            headerOk = header.count >= 4 && ((header[0] == 0x49 && header[1] == 0x49 && header[2] == 0x2A && header[3] == 0x00)
                || (header[0] == 0x4D && header[1] == 0x4D && header[2] == 0x00 && header[3] == 0x2A))
        case "HEIF", "HIF", "HEIC":
            headerOk = header.count >= 12 && String(bytes: header[4..<8], encoding: .ascii) == "ftyp"
        case "MOV", "MP4", "M4V":
            headerOk = header.count >= 12 && String(bytes: header[4..<8], encoding: .ascii) == "ftyp"
        case "TIF", "TIFF":
            headerOk = header.count >= 4 && ((header[0] == 0x49 && header[1] == 0x49 && header[2] == 0x2A)
                || (header[0] == 0x4D && header[1] == 0x4D))
        default:
            headerOk = true
        }
        if !headerOk {
            return ValidationResult(exists: true, sizeOk: true, headerOk: false, detail: "文件头不符合 \(ext) 格式，内容可能损坏")
        }
        if e == "JPG" || e == "JPEG" {
            if actual >= 2 {
                do {
                    try handle.seek(toOffset: UInt64(actual - 2))
                    let end = Array(try handle.read(upToCount: 2) ?? Data())
                    let eoi = end.count == 2 && end[0] == 0xFF && end[1] == 0xD9
                    if !eoi {
                        return ValidationResult(exists: true, sizeOk: true, headerOk: false, detail: "JPEG 缺少结束标记，文件不完整")
                    }
                } catch {
                    return ValidationResult(exists: true, sizeOk: true, headerOk: false, detail: "JPEG 缺少结束标记，文件不完整")
                }
            }
        }
        return ValidationResult(exists: true, sizeOk: true, headerOk: true, detail: "校验通过")
    }
}

public struct LockedPlan {
    public let baselineToRecord: [String]
    public let toTransfer: [ObjectMeta]
    public let protectedCount: Int
    public let skippedByBaseline: Int
    public let skippedImported: Int
    public let skippedByFormat: Int
    public let baselineApplied: Bool
}

/// Decision table for "传输锁定内容" + "是否导入之前锁定的图片".
public enum LockedPlanner {
    public static func plan(
        protectedObjects: [ObjectMeta],
        existingBaseline: Set<String>,
        baselineInitialized: Bool,
        importPreviouslyLocked: Bool,
        importedFingerprints: Set<String>,
        format: TransferFormat,
        includeVideos: Bool = false,
        alreadyQueuedFingerprints: Set<String> = []
    ) -> LockedPlan {
        if !importPreviouslyLocked && !baselineInitialized {
            var seen = Set<String>()
            var distinct: [String] = []
            for o in protectedObjects where seen.insert(o.fingerprint).inserted {
                distinct.append(o.fingerprint)
            }
            return LockedPlan(
                baselineToRecord: distinct,
                toTransfer: [],
                protectedCount: protectedObjects.count,
                skippedByBaseline: protectedObjects.count,
                skippedImported: 0,
                skippedByFormat: 0,
                baselineApplied: true
            )
        }
        let baseline: Set<String> = importPreviouslyLocked ? [] : existingBaseline
        var skippedFormat = 0
        var skippedBaseline = 0
        var skippedImported = 0
        var out: [ObjectMeta] = []
        for obj in protectedObjects {
            let kindOk = obj.kind == .image || (includeVideos && obj.kind == .video)
            if !kindOk {
                skippedFormat += 1
                continue
            }
            let formatOk = obj.kind == .video ? true : format.accepts(obj.kind, obj.ext)
            if !formatOk {
                skippedFormat += 1
                continue
            }
            if baseline.contains(obj.fingerprint) {
                skippedBaseline += 1
                continue
            }
            if importedFingerprints.contains(obj.fingerprint) || alreadyQueuedFingerprints.contains(obj.fingerprint) {
                skippedImported += 1
                continue
            }
            out.append(obj)
        }
        return LockedPlan(
            baselineToRecord: [],
            toTransfer: out,
            protectedCount: protectedObjects.count,
            skippedByBaseline: skippedBaseline,
            skippedImported: skippedImported,
            skippedByFormat: skippedFormat,
            baselineApplied: !importPreviouslyLocked
        )
    }
}

/// Adaptive GetPartialObject chunk sizing, informed by the verified Z50II 1/2/4/8 MiB support.
public final class ChunkPolicy {
    private let initialBytes: Int
    private let maxBytes: Int
    private let minBytes: Int
    public private(set) var currentBytes: Int
    private var successesInARow = 0

    public init(initialBytes: Int = 1 << 20, maxBytes: Int = 4 << 20, minBytes: Int = 64 << 10) {
        self.initialBytes = initialBytes
        self.maxBytes = maxBytes
        self.minBytes = minBytes
        self.currentBytes = min(max(initialBytes, minBytes), maxBytes)
    }

    public func onChunkSuccess() {
        successesInARow += 1
        if successesInARow >= 3 && currentBytes < maxBytes {
            currentBytes = min(currentBytes * 2, maxBytes)
            successesInARow = 0
        }
    }

    public func onNetworkFailure() {
        successesInARow = 0
        currentBytes = max(currentBytes / 2, minBytes)
    }

    public func reset() {
        currentBytes = min(max(initialBytes, minBytes), maxBytes)
        successesInARow = 0
    }
}

public enum RetryPolicy {
    public static let MAX_ATTEMPTS = 5
    public static func canRetry(_ attempts: Int) -> Bool { attempts < MAX_ATTEMPTS }
    public static func backoffMs(_ attempts: Int) -> Int64 {
        if attempts <= 1 { return 1_000 }
        if attempts == 2 { return 2_000 }
        if attempts == 3 { return 4_000 }
        return 8_000
    }
}