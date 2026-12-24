import Foundation
import Combine
import PTPCore

/// Mirrors Android `transfer/LiveCaptureEngine.kt` `LiveState`.
public struct LiveState: Equatable {
    public var active: Bool
    public var paused: Bool
    public var baselineCount: Int
    public var detected: Int
    public var lastDetectedName: String
    public var lastMessage: String

    public init(
        active: Bool = false,
        paused: Bool = false,
        baselineCount: Int = 0,
        detected: Int = 0,
        lastDetectedName: String = "",
        lastMessage: String = ""
    ) {
        self.active = active
        self.paused = paused
        self.baselineCount = baselineCount
        self.detected = detected
        self.lastDetectedName = lastDetectedName
        self.lastMessage = lastMessage
    }
}

/// "即拍即传": once enabled, all handles currently on the card become the baseline (LiveSeen rows).
/// New handles are discovered from three independent sources: the event socket (0x4002/0xC101/0x400D),
/// Nikon's 0x90C7 event queue polling, and a periodic handles-diff fallback. Both photos (subject to
/// the photo format filter) and videos are queued immediately with highest priority.
///
/// iOS port notes:
/// - Android coroutines/Flows are replaced by generation-token threads (one per loop) so `disable()` /
///   re-enable cancels the previous engine without blocking.
/// - Only runs while the app is in the foreground (no background service on iOS); connection loss pauses
///   the engine and it resumes automatically after the reconnect supervisor restores the session.
public final class LiveCaptureEngine: ObservableObject {
    public static let tag = "Live"

    private let db: AppDatabase
    private let connection: ConnectionService
    private let scheduler: PtpScheduler
    private let transfer: TransferManager
    private let settings: SettingsStore
    private let log: DiagnosticLog

    @Published public private(set) var state = LiveState()

    private let lock = NSLock()
    private var storedState = LiveState()
    private var generation = 0
    private var engineRunning = false
    private var baselineReady = false
    private var inFlight = Set<Int>()

    public init(
        db: AppDatabase,
        connection: ConnectionService,
        scheduler: PtpScheduler,
        transfer: TransferManager,
        settings: SettingsStore,
        log: DiagnosticLog
    ) {
        self.db = db
        self.connection = connection
        self.scheduler = scheduler
        self.transfer = transfer
        self.settings = settings
        self.log = log
        // Source 1: event socket push (0x4002 / 0xC101 / 0x400D).
        connection.addEventListener { [weak self] ev in
            self?.handleEvent(ev)
        }
    }

    public var currentState: LiveState {
        lock.lock(); defer { lock.unlock() }
        return storedState
    }

    // MARK: - Public control

    /// User pressed the switch ON: rebuild baseline from whatever is on the camera right now.
    public func enable() {
        settings.setLiveModeEnabled(true)
        startEngine(freshBaseline: true)
    }

    /// Called after app restart / reconnect: keep persisted LiveSeen baseline so photos taken meanwhile are not lost.
    public func resumeIfEnabled() {
        guard settings.current.liveModeEnabled else { return }
        lock.lock()
        let alreadyRunning = engineRunning && storedState.active
        lock.unlock()
        if alreadyRunning { return }
        startEngine(freshBaseline: false)
    }

    public func disable() {
        settings.setLiveModeEnabled(false)
        lock.lock()
        generation += 1
        engineRunning = false
        baselineReady = false
        let cur = storedState
        let next = LiveState(
            active: false,
            paused: false,
            baselineCount: cur.baselineCount,
            detected: cur.detected,
            lastDetectedName: "",
            lastMessage: "即拍即传已关闭"
        )
        storedState = next
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.state = next }
        log.i(Self.tag, "即拍即传已关闭（累计发现 \(cur.detected) 张新照片）")
    }

    private func startEngine(freshBaseline: Bool) {
        lock.lock()
        generation += 1
        let gen = generation
        engineRunning = true
        baselineReady = false
        lock.unlock()

        publishState(LiveState(
            active: true,
            paused: false,
            baselineCount: 0,
            detected: 0,
            lastDetectedName: "",
            lastMessage: "准备即拍即传，读取相机现有照片作为基线…"
        ))
        log.i(Self.tag, "启动即拍即传 freshBaseline=\(freshBaseline)")

        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.baselineLoop(gen: gen, fresh: freshBaseline)
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.pollLoop(gen: gen)
        }
    }

    // MARK: - State helpers

    private func publishState(_ s: LiveState) {
        lock.lock()
        storedState = s
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.state = s }
    }

    private func updateState(_ transform: (inout LiveState) -> Void) {
        lock.lock()
        var s = storedState
        transform(&s)
        storedState = s
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.state = s }
    }

    private func isActiveLocked(_ gen: Int) -> Bool {
        gen == generation && engineRunning
    }

    private func isActive(_ gen: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return isActiveLocked(gen)
    }

    private func isBaselineReady() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return baselineReady
    }

    private func setBaselineReady() {
        lock.lock(); baselineReady = true; lock.unlock()
    }

    private func snapshotConnected() -> ConnectedInfo? {
        if case .connected(let info) = connection.currentState { return info }
        return nil
    }

    private func sleepInterruptible(_ gen: Int, _ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if !isActive(gen) { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    // MARK: - Baseline loop

    private func baselineLoop(gen: Int, fresh: Bool) {
        while isActive(gen) {
            guard let st = snapshotConnected() else {
                sleepInterruptible(gen, 0.1)
                continue
            }
            do {
                try ensureBaseline(gen: gen, st: st, fresh: fresh)
                return
            } catch {
                guard isActive(gen) else { return }
                log.w(Self.tag, "初始化即拍即传基线失败，准备重试：\(error.localizedDescription)")
                updateState { s in
                    s.paused = true
                    s.lastMessage = "读取相机现有照片失败，等待重连后重试：\(error.localizedDescription)"
                }
                sleepInterruptible(gen, 1.5)
            }
        }
    }

    private func ensureBaseline(gen: Int, st: ConnectedInfo, fresh: Bool) throws {
        let cameraKey = st.cameraKey
        var existingAny = false
        for card in st.cardIds {
            let handles = (try? db.liveSeenHandles(cameraKey: cameraKey, storageId: card)) ?? []
            if !handles.isEmpty { existingAny = true; break }
        }
        if fresh || !existingAny {
            if fresh { try db.clearLiveSeen(cameraKey: cameraKey) }
            let now = nowMs()
            var count = 0
            for card in st.cardIds {
                guard isActive(gen) else { return }
                let handles = try scheduler.submit(priority: PtpScheduler.priorityLivePoll) { c in
                    try c.getObjectHandles(card, format: 0, parent: 0)
                }.wait()
                guard isActive(gen) else { return }
                var i = 0
                while i < handles.count {
                    let end = min(i + 500, handles.count)
                    try db.insertLiveSeen(cameraKey: cameraKey, storageId: card, handles: Array(handles[i..<end]), now: now)
                    i = end
                }
                count += handles.count
            }
            guard isActive(gen) else { return }
            setBaselineReady()
            updateState { s in
                s.active = true
                s.paused = false
                s.baselineCount = count
                s.lastMessage = "监听中：现有 \(count) 个对象已设为基线，新拍的照片会自动传入"
            }
            log.i(Self.tag, "即拍即传基线完成：\(count) 个对象（fresh=\(fresh)）")
        } else {
            guard isActive(gen) else { return }
            setBaselineReady()
            updateState { s in
                s.active = true
                s.paused = false
                s.lastMessage = "监听中：已恢复上次基线，继续检查相机新照片"
            }
            log.i(Self.tag, "即拍即传恢复既有基线（未重建）")
        }
    }

    // MARK: - Poll loop (source 2 + 3)

    private func pollLoop(gen: Int) {
        while isActive(gen) && !isBaselineReady() {
            sleepInterruptible(gen, 0.05)
        }
        while isActive(gen) {
            guard let connected = snapshotConnected() else {
                updateState { s in
                    s.paused = true
                    s.lastMessage = "连接中断，等待自动重连后继续即拍即传…"
                }
                while isActive(gen) && snapshotConnected() == nil {
                    sleepInterruptible(gen, 0.1)
                }
                guard isActive(gen) else { return }
                updateState { s in
                    s.paused = false
                    s.lastMessage = "相机已重连，继续即拍即传监听"
                }
                continue
            }
            do {
                try pollOnce(gen: gen, connected: connected)
                sleepInterruptible(gen, 2.2)
            } catch let e as PtpException {
                log.w(Self.tag, "即拍即传轮询 PTP 错误：\(Ptp.responseName(e.code))")
                sleepInterruptible(gen, 1.5)
            } catch {
                guard isActive(gen) else { return }
                log.w(Self.tag, "即拍即传轮询失败：\(error.localizedDescription)")
                if connection.currentClient() != nil {
                    connection.recoverFromCommandFailure(error.localizedDescription)
                }
                updateState { s in
                    s.paused = true
                    s.lastMessage = "等待相机重连后继续监听…"
                }
                while isActive(gen) && snapshotConnected() == nil {
                    sleepInterruptible(gen, 0.1)
                }
                guard isActive(gen) else { return }
                updateState { s in
                    s.paused = false
                    s.lastMessage = "相机已重连，继续即拍即传监听"
                }
            }
        }
    }

    private func pollOnce(gen: Int, connected: ConnectedInfo) throws {
        // Source 2: Nikon 0x90C7 event queue.
        if connection.deviceInfo?.supportsOperation(Ptp.OP_NIKON_GET_EVENT) == true {
            let queued = try scheduler.submit(priority: PtpScheduler.priorityLivePoll) { c in
                try c.getNikonEventQueue()
            }.wait()
            for ev in queued where isAddedEvent(ev.code) {
                guard let handle = eventHandle(ev) else { continue }
                processCandidate(gen: gen, st: connected, handle: handle, storageHint: nil)
            }
        }
        // Source 3: periodic handles diff fallback.
        for card in connected.cardIds {
            guard isActive(gen) else { return }
            let handles = try scheduler.submit(priority: PtpScheduler.priorityLivePoll) { c in
                try c.getObjectHandles(card, format: 0, parent: 0)
            }.wait()
            let seen = Set((try db.liveSeenHandles(cameraKey: connected.cameraKey, storageId: card)))
            let fresh = handles.filter { !seen.contains($0) }.sorted()
            for h in fresh {
                guard isActive(gen) else { return }
                processCandidate(gen: gen, st: connected, handle: h, storageHint: card)
            }
        }
    }

    // MARK: - Event socket (source 1)

    private func isAddedEvent(_ code: Int) -> Bool {
        code == Ptp.EVENT_OBJECT_ADDED
            || code == Ptp.EVENT_OBJECT_ADDED_IN_SDRAM
            || code == Ptp.EVENT_NIKON_OBJECT_ADDED_VARIANT
    }

    private func eventHandle(_ ev: PtpEvent) -> Int? {
        guard let first = ev.params.first else { return nil }
        return Int(first)
    }

    private func handleEvent(_ ev: PtpEvent) {
        guard isAddedEvent(ev.code) else { return }
        guard let handle = eventHandle(ev) else { return }
        lock.lock()
        let ready = engineRunning && baselineReady
        let gen = generation
        lock.unlock()
        guard ready else { return }
        guard let st = snapshotConnected() else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.processCandidate(gen: gen, st: st, handle: handle, storageHint: nil)
        }
    }

    // MARK: - Candidate processing

    private func processCandidate(gen: Int, st: ConnectedInfo, handle: Int, storageHint: Int64?) {
        lock.lock()
        if !isActiveLocked(gen) || inFlight.contains(handle) {
            lock.unlock()
            return
        }
        inFlight.insert(handle)
        lock.unlock()
        defer {
            lock.lock()
            inFlight.remove(handle)
            lock.unlock()
        }

        do {
            let cameraKey = st.cameraKey
            let info = try scheduler.submit(priority: PtpScheduler.priorityLivePoll) { c in
                try c.getObjectInfo(handle)
            }.wait()
            guard isActive(gen) else { return }
            let storageId: Int64
            if info.storageId != 0 {
                storageId = info.storageId
            } else if let hint = storageHint {
                storageId = hint
            } else if let first = st.cardIds.first {
                storageId = first
            } else {
                return
            }
            let seen = (try? db.liveSeenHandles(cameraKey: cameraKey, storageId: storageId)) ?? []
            if seen.contains(handle) { return }
            let now = nowMs()
            try db.insertSkeletons([CameraObjectRecord.skeleton(cameraKey: cameraKey, storageId: storageId, handle: handle, now: now)])
            let ext = MediaKinds.extensionOf(info.filename, info.format)
            let kind = MediaKinds.kindOf(ext, info.format)
            let fp = LogicalFingerprint.of(filename: info.filename, size: info.compressedSize)
            let record = CameraObjectRecord(
                cameraKey: cameraKey, storageId: storageId, handle: handle,
                filename: info.filename, ext: ext, format: info.format, kind: kind.rawValue,
                size: info.compressedSize, width: Int(info.imagePixWidth), height: Int(info.imagePixHeight),
                protection: info.protectionStatus,
                captureTimeMs: PtpDatasets.parseCaptureTimeMs(info.captureDate),
                captureDate: info.captureDate, thumbSize: info.thumbCompressedSize,
                infoLoaded: true, fingerprint: fp, imported: false, importedSha256: nil, updatedAt: now
            )
            try db.updateObjectInfo(record)
            // Mark seen before enqueue so event/queue/diff sources never process the same handle twice.
            try db.insertLiveSeen(cameraKey: cameraKey, storageId: storageId, handles: [handle], now: now)
            guard let obj = try? db.findObject(cameraKey: cameraKey, storageId: storageId, handle: handle) else { return }
            let isVideo = obj.isVideo
            let label = isVideo ? "新视频" : "新照片"
            updateState { s in
                s.active = true
                s.detected += 1
                s.lastDetectedName = obj.filename
                s.lastMessage = "发现\(label)：\(obj.filename)（\(obj.size / 1024)KB）"
            }
            log.i(Self.tag, "即拍即传发现新对象 handle=\(handle) \(obj.filename) kind=\(obj.kind) size=\(obj.size)")
            transfer.watchNewObject(obj)
            if obj.isVideo {
                let r = transfer.enqueue([obj], mode: ObjectKeys.modeLive)
                updateState { s in
                    s.lastMessage = r.added > 0 ? "\(label) \(obj.filename) 已自动入队" : "\(label) \(obj.filename) 已存在，跳过"
                }
            } else if obj.kindEnum == ObjectKind.image && settings.current.transferFormat.accepts(ObjectKind.image, obj.ext) {
                let r = transfer.enqueue([obj], mode: ObjectKeys.modeLive)
                updateState { s in
                    s.lastMessage = r.added > 0 ? "\(label) \(obj.filename) 已自动入队" : "\(label) \(obj.filename) 已存在，跳过"
                }
            } else if obj.kindEnum == ObjectKind.image {
                updateState { s in
                    s.lastMessage = "\(label) \(obj.filename) 不符合当前照片格式，未自动传输"
                }
            }
        } catch let e as PtpException {
            log.w(Self.tag, "即拍即传处理 handle=\(handle) 失败：\(Ptp.responseName(e.code))")
        } catch {
            log.w(Self.tag, "即拍即传处理 handle=\(handle) 异常：\(error.localizedDescription)")
        }
    }
}