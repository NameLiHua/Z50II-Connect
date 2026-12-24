import Foundation
import PTPCore

public extension CameraObjectRecord {
    /// Stable row identity `cameraKey:storageId:handle` (same as Android `CameraObjectEntity.key`).
    var key: String { "\(cameraKey):\(storageId):\(handle)" }
    var kindEnum: ObjectKind { ObjectKind(rawValue: kind) ?? .other }
    var isVideo: Bool { kindEnum == .video }
    var isProtected: Bool { protection != 0 }

    func toMeta() -> ObjectMeta {
        ObjectMeta(
            storageId: storageId,
            handle: handle,
            filename: filename,
            formatCode: format,
            size: size,
            protection: protection,
            ext: ext,
            kind: kindEnum,
            fingerprint: fingerprint
        )
    }

    static func skeleton(cameraKey: String, storageId: Int64, handle: Int, now: Int64) -> CameraObjectRecord {
        CameraObjectRecord(
            cameraKey: cameraKey, storageId: storageId, handle: handle,
            filename: "", ext: "", format: 0, kind: ObjectKind.other.rawValue, size: 0,
            width: 0, height: 0, protection: 0, captureTimeMs: nil, captureDate: "",
            thumbSize: 0, infoLoaded: false, fingerprint: "", imported: false,
            importedSha256: nil, updatedAt: now
        )
    }
}

public struct HandleRef: Equatable {
    public let storageId: Int64
    public let handle: Int
    public init(storageId: Int64, handle: Int) {
        self.storageId = storageId
        self.handle = handle
    }
}

public struct IndexCounts: Equatable {
    public var total: Int = 0
    public var loaded: Int = 0
    public var protected: Int = 0
    public var imported: Int = 0
    public init(total: Int = 0, loaded: Int = 0, protected: Int = 0, imported: Int = 0) {
        self.total = total
        self.loaded = loaded
        self.protected = protected
        self.imported = imported
    }
}

public struct LockedBaselineRecord: Equatable {
    public var cameraKey: String
    public var cardKey: String
    public var fingerprint: String
    public var createdAt: Int64
    public init(cameraKey: String, cardKey: String, fingerprint: String, createdAt: Int64) {
        self.cameraKey = cameraKey
        self.cardKey = cardKey
        self.fingerprint = fingerprint
        self.createdAt = createdAt
    }
}

public struct LockedCardStateRecord: Equatable {
    public var cameraKey: String
    public var cardKey: String
    public var initialized: Bool
    public var updatedAt: Int64
    public init(cameraKey: String, cardKey: String, initialized: Bool, updatedAt: Int64) {
        self.cameraKey = cameraKey
        self.cardKey = cardKey
        self.initialized = initialized
        self.updatedAt = updatedAt
    }
}

public struct ImportLedgerRecord: Equatable {
    public var cameraKey: String
    public var fingerprint: String
    public var sha256: String
    public var filename: String
    public var size: Int64
    public var mediaUri: String?
    public var importedAt: Int64
    public init(cameraKey: String, fingerprint: String, sha256: String, filename: String,
                size: Int64, mediaUri: String?, importedAt: Int64) {
        self.cameraKey = cameraKey
        self.fingerprint = fingerprint
        self.sha256 = sha256
        self.filename = filename
        self.size = size
        self.mediaUri = mediaUri
        self.importedAt = importedAt
    }
}

public struct TransferTaskRecord: Equatable {
    public var id: Int64
    public var cameraKey: String
    public var storageId: Int64
    public var handle: Int
    public var filename: String
    public var ext: String
    public var kind: String
    public var format: Int
    public var totalBytes: Int64
    public var committedOffset: Int64
    public var chunkBytes: Int64
    public var status: String
    public var attempts: Int
    public var error: String?
    public var remoteFingerprint: String
    public var priority: Int
    public var mode: String
    public var mediaUri: String?
    public var deleteAfterTransfer: Bool
    public var deleteDone: Bool
    public var deleteError: String?
    public var createdAt: Int64
    public var updatedAt: Int64

    public init(
        id: Int64 = 0, cameraKey: String, storageId: Int64, handle: Int, filename: String, ext: String,
        kind: String, format: Int, totalBytes: Int64, committedOffset: Int64 = 0,
        chunkBytes: Int64 = 1048576, status: String = TaskStatus.queued, attempts: Int = 0,
        error: String? = nil, remoteFingerprint: String, priority: Int = 0,
        mode: String = ObjectKeys.modeBrowse, mediaUri: String? = nil, deleteAfterTransfer: Bool = false,
        deleteDone: Bool = false, deleteError: String? = nil, createdAt: Int64 = 0, updatedAt: Int64 = 0
    ) {
        self.id = id
        self.cameraKey = cameraKey
        self.storageId = storageId
        self.handle = handle
        self.filename = filename
        self.ext = ext
        self.kind = kind
        self.format = format
        self.totalBytes = totalBytes
        self.committedOffset = committedOffset
        self.chunkBytes = chunkBytes
        self.status = status
        self.attempts = attempts
        self.error = error
        self.remoteFingerprint = remoteFingerprint
        self.priority = priority
        self.mode = mode
        self.mediaUri = mediaUri
        self.deleteAfterTransfer = deleteAfterTransfer
        self.deleteDone = deleteDone
        self.deleteError = deleteError
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var progress: Double {
        totalBytes > 0 ? min(1.0, Double(committedOffset) / Double(totalBytes)) : 0
    }

    public var isTerminal: Bool {
        status == TaskStatus.completed || status == TaskStatus.failed || status == TaskStatus.cancelled
    }
}

public struct LiveSeenRecord: Equatable {
    public var cameraKey: String
    public var storageId: Int64
    public var handle: Int
    public var seenAt: Int64
    public init(cameraKey: String, storageId: Int64, handle: Int, seenAt: Int64) {
        self.cameraKey = cameraKey
        self.storageId = storageId
        self.handle = handle
        self.seenAt = seenAt
    }
}

public func nowMs() -> Int64 {
    Int64(Date().timeIntervalSince1970 * 1000)
}