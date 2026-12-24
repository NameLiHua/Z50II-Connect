import Foundation
import Combine
import PTPCore

/// Durable transfer engine (port of Android `TransferManager.kt`): one worker takes the
/// highest-priority runnable task and submits one GetPartialObject chunk at a time to the priority
/// scheduler. After every chunk the committed offset, adaptive chunk size and attempt count are
/// persisted; a network drop resumes from that offset after the supervisor reconnects. A file that
/// keeps failing is isolated as FAILED while the rest of the queue continues.
///
/// iOS difference: verified files are published into `Documents/Z50II Connect` via `MediaPublisher`
/// instead of Android MediaStore, and there is no foreground service (foreground-only transfers).
public final class TransferManager: ObservableObject {
    public static let tag = "Transfer"
    static let maxBusyDeleteRounds = 5
    static let recentRecheckLimit = 32
    static let watchBatch = 16
    static let watchTTLMs: Int64 = 10 * 60 * 1000

    @Published public private(set) var runtime = TransferRuntimeState()
    @Published public private(set) var lockedState = LockedScanState()

    let db: AppDatabase
    let connection: ConnectionService
    let scheduler: PtpScheduler
    let settings: SettingsStore
    let log: DiagnosticLog
    let thumbCache: ThumbCache
    let partsDir: URL
    let documentsBase: URL
    let mediaRoot: URL

    private let stateLock = NSLock()
    private var storedRuntime = TransferRuntimeState()
    private var storedLockedState = LockedScanState()
    private var cancellables = Set<AnyCancellable>()

    let workerQueue = DispatchQueue(label: "z50ii.transfer.worker")
    let scanQueue = DispatchQueue(label: "z50ii.transfer.locked")
    private let workerLock = NSLock()
    private var workerScheduled = false
    let scanLock = NSLock()
    var scanningLocked = false

    struct WatchTarget: Hashable {
        let cameraKey: String
        let storageId: Int64
        let handle: Int
    }
    let watchLock = NSLock()
    var watchTargets: [WatchTarget: Int64] = [:]
    var watchRotateCursor = 0
    var lockedPageVisible = false
    var lockedRotateCursor = 0

    private var busyDeleteLock = NSLock()
    private var busyDeleteRounds: [Int64: Int] = [:]
    private var deleteDrainLock = NSLock()
    private var deleteDrainScheduled = false

    /// Set by AppGraph (iOS: logging hook; Android uses it to promote to a foreground service).
    public var requestForegroundService: (() -> Void)?

    /// Locked mode includes videos (Android STAGE 25/3); verified equivalent constant on iOS.
    var lockedIncludeVideos: Bool { true }

    public init(db: AppDatabase, connection: ConnectionService, scheduler: PtpScheduler,
                settings: SettingsStore, log: DiagnosticLog, thumbCache: ThumbCache,
                partsDir: URL, documentsBase: URL, mediaRoot: URL) {
        self.db = db
        self.connection = connection
        self.scheduler = scheduler
        self.settings = settings
        self.log = log
        self.thumbCache = thumbCache
        self.partsDir = partsDir
        self.documentsBase = documentsBase
        self.mediaRoot = mediaRoot
        try? FileManager.default.createDirectory(at: partsDir, withIntermediateDirectories: true)

        connection.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] st in self?.handleConnectionState(st) }
            .store(in: &cancellables)
        connection.addEventListener { [weak self] event in
            guard event.code == Ptp.EVENT_OBJECT_INFO_CHANGED else { return }
            guard let handle = event.params.first.map({ Int($0) }) else { return }
            self?.scheduleLockedHandleCheck(handle: handle)
        }
    }

    public var currentRuntime: TransferRuntimeState {
        stateLock.lock(); defer { stateLock.unlock() }
        return storedRuntime
    }

    public var currentLockedState: LockedScanState {
        stateLock.lock(); defer { stateLock.unlock() }
        return storedLockedState
    }

    func publishRuntime(_ mutate: (inout TransferRuntimeState) -> Void) {
        stateLock.lock()
        mutate(&storedRuntime)
        let snapshot = storedRuntime
        stateLock.unlock()
        DispatchQueue.main.async { [weak self] in self?.runtime = snapshot }
    }

    func publishLocked(_ s: LockedScanState) {
        stateLock.lock()
        storedLockedState = s
        stateLock.unlock()
        DispatchQueue.main.async { [weak self] in self?.lockedState = s }
    }

    // MARK: - Connection lifecycle

    private func handleConnectionState(_ st: ConnectionState) {
        guard case .connected = st else { return }
        let wasPaused = settings.current.queuePaused
        if !wasPaused {
            try? db.resetInterruptedToQueued(now: nowMs())
            let pending = (try? db.countPendingTasks()) ?? 0
            if pending > 0 {
                publishRuntime {
                    $0.waitingForCamera = false
                    $0.message = "相机已连接，准备继续队列"
                }
                ensureWorker()
            }
        } else {
            publishRuntime {
                $0.paused = true
                $0.running = false
                $0.waitingForCamera = false
                $0.message = "队列已暂停（已落盘进度保留）"
            }
        }
        workerQueue.async { [weak self] in self?.drainPendingCameraDeletes() }
        if settings.current.lockedWatchEnabled {
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self = self else { return }
                if case .connected = self.connection.currentState, self.settings.current.lockedWatchEnabled,
                   !self.currentLockedState.scanning {
                    self.startLockedScan(forceFullScan: true)
                }
            }
        }
    }

    public func summary() -> TransferSummary {
        let recent = (try? db.recentTasks(limit: 120)) ?? []
        let pending = (try? db.countPendingTasks()) ?? recent.filter { TaskStatus.inProgress.contains($0.status) }.count
        let failed = (try? db.countFailedTasks()) ?? recent.filter { $0.status == TaskStatus.failed }.count
        let completed = recent.filter { $0.status == TaskStatus.completed }.count
        return TransferSummary(runtime: currentRuntime, pending: pending, failed: failed, completed: completed)
    }

    public func requestServiceIfNeeded() {
        requestForegroundService?()
        log.i(TransferManager.tag, "前台传输服务已请求（iOS 仅前台运行）")
    }

    public func resumePending() {
        workerQueue.async { [weak self] in
            guard let self = self else { return }
            try? self.db.resetInterruptedToQueued(now: nowMs())
            let pending = (try? self.db.countPendingTasks()) ?? 0
            guard pending > 0 else { return }
            if self.connection.currentClient() != nil {
                self.ensureWorker()
            } else {
                self.publishRuntime {
                    $0.waitingForCamera = true
                    $0.running = false
                    $0.message = "有 \(pending) 项待续传，等待相机连接"
                }
            }
            self.log.i(TransferManager.tag, "发现 \(pending) 项待续传任务，已恢复队列")
        }
    }

    public func setQueuePaused(_ paused: Bool) {
        settings.setQueuePaused(paused)
        if paused {
            publishRuntime {
                $0.paused = true
                $0.speedBytesPerSec = 0
                $0.etaSeconds = -1
                $0.message = "队列已暂停（已落盘进度保留）"
            }
            log.i(TransferManager.tag, "用户暂停传输队列")
        } else {
            publishRuntime {
                $0.paused = false
                $0.waitingForCamera = false
                $0.message = "继续传输队列"
            }
            log.i(TransferManager.tag, "用户继续传输队列")
            workerQueue.async { [weak self] in
                guard let self = self else { return }
                let pending = (try? self.db.countPendingTasks()) ?? 0
                guard pending > 0 else { return }
                if self.connection.currentClient() != nil {
                    self.ensureWorker()
                } else {
                    self.publishRuntime {
                        $0.waitingForCamera = true
                        $0.running = false
                        $0.message = "有 \(pending) 项待续传，等待相机连接"
                    }
                }
            }
        }
    }

    public func ensureWorker() {
        if settings.current.queuePaused {
            publishRuntime {
                $0.running = false
                $0.paused = true
                $0.message = "队列已暂停（已落盘进度保留）"
            }
            return
        }
        workerLock.lock()
        if workerScheduled {
            workerLock.unlock()
            return
        }
        workerScheduled = true
        workerLock.unlock()
        workerQueue.async { [weak self] in self?.runWorker() }
    }

    // MARK: - Enqueue / cancel / retry

    @discardableResult
    public func enqueue(_ objects: [CameraObjectRecord], mode: String) -> EnqueueResult {
        if objects.isEmpty { return EnqueueResult(added: 0, skipped: 0, message: "没有可传输的对象") }
        var cameraKey: String?
        if case .connected(let info) = connection.currentState { cameraKey = info.cameraKey }
        if cameraKey == nil { cameraKey = objects.first?.cameraKey }
        guard let key = cameraKey, !key.isEmpty else {
            return EnqueueResult(added: 0, skipped: 0, message: "没有相机信息，请先连接相机")
        }
        var ledger = (try? db.ledgerFingerprints(cameraKey: key)) ?? []
        var activeFps = (try? db.activeOrDoneFingerprints(cameraKey: key)) ?? []
        let now = nowMs()
        let s = settings.current
        var added = 0
        var skipped = 0
        for obj in objects {
            if !obj.infoLoaded || obj.size <= 0 || obj.fingerprint.isEmpty {
                skipped += 1
                continue
            }
            if ledger.contains(obj.fingerprint) || activeFps.contains(obj.fingerprint) {
                skipped += 1
                continue
            }
            let isVideo = obj.isVideo
            let initialChunk: Int64 = isVideo ? (2 << 20) : (1 << 20)
            let priority: Int
            switch mode {
            case ObjectKeys.modeLive: priority = 100
            case ObjectKeys.modeLocked: priority = 30
            default: priority = 20
            }
            let deleteArmed: Bool
            switch mode {
            case ObjectKeys.modeLive: deleteArmed = s.deleteAfterLive
            case ObjectKeys.modeLocked: deleteArmed = s.deleteAfterLocked
            case ObjectKeys.modeVideo: deleteArmed = s.deleteAfterVideo
            default: deleteArmed = s.deleteAfterBrowse
            }
            let task = TransferTaskRecord(
                cameraKey: key, storageId: obj.storageId, handle: obj.handle, filename: obj.filename,
                ext: obj.ext, kind: obj.kind, format: obj.format, totalBytes: obj.size,
                committedOffset: 0, chunkBytes: initialChunk, status: TaskStatus.queued, attempts: 0,
                error: nil, remoteFingerprint: obj.fingerprint, priority: priority, mode: mode,
                mediaUri: nil, deleteAfterTransfer: deleteArmed, deleteDone: false, deleteError: nil,
                createdAt: now, updatedAt: now
            )
            let rowId = (try? db.insertTask(task)) ?? -1
            if rowId > 0 {
                added += 1
                activeFps.insert(obj.fingerprint)
                ledger.insert(obj.fingerprint)
            } else {
                skipped += 1
            }
        }
        let msg: String
        if added > 0 && skipped > 0 {
            msg = "已入队 \(added) 项，跳过 \(skipped) 项（已导入或已在队列中）"
        } else if added > 0 {
            msg = "已入队 \(added) 项"
        } else if skipped > 0 {
            msg = "跳过 \(skipped) 项（已导入或已在队列中）"
        } else {
            msg = "没有可入队的对象"
        }
        log.i(TransferManager.tag, "enqueue mode=\(mode) added=\(added) skipped=\(skipped)")
        if added > 0 {
            publishRuntime { $0.message = "已排队 \(added) 项" }
            ensureWorker()
            requestServiceIfNeeded()
        }
        return EnqueueResult(added: added, skipped: skipped, message: msg)
    }

    @discardableResult
    public func cancelAllPending() -> Int {
        let runnable = (try? db.runnableTasks()) ?? []
        var count = 0
        for t in runnable {
            try? db.cancelTask(id: t.id, now: nowMs())
            try? FileManager.default.removeItem(at: partFileFor(t))
            count += 1
        }
        if count > 0 { log.i(TransferManager.tag, "取消全部待传任务 \(count) 项") }
        return count
    }

    public func cancelTask(id: Int64) {
        workerQueue.async { [weak self] in
            guard let self = self, let t = try? self.db.task(id: id) else { return }
            if t.status == TaskStatus.completed || t.status == TaskStatus.cancelled { return }
            try? self.db.cancelTask(id: id, now: nowMs())
            try? FileManager.default.removeItem(at: self.partFileFor(t))
            self.log.i(TransferManager.tag, "取消任务 #\(id) \(t.filename)")
        }
    }

    public func retryTask(id: Int64) {
        workerQueue.async { [weak self] in
            guard let self = self, let t = try? self.db.task(id: id), t.status == TaskStatus.failed else { return }
            try? self.db.requeueTask(id: id, now: nowMs())
            self.log.i(TransferManager.tag, "重试任务 #\(id) \(t.filename)")
            self.requestServiceIfNeeded()
            self.ensureWorker()
        }
    }

    func partFileFor(_ task: TransferTaskRecord) -> URL {
        partsDir.appendingPathComponent("\(task.id)_\(task.remoteFingerprint).part")
    }

    // MARK: - Worker

    private func runWorker() {
        defer { finishWorker() }
        while true {
            if settings.current.queuePaused {
                publishRuntime {
                    $0 = TransferRuntimeState()
                    $0.paused = true
                    $0.message = "队列已暂停（已落盘进度保留）"
                }
                return
            }
            let runnable = (try? db.runnableTasks()) ?? []
            if runnable.isEmpty {
                publishRuntime { $0 = TransferRuntimeState() }
                return
            }
            if connection.currentClient() == nil {
                publishRuntime {
                    $0.running = true
                    $0.waitingForCamera = true
                    $0.activeName = runnable[0].filename
                    $0.message = "等待相机重新连接，队列中还有 \(runnable.count) 项"
                }
                if !waitForCamera() { return }
                publishRuntime {
                    $0.waitingForCamera = false
                    $0.message = "相机已重连，继续传输队列"
                }
                continue
            }
            let task = runnable[0]
            publishRuntime {
                $0 = TransferRuntimeState()
                $0.running = true
                $0.activeTaskId = task.id
                $0.activeName = task.filename
                $0.activeProgress = task.progress
                $0.activeMode = task.mode
                $0.message = task.committedOffset > 0 ? "从中断处继续：\(task.committedOffset / 1024)KB 已落盘" : "开始传输"
            }
            performTask(task)
            let pausedNow = settings.current.queuePaused
            publishRuntime {
                $0.activeTaskId = nil
                $0.activeName = ""
                $0.activeProgress = 0
                $0.speedBytesPerSec = 0
                $0.etaSeconds = -1
                $0.message = pausedNow ? "队列已暂停（已落盘进度保留）" : ""
            }
        }
    }

    private func finishWorker() {
        let pausedNow = settings.current.queuePaused
        publishRuntime {
            $0.running = false
            $0.activeTaskId = nil
            $0.waitingForCamera = false
            $0.paused = pausedNow
            $0.speedBytesPerSec = 0
            $0.etaSeconds = -1
        }
        workerLock.lock()
        workerScheduled = false
        workerLock.unlock()
        // Close the enqueue-vs-exit race: if work arrived while the worker was winding down, restart.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self = self else { return }
            if self.settings.current.queuePaused { return }
            let pending = (try? self.db.countPendingTasks()) ?? 0
            if pending > 0 && self.connection.currentClient() != nil { self.ensureWorker() }
        }
    }

    /// Waits until the supervisor reconnects. Returns false when the user disconnected / connection failed.
    private func waitForCamera() -> Bool {
        while true {
            if connection.currentClient() != nil { return true }
            switch connection.currentState {
            case .disconnected, .failed:
                return false
            default:
                break
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
    }

    private func availableBytes() -> Int64 {
        if let v = try? partsDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, v > 0 {
            return Int64(v)
        }
        if let v = try? partsDir.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity, v > 0 {
            return Int64(v)
        }
        return Int64.max
    }

    private final class ByteCounter {
        var n: Int64 = 0
    }

    func performTask(_ task: TransferTaskRecord) {
        guard let current = try? db.task(id: task.id) else { return }
        if current.status == TaskStatus.completed || current.status == TaskStatus.cancelled { return }
        let id = current.id
        let total = current.totalBytes
        let partFile = partFileFor(current)
        let fm = FileManager.default
        try? fm.createDirectory(at: partsDir, withIntermediateDirectories: true)

        var committed = min(max(current.committedOffset, 0), total)
        if !fm.fileExists(atPath: partFile.path) {
            committed = 0
        } else {
            let len = ((try? fm.attributesOfItem(atPath: partFile.path))?[.size] as? NSNumber)?.int64Value ?? 0
            if len > total {
                try? fm.removeItem(at: partFile)
                committed = 0
            } else {
                committed = min(committed, len)
                if len > committed, let fh = try? FileHandle(forWritingTo: partFile) {
                    // Drop any uncommitted tail after a process kill; never resume past the durable offset log.
                    try? fh.truncate(atOffset: UInt64(committed))
                    try? fh.close()
                }
            }
        }
        if committed != current.committedOffset {
            log.i(TransferManager.tag, "任务 #\(id) 对齐落盘偏移：db=\(current.committedOffset) -> \(committed)")
            try? db.updateTaskStatusWithOffset(id: id, status: committed > 0 ? TaskStatus.partial : TaskStatus.queued, offset: committed, error: nil, now: nowMs())
        }

        let isVideo = current.kind == ObjectKind.video.rawValue || MediaKinds.isVideo(current.ext)
        let startChunk: Int
        if current.chunkBytes >= (64 << 10) && current.chunkBytes <= (4 << 20) {
            startChunk = Int(current.chunkBytes)
        } else {
            startChunk = isVideo ? (2 << 20) : (1 << 20)
        }
        let policy = ChunkPolicy(initialBytes: startChunk, maxBytes: 4 << 20, minBytes: 64 << 10)
        var attempts = current.attempts
        var smoothedSpeed = 0.0
        var lastSampleAt = nowMs()
        var lastSampleBytes = committed

        while true {
            if settings.current.queuePaused {
                // Pause at a chunk boundary: everything up to `committed` is fsynced to the .part file.
                if committed < total {
                    try? db.updateTaskProgress(id: id, status: committed > 0 ? TaskStatus.partial : TaskStatus.queued,
                                               offset: committed, chunkBytes: Int64(policy.currentBytes), attempts: attempts,
                                               error: nil, now: nowMs())
                }
                let progress = total > 0 ? Double(committed) / Double(total) : 0
                publishRuntime {
                    $0.paused = true
                    $0.activeTaskId = id
                    $0.activeName = current.filename
                    $0.activeProgress = progress
                    $0.speedBytesPerSec = 0
                    $0.etaSeconds = -1
                    $0.message = "已暂停 \(current.filename)（\(committed / 1024)KB 已落盘）"
                }
                return
            }
            guard let fresh = try? db.task(id: id), fresh.status != TaskStatus.cancelled else {
                try? fm.removeItem(at: partFile)
                return
            }
            if committed >= total { break }

            let remaining = total - committed
            let free = availableBytes()
            if free < remaining + 32 * 1024 * 1024 {
                let msg = "手机存储空间不足：还需 \(remaining / 1024 / 1024)MB，可用 \(free < Int64.max ? "\(free / 1024 / 1024)MB" : "未知")"
                try? db.updateTaskProgress(id: id, status: TaskStatus.failed, offset: committed,
                                           chunkBytes: Int64(policy.currentBytes), attempts: attempts, error: msg, now: nowMs())
                log.e(TransferManager.tag, msg)
                return
            }
            let want = Int(min(Int64(policy.currentBytes), remaining))
            do {
                if !fm.fileExists(atPath: partFile.path) { fm.createFile(atPath: partFile.path, contents: nil) }
                let out = try FileHandle(forWritingTo: partFile)
                let counter = ByteCounter()
                let received: Int64
                do {
                    try out.seekToEnd()
                    let n = try scheduler.submit(priority: PtpScheduler.priorityTransfer) { client in
                        try client.getPartialObject(handle: current.handle, offset: committed, length: want) { chunk in
                            try out.write(contentsOf: Data(chunk))
                            counter.n += Int64(chunk.count)
                        }
                    }.wait()
                    try? out.synchronize()
                    try? out.close()
                    received = n > 0 ? n : counter.n
                } catch {
                    try? out.close()
                    throw error
                }
                if received <= 0 { throw PtpIOError("相机返回 0 字节（offset=\(committed)）") }
                committed = min(total, committed + received)
                policy.onChunkSuccess()
                let now = nowMs()
                let dtMs = now - lastSampleAt
                if dtMs >= 350 {
                    let inst = Double(committed - lastSampleBytes) * 1000.0 / Double(dtMs)
                    smoothedSpeed = smoothedSpeed <= 0 ? inst : smoothedSpeed * 0.65 + inst * 0.35
                    lastSampleAt = now
                    lastSampleBytes = committed
                }
                let etaSec: Int64 = (smoothedSpeed > 1024 && committed < total)
                    ? max(1, Int64(Double(total - committed) / smoothedSpeed))
                    : -1
                let nextStatus = committed >= total ? TaskStatus.verifying : TaskStatus.partial
                try? db.updateTaskProgress(id: id, status: nextStatus, offset: committed,
                                           chunkBytes: Int64(policy.currentBytes), attempts: attempts, error: nil, now: nowMs())
                let progress = total > 0 ? Double(committed) / Double(total) : 1.0
                publishRuntime {
                    $0.activeTaskId = id
                    $0.activeName = current.filename
                    $0.activeProgress = progress
                    $0.message = "正在传输 \(current.filename)"
                    $0.paused = false
                    $0.speedBytesPerSec = Int64(smoothedSpeed)
                    $0.etaSeconds = etaSec
                }
            } catch {
                let fileLen: Int64
                if fm.fileExists(atPath: partFile.path) {
                    fileLen = ((try? fm.attributesOfItem(atPath: partFile.path))?[.size] as? NSNumber)?.int64Value ?? committed
                } else {
                    fileLen = committed
                }
                committed = min(total, max(committed, fileLen))
                let errMsg = "\(String(describing: type(of: error))): \(error.localizedDescription)"
                attempts += 1
                policy.onNetworkFailure()
                log.w(TransferManager.tag, "\(current.filename) 传输中断（\(attempts)/\(RetryPolicy.MAX_ATTEMPTS)）：\(errMsg)，已落盘 \(committed)/\(total)")
                if attempts >= RetryPolicy.MAX_ATTEMPTS {
                    try? db.updateTaskProgress(id: id, status: TaskStatus.failed, offset: committed,
                                               chunkBytes: Int64(policy.currentBytes), attempts: attempts,
                                               error: "重试 \(attempts) 次仍失败：\(errMsg)", now: nowMs())
                    publishRuntime { $0.message = "传输失败（已隔离，不影响其他任务）：\(current.filename)" }
                    log.e(TransferManager.tag, "任务 #\(id) 已隔离为 FAILED：\(current.filename)")
                    return
                }
                try? db.updateTaskProgress(id: id, status: TaskStatus.waitingRetry, offset: committed,
                                           chunkBytes: Int64(policy.currentBytes), attempts: attempts, error: errMsg, now: nowMs())
                let progress = total > 0 ? Double(committed) / Double(total) : 0
                publishRuntime {
                    $0.activeTaskId = id
                    $0.activeName = current.filename
                    $0.activeProgress = progress
                    $0.message = "传输中断，准备第 \(attempts + 1) 次尝试：\(current.filename)"
                }
                if !(error is PtpException), connection.currentClient() != nil {
                    // The command socket is suspect even if the event socket has not fired yet.
                    connection.recoverFromCommandFailure(errMsg)
                }
                if connection.currentClient() == nil {
                    publishRuntime {
                        $0.waitingForCamera = true
                        $0.message = "连接中断，等待相机重连后从 \(committed / 1024)KB 继续：\(current.filename)"
                    }
                    if !waitForCamera() { return }
                    publishRuntime { $0.waitingForCamera = false }
                    if settings.current.queuePaused { continue }
                    Thread.sleep(forTimeInterval: 0.3)
                } else {
                    Thread.sleep(forTimeInterval: Double(RetryPolicy.backoffMs(attempts)) / 1000.0)
                }
                continue
            }
        }

        // Verification: exact PTP size + container signature (+ JPEG EOI) then streaming SHA-256.
        try? db.updateTaskStatusWithOffset(id: id, status: TaskStatus.verifying, offset: committed, error: nil, now: nowMs())
        let validated = MediaValidator.validate(fileURL: partFile, ext: current.ext, expectedSize: total)
        if !validated.ok {
            let headerBad = validated.exists && validated.sizeOk && !validated.headerOk
            attempts += 1
            log.e(TransferManager.tag, "校验失败 \(current.filename)：\(validated.detail)（第 \(attempts) 次）")
            if attempts >= RetryPolicy.MAX_ATTEMPTS {
                try? db.updateTaskStatusWithOffset(id: id, status: TaskStatus.failed, offset: headerBad ? 0 : committed,
                                                   error: "文件校验失败：\(validated.detail)", now: nowMs())
                return
            }
            if headerBad { try? fm.removeItem(at: partFile) }
            let newOffset: Int64 = headerBad ? 0 : min(committed, total)
            try? db.updateTaskProgress(id: id, status: TaskStatus.queued, offset: newOffset,
                                       chunkBytes: Int64(policy.currentBytes), attempts: attempts,
                                       error: "校验失败，准备重新传输：\(validated.detail)", now: nowMs())
            Thread.sleep(forTimeInterval: 0.3)
            return
        }
        let sha: String
        do {
            sha = try Sha256.ofFile(partFile)
        } catch {
            try? db.updateTaskStatusWithOffset(id: id, status: TaskStatus.failed, offset: committed,
                                               error: "计算 SHA-256 失败：\(error.localizedDescription)", now: nowMs())
            return
        }
        var uri: String?
        var lastErr: Error?
        for _ in 1...2 {
            do {
                uri = try MediaPublisher.publish(partFile: partFile, filename: current.filename, ext: current.ext,
                                                 documentsBase: documentsBase, mediaRoot: mediaRoot, nowMs: nowMs())
                lastErr = nil
                break
            } catch {
                lastErr = error
                Thread.sleep(forTimeInterval: 0.3)
            }
        }
        guard let publishedUri = uri else {
            let msg = "写入文件失败：\(lastErr?.localizedDescription ?? "未知错误")"
            try? db.updateTaskStatusWithOffset(id: id, status: TaskStatus.failed, offset: committed, error: msg, now: nowMs())
            log.e(TransferManager.tag, msg, lastErr)
            publishRuntime { $0.message = "保存失败：\(current.filename)" }
            return
        }
        let now = nowMs()
        do {
            try db.execute("BEGIN IMMEDIATE")
            try db.markTaskCompleted(id: id, mediaUri: publishedUri, now: now)
            try db.upsertLedger(ImportLedgerRecord(
                cameraKey: current.cameraKey, fingerprint: current.remoteFingerprint, sha256: sha,
                filename: current.filename, size: total, mediaUri: publishedUri, importedAt: now))
            try db.markImported(cameraKey: current.cameraKey, fingerprint: current.remoteFingerprint, sha256: sha, now: now)
            try db.execute("COMMIT")
        } catch {
            try? db.execute("ROLLBACK")
            let msg = "写入导入台账失败：\(error.localizedDescription)"
            try? db.updateTaskStatus(id: id, status: TaskStatus.failed, error: msg, now: nowMs())
            log.e(TransferManager.tag, msg, error)
            return
        }
        // For RAW (NEF/NRW/DNG), cache the embedded JPEG preview as the large thumbnail so preview stays
        // sharp and fully offline after import without another PTP round-trip.
        if MediaKinds.isRaw(current.ext) {
            if let jpeg = NefEmbeddedJpeg.extract(fileURL: partFile), !jpeg.isEmpty {
                let key = ThumbCache.keyFor(cameraKey: current.cameraKey, storageId: current.storageId, fingerprint: current.remoteFingerprint)
                _ = thumbCache.put(key: key, large: true, bytes: jpeg)
                log.i(TransferManager.tag, "已缓存 RAW 内嵌预览 \(jpeg.count / 1024)KB：\(current.filename)")
            } else {
                log.w(TransferManager.tag, "RAW 内嵌预览提取失败 \(current.filename)")
            }
        }
        try? fm.removeItem(at: partFile)
        log.i(TransferManager.tag, "传输完成 \(current.filename) size=\(total) attempts=\(attempts) sha=\(sha) uri=\(publishedUri)")
        if current.deleteAfterTransfer {
            // Only after bytes were verified, published and recorded in the ledger.
            let latest = (try? db.task(id: id)) ?? current
            deleteCameraOriginal(latest)
        }
    }

    // MARK: - Delete camera original

    private func scheduleDeleteDrain(delaySeconds: Double) {
        deleteDrainLock.lock()
        if deleteDrainScheduled {
            deleteDrainLock.unlock()
            return
        }
        deleteDrainScheduled = true
        deleteDrainLock.unlock()
        DispatchQueue.global().asyncAfter(deadline: .now() + delaySeconds) { [weak self] in
            guard let self = self else { return }
            self.deleteDrainLock.lock()
            self.deleteDrainScheduled = false
            self.deleteDrainLock.unlock()
            self.workerQueue.async { self.drainPendingCameraDeletes() }
        }
    }

    func drainPendingCameraDeletes() {
        let pending = (try? db.pendingCameraDeletes()) ?? []
        for task in pending {
            if connection.currentClient() == nil { return }
            deleteCameraOriginal(task)
        }
    }

    /// PTP object handles are session-scoped: after reconnecting the stored handle may be stale or reassigned.
    /// Verify it still points at the same filename+size; otherwise re-enumerate the card. Returns nil only
    /// when the object truly is no longer on the card.
    private func resolveDeleteHandle(_ task: TransferTaskRecord) throws -> Int? {
        func matches(_ info: PtpObjectInfo) -> Bool {
            info.filename.lowercased() == task.filename.lowercased()
                && (task.totalBytes <= 0 || info.compressedSize == task.totalBytes)
        }
        do {
            let info = try scheduler.submit(priority: PtpScheduler.priorityTransfer) { c in try c.getObjectInfo(task.handle) }.wait()
            if matches(info) { return task.handle }
        } catch let e as PtpException {
            if e.code != Ptp.RESP_INVALID_OBJECT_HANDLE { throw e }
        }
        let handles = try scheduler.submit(priority: PtpScheduler.priorityTransfer) { c in
            try c.getObjectHandles(task.storageId, format: 0, parent: 0)
        }.wait()
        for h in handles where h != task.handle {
            do {
                let info = try scheduler.submit(priority: PtpScheduler.priorityTransfer) { c in try c.getObjectInfo(h) }.wait()
                if matches(info) { return h }
            } catch let e as PtpException {
                if e.code != Ptp.RESP_INVALID_OBJECT_HANDLE { throw e }
            }
        }
        return nil
    }

    func deleteCameraOriginal(_ task: TransferTaskRecord) {
        do {
            guard let handle = try resolveDeleteHandle(task) else {
                try? db.deleteHandles(cameraKey: task.cameraKey, storageId: task.storageId, handles: [task.handle])
                try? db.updateDeleteResult(id: task.id, done: true, error: nil, now: nowMs())
                log.i(TransferManager.tag, "相机原片已不存在（已按文件名与大小核对），视为已删除：\(task.filename)")
                return
            }
            var busyAttempt = 0
            while true {
                do {
                    _ = try scheduler.submit(priority: PtpScheduler.priorityTransfer) { c in try c.deleteObject(handle: handle) }.wait()
                    break
                } catch let e as PtpException {
                    // Right after a live shot the camera is still flushing the file to the card and answers
                    // DeviceBusy to DeleteObject; retry briefly before deferring to the background drain.
                    if e.code == Ptp.RESP_DEVICE_BUSY && busyAttempt < 2 {
                        busyAttempt += 1
                        Thread.sleep(forTimeInterval: 0.5 * Double(busyAttempt))
                        continue
                    }
                    throw e
                }
            }
            busyDeleteLock.lock(); busyDeleteRounds.removeValue(forKey: task.id); busyDeleteLock.unlock()
            try? db.deleteHandles(cameraKey: task.cameraKey, storageId: task.storageId, handles: [task.handle, handle])
            try? db.updateDeleteResult(id: task.id, done: true, error: nil, now: nowMs())
            log.i(TransferManager.tag, "已删除相机原片 \(task.filename)（任务 #\(task.id)，句柄 \(handle)）")
        } catch let e as PtpException {
            if e.code == Ptp.RESP_DEVICE_BUSY {
                busyDeleteLock.lock()
                let round = (busyDeleteRounds[task.id] ?? 0) + 1
                if round <= TransferManager.maxBusyDeleteRounds { busyDeleteRounds[task.id] = round } else { busyDeleteRounds.removeValue(forKey: task.id) }
                busyDeleteLock.unlock()
                if round <= TransferManager.maxBusyDeleteRounds {
                    // Treat Busy as transient: keep deleteError null so the scheduled drain picks it up again.
                    try? db.updateDeleteResult(id: task.id, done: false, error: nil, now: nowMs())
                    log.w(TransferManager.tag, "相机正忙，第 \(round) 轮稍后自动重试删除：\(task.filename)")
                    scheduleDeleteDrain(delaySeconds: 3.0 * Double(round))
                } else {
                    let msg = "Ptp DeviceBusy（已重试 \(round) 轮仍忙）"
                    try? db.updateDeleteResult(id: task.id, done: false, error: msg, now: nowMs())
                    log.w(TransferManager.tag, "删除相机原片失败 \(task.filename)：\(msg)")
                }
                return
            }
            let msg = "Ptp \(Ptp.responseName(e.code))"
            try? db.updateDeleteResult(id: task.id, done: false, error: msg, now: nowMs())
            log.w(TransferManager.tag, "删除相机原片失败 \(task.filename)：\(msg)")
        } catch {
            // Link-level failure: keep deleteDone=false with deleteError=null so the next reconnect retries.
            let msg = "\(String(describing: type(of: error))): \(error.localizedDescription)"
            log.w(TransferManager.tag, "删除相机原片中断（重连后会重试）\(task.filename)：\(msg)")
            if connection.currentClient() != nil {
                connection.recoverFromCommandFailure(msg)
            }
        }
    }
}