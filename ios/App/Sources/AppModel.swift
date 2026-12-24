import Foundation
import Combine
import SwiftUI
import PTPCore
import AppCore

final class AppModel: ObservableObject {
    let graph: AppGraph
    let settingsStore: SettingsStore
    let log: DiagnosticLog
    let database: AppDatabase
    let connection: ConnectionService
    let files: FileStore

    @Published private(set) var settings: AppSettings
    @Published private(set) var connectionState: ConnectionState = .disconnected
    @Published private(set) var pairing = SmartPairingState()
    @Published private(set) var deviceInfo: PtpDeviceInfo?
    @Published private(set) var storageInfos: [PtpStorageInfo] = []
    @Published private(set) var cameraKey: String?

    // Browse (M3)
    @Published private(set) var indexState = IndexSyncState()
    @Published private(set) var objects: [CameraObjectRecord] = []
    @Published private(set) var counts = IndexCounts()

    // Transfer (M4)
    @Published private(set) var transferRuntime = TransferRuntimeState()
    @Published private(set) var transferSummary = TransferSummary()
    @Published private(set) var transferTasks: [TransferTaskRecord] = []
    @Published private(set) var lockedState = LockedScanState()
    @Published private(set) var liveState = LiveState()
    @Published private(set) var protectedObjects: [CameraObjectRecord] = []
    @Published var showQueueSheet = false
    @Published private(set) var thumbCacheBytes: Int64 = 0

    private var cancellables = Set<AnyCancellable>()
    private var didAutoConnect = false
    private let dbQueue = DispatchQueue(label: "z50ii.model.db", qos: .userInitiated)
    private var reloadGeneration = 0

    #if DEBUG
    @Published private(set) var demoRunning = false
    private var demoServer: DemoPtpServer?
    #endif

    init() {
        let fm = FileManager.default
        let supportBase = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? fm.temporaryDirectory
        let supportDir = supportBase.appendingPathComponent("Z50IIConnect", isDirectory: true)
        try? fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let docsBase = (try? fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? fm.temporaryDirectory
        let cachesBase = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory

        let store = SettingsStore()
        let diagnosticLog = DiagnosticLog(
            fileURL: supportDir.appendingPathComponent("diagnostics.log"),
            enabled: { store.current.diagnosticsEnabled }
        )
        let dbURL = supportDir.appendingPathComponent("z50ii.sqlite")
        let database: AppDatabase
        if let opened = try? AppDatabase(path: dbURL.path) {
            database = opened
        } else {
            database = try! AppDatabase.inMemory()
        }
        let files = FileStore(documentsBase: docsBase, cachesBase: cachesBase)
        let graph = AppGraph(
            settings: store, db: database, log: diagnosticLog,
            thumbCacheDir: cachesBase.appendingPathComponent("thumbs_v2", isDirectory: true),
            partsDir: supportDir.appendingPathComponent("transfer_parts", isDirectory: true),
            documentsBase: docsBase,
            mediaRoot: files.mediaDirectory
        )

        self.graph = graph
        self.settingsStore = store
        self.log = diagnosticLog
        self.database = database
        self.files = files
        self.connection = graph.connection
        self.settings = store.current

        store.$current
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.settings = $0 }
            .store(in: &cancellables)
        connection.$state.receive(on: DispatchQueue.main).sink { [weak self] st in
            guard let self = self else { return }
            self.connectionState = st
            if case .connected = st { self.reloadObjects() }
        }.store(in: &cancellables)
        connection.$pairing.receive(on: DispatchQueue.main).sink { [weak self] in self?.pairing = $0 }.store(in: &cancellables)
        connection.$deviceInfo.receive(on: DispatchQueue.main).sink { [weak self] in self?.deviceInfo = $0 }.store(in: &cancellables)
        connection.$storageInfos.receive(on: DispatchQueue.main).sink { [weak self] in self?.storageInfos = $0 }.store(in: &cancellables)
        connection.$cameraKey.receive(on: DispatchQueue.main).sink { [weak self] in self?.cameraKey = $0 }.store(in: &cancellables)
        graph.index.$state.receive(on: DispatchQueue.main).sink { [weak self] st in
            self?.indexState = st
            self?.reloadObjects()
        }.store(in: &cancellables)
        graph.transfer.$runtime.receive(on: DispatchQueue.main).sink { [weak self] rt in
            guard let self = self else { return }
            self.transferRuntime = rt
            self.reloadTransfer()
            if rt.activeTaskId == nil { self.reloadObjects() }
        }.store(in: &cancellables)
        graph.transfer.$lockedState.receive(on: DispatchQueue.main).sink { [weak self] st in
            self?.lockedState = st
            if !st.scanning { self?.reloadObjects() }
        }.store(in: &cancellables)
        graph.live.$state.receive(on: DispatchQueue.main).sink { [weak self] st in
            self?.liveState = st
        }.store(in: &cancellables)
        graph.transfer.startLockedPolling()
        // App launch: resume 即拍即传 if it was left enabled (Android TransferService.start → live.resumeIfEnabled()).
        graph.live.resumeIfEnabled()
    }

    /// Once per process launch, mirroring Android's `autoTried` in AppRoot.kt.
    func autoConnectOnLaunchIfNeeded() {
        guard !didAutoConnect else { return }
        didAutoConnect = true
        if case .disconnected = connection.currentState, settings.autoReconnect, !settings.lastHost.isEmpty {
            connection.tryAutoConnect()
        }
    }

    // MARK: - Browse (M3)

    var indexService: IndexService { graph.index }
    var thumbs: ThumbService { graph.thumbs }

    /// Reloads the object list + counts for the current camera from SQLite on a background queue.
    /// Out-of-order completions are dropped via a generation counter (main thread only).
    func reloadObjects() {
        reloadGeneration += 1
        let gen = reloadGeneration
        guard let key = connection.currentCameraKey else {
            objects = []
            counts = IndexCounts()
            protectedObjects = []
            return
        }
        dbQueue.async { [weak self] in
            guard let self = self else { return }
            let list = (try? self.database.objectsDescending(cameraKey: key)) ?? []
            let c = (try? self.database.counts(cameraKey: key)) ?? IndexCounts()
            let prot = (try? self.database.protectedObjects(cameraKey: key)) ?? []
            DispatchQueue.main.async {
                guard gen == self.reloadGeneration else { return }
                self.objects = list
                self.counts = c
                self.protectedObjects = prot
            }
        }
    }

    func refreshIndex() {
        graph.index.refresh()
        reloadObjects()
    }

    func disconnect() {
        if graph.live.currentState.active { graph.live.disable() }
        connection.disconnect()
    }

    /// Called when the app returns to the foreground (scenePhase == .active).
    func onAppForeground() {
        graph.onAppForeground()
    }

    func setDarkTheme(_ on: Bool) {
        settingsStore.setDarkTheme(on)
    }

    func setDeleteAfterBrowse(_ on: Bool) {
        settingsStore.setDeleteAfterBrowse(on)
    }

    // MARK: Locked settings (M5)

    func setImportPreviouslyLocked(_ on: Bool) {
        settingsStore.setImportPreviouslyLocked(on)
        log.i("Locked", on ? "开启后：所有锁定且未导入过的照片和视频都会进入传输队列"
                           : "关闭后：首次扫描会把当前所有锁定内容记为基线，不导入旧锁定内容")
    }

    func setLockedWatchEnabled(_ on: Bool) {
        settingsStore.setLockedWatchEnabled(on)
        log.i("Locked", on ? "已开启锁定增量监听" : "已关闭锁定增量监听；新锁定内容可在锁定页手动重扫")
    }

    func setDeleteAfterLocked(_ on: Bool) {
        settingsStore.setDeleteAfterLocked(on)
    }

    // MARK: Live / 即拍即传 (M6)

    func enableLive() {
        graph.live.enable()
        graph.transfer.requestServiceIfNeeded()
    }

    func disableLive() {
        graph.live.disable()
    }

    func setDeleteAfterLive(_ on: Bool) {
        settingsStore.setDeleteAfterLive(on)
    }

    // MARK: Queue / cache / diagnostics helpers (M7)

    /// Retries every FAILED task (Android SettingsScreen 的「重试 (n)」).
    func retryAllFailed() {
        let failed = (try? database.failedTasks(limit: 30)) ?? []
        failed.forEach { graph.transfer.retryTask(id: $0.id) }
    }

    func reloadThumbCacheBytes() {
        let cache = graph.thumbCache
        dbQueue.async { [weak self] in
            let bytes = cache.totalBytes()
            DispatchQueue.main.async { self?.thumbCacheBytes = bytes }
        }
    }

    func clearThumbCache() {
        graph.thumbCache.clear()
        graph.log.i("Cache", "已清理缩略图缓存")
        reloadThumbCacheBytes()
    }

    /// Summary text for the clipboard (same composition as ConnectionDoctorView).
    func doctorSummaryText() -> String {
        let checks = ConnectionDoctorCore.inspect(
            interfaces: NetworkUtils.localIPv4Interfaces(),
            stateSummary: connection.stateSummary()
        )
        return ConnectionDoctorCore.summary(checks: checks, extra: log.readTail(maxLines: 80))
    }

    func clearDiagnosticsLog() {
        graph.log.clear()
    }

    /// Latest non-cancelled transfer task for this object (any mode), mirroring the preview status lookup.
    func activeTask(for obj: CameraObjectRecord) -> TransferTaskRecord? {
        try? database.findActiveOrCompleted(cameraKey: obj.cameraKey, storageId: obj.storageId, handle: obj.handle, totalBytes: obj.size)
    }

    /// Resolves the local media path of an imported object (ledger first, then completed task).
    func mediaURL(for obj: CameraObjectRecord) -> URL? {
        var uri: String?
        if let ledger = try? database.findLedger(cameraKey: obj.cameraKey, fingerprint: obj.fingerprint) {
            uri = ledger.mediaUri
        }
        if uri == nil, let task = activeTask(for: obj), task.status == TaskStatus.completed {
            uri = task.mediaUri
        }
        guard let u = uri else { return nil }
        let url = files.resolve(mediaUri: u)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Transfer (M4)

    var transfer: TransferManager { graph.transfer }

    func reloadTransfer() {
        dbQueue.async { [weak self] in
            guard let self = self else { return }
            let recent = (try? self.database.recentTasks(limit: 120)) ?? []
            let pending = (try? self.database.countPendingTasks()) ?? 0
            let failed = (try? self.database.countFailedTasks()) ?? 0
            let completed = (try? self.database.scalarInt("SELECT COUNT(*) FROM transfer_tasks WHERE status = 'COMPLETED'")) ?? 0
            let summary = TransferSummary(runtime: self.graph.transfer.currentRuntime, pending: pending,
                                          failed: failed, completed: Int(completed))
            DispatchQueue.main.async {
                self.transferTasks = recent
                self.transferSummary = summary
            }
        }
    }

    func enqueueBrowse(_ objects: [CameraObjectRecord]) {
        let r = graph.transfer.enqueue(objects, mode: ObjectKeys.modeBrowse)
        log.i("Browse", r.message)
    }

    func enqueueLocked(_ objects: [CameraObjectRecord]) {
        let r = graph.transfer.enqueue(objects, mode: ObjectKeys.modeLocked)
        log.i("Locked", r.message)
    }

    func retryTask(_ id: Int64) {
        graph.transfer.retryTask(id: id)
    }

    func cancelTask(_ id: Int64) {
        graph.transfer.cancelTask(id: id)
    }

    func cancelAllPending() {
        let n = graph.transfer.cancelAllPending()
        log.i("Queue", "取消全部待传任务 \(n) 项")
        reloadTransfer()
        reloadObjects()
    }

    func setQueuePaused(_ paused: Bool) {
        graph.transfer.setQueuePaused(paused)
    }

    func ensureServiceForTransfer() {
        graph.transfer.requestServiceIfNeeded()
    }

    func refreshLockedStatus() {
        graph.transfer.refreshLockedStatus()
    }

    func startLockedScan() {
        graph.transfer.startLockedScan(forceFullScan: false)
        graph.transfer.requestServiceIfNeeded()
    }

    func resetLockedBaseline() {
        graph.transfer.resetLockedBaseline()
    }

    func setLockedPageVisible(_ visible: Bool) {
        graph.transfer.setLockedPageVisible(visible)
    }

    // MARK: - Debug demo camera

    #if DEBUG
    func startDemoCameraAndConnect() {
        if demoServer == nil {
            do {
                let server = try DemoPtpServer(requestedPort: Ptp.DEFAULT_PORT).start()
                demoServer = server
                demoRunning = true
                log.i("Demo", "模拟相机已启动：\(server.host):\(server.port)，配对码 \(server.pairingCode)")
            } catch {
                log.e("Demo", "启动模拟相机失败", error)
                return
            }
        }
        connection.connectHotspot(host: "127.0.0.1", port: demoServer?.port ?? Ptp.DEFAULT_PORT)
    }

    func stopDemoCamera() {
        demoServer?.close()
        demoServer = nil
        demoRunning = false
        log.i("Demo", "模拟相机已停止")
    }
    #endif
}