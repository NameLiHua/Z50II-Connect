import Foundation
import Combine
import SwiftUI
import PTPCore
import AppCore

final class AppModel: ObservableObject {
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

    private var cancellables = Set<AnyCancellable>()
    private var didAutoConnect = false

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
        let connection = ConnectionService(settings: store, db: database, log: diagnosticLog)

        self.settingsStore = store
        self.log = diagnosticLog
        self.database = database
        self.files = files
        self.connection = connection
        self.settings = store.current

        store.$current
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.settings = $0 }
            .store(in: &cancellables)
        connection.$state.receive(on: DispatchQueue.main).sink { [weak self] in self?.connectionState = $0 }.store(in: &cancellables)
        connection.$pairing.receive(on: DispatchQueue.main).sink { [weak self] in self?.pairing = $0 }.store(in: &cancellables)
        connection.$deviceInfo.receive(on: DispatchQueue.main).sink { [weak self] in self?.deviceInfo = $0 }.store(in: &cancellables)
        connection.$storageInfos.receive(on: DispatchQueue.main).sink { [weak self] in self?.storageInfos = $0 }.store(in: &cancellables)
        connection.$cameraKey.receive(on: DispatchQueue.main).sink { [weak self] in self?.cameraKey = $0 }.store(in: &cancellables)
    }

    /// Once per process launch, mirroring Android's `autoTried` in AppRoot.kt.
    func autoConnectOnLaunchIfNeeded() {
        guard !didAutoConnect else { return }
        didAutoConnect = true
        if case .disconnected = connection.currentState, settings.autoReconnect, !settings.lastHost.isEmpty {
            connection.tryAutoConnect()
        }
    }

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