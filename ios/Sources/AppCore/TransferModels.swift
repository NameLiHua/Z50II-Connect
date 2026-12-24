import Foundation

public struct EnqueueResult: Equatable {
    public let added: Int
    public let skipped: Int
    public let message: String

    public init(added: Int, skipped: Int, message: String) {
        self.added = added
        self.skipped = skipped
        self.message = message
    }
}

public struct TransferRuntimeState: Equatable {
    public var running: Bool = false
    public var waitingForCamera: Bool = false
    public var activeTaskId: Int64?
    public var activeName: String = ""
    public var activeProgress: Double = 0
    public var activeMode: String = ""
    public var message: String = ""
    public var paused: Bool = false
    public var speedBytesPerSec: Int64 = 0
    public var etaSeconds: Int64 = -1

    public init() {}
}

public struct TransferSummary: Equatable {
    public var runtime: TransferRuntimeState = TransferRuntimeState()
    public var pending: Int = 0
    public var failed: Int = 0
    public var completed: Int = 0

    public init(runtime: TransferRuntimeState = TransferRuntimeState(), pending: Int = 0, failed: Int = 0, completed: Int = 0) {
        self.runtime = runtime
        self.pending = pending
        self.failed = failed
        self.completed = completed
    }
}

public struct LockedScanState: Equatable {
    public var scanning: Bool = false
    public var scanned: Int = 0
    public var total: Int = 0
    public var phase: String = ""
    public var lastResult: String = ""
    public var error: String?

    public init(scanning: Bool = false, scanned: Int = 0, total: Int = 0, phase: String = "",
                lastResult: String = "", error: String? = nil) {
        self.scanning = scanning
        self.scanned = scanned
        self.total = total
        self.phase = phase
        self.lastResult = lastResult
        self.error = error
    }
}