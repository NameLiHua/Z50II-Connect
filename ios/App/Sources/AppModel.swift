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
            thumbCacheDir: cachesBase.appendingPathComponent("thumbs_v2", isDirectory: true)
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
            return
        }
        dbQueue.async { [weak self] in
            guard let self = self else { return }
            let list = (try? self.database.objectsDescending(cameraKey: key)) ?? []
            let c = (try? self.database.counts(cameraKey: key)) ?? IndexCounts()
            DispatchQueue.main.async {
                guard gen == self.reloadGeneration else { return }
                self.objects = list
                self.counts = c
            }
        }
    }

    func refreshIndex() {
        graph.index.refresh()
        reloadObjects()
    }

    func disconnect() {
        connection.disconnect()
    }

    func setDarkTheme(_ on: Bool) {
        settingsStore.setDarkTheme(on)
    }

    func setDeleteAfterBrowse(_ on: Bool) {
        settingsStore.setDeleteAfterBrowse(on)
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

    // M4/M5 will replace these with TransferManager-backed implementations.
    func enqueueBrowse(_ objects: [CameraObjectRecord]) {
        log.i("Browse", "加入下载队列（M3 占位，共 \(objects.count) 项）")
    }

    func enqueueLocked(_ objects: [CameraObjectRecord]) {
        log.i("Locked", "加入锁定下载队列（M5 占位，共 \(objects.count) 项）")
    }

    func retryTask(_ id: Int64) {
        log.i("Browse", "重试任务 #\(id)（M4 启用）")
    }

    func ensureServiceForTransfer() {}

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