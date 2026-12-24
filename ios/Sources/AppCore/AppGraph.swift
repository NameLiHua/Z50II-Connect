import Foundation
import Combine

/// Process-wide dependency graph (port of Android `AppGraph.kt`). Owns shared services in one place
/// so the SwiftUI layer and tests wire things identically.
public final class AppGraph {
    public let settings: SettingsStore
    public let db: AppDatabase
    public let log: DiagnosticLog
    public let connection: ConnectionService
    public let scheduler: PtpScheduler
    public let thumbCache: ThumbCache
    public let index: IndexService
    public let thumbs: ThumbService
    public let transfer: TransferManager
    public let live: LiveCaptureEngine

    public init(settings: SettingsStore, db: AppDatabase, log: DiagnosticLog, thumbCacheDir: URL,
                partsDir: URL, documentsBase: URL, mediaRoot: URL,
                enableDiscoveryFallback: Bool = true) {
        self.settings = settings
        self.db = db
        self.log = log
        let conn = ConnectionService(settings: settings, db: db, log: log, enableDiscoveryFallback: enableDiscoveryFallback)
        self.connection = conn
        let sch = PtpScheduler(clientProvider: { [weak conn] in conn?.currentClient() })
        self.scheduler = sch
        let cache = ThumbCache(directory: thumbCacheDir)
        self.thumbCache = cache
        let tm = TransferManager(db: db, connection: conn, scheduler: sch, settings: settings, log: log,
                                 thumbCache: cache, partsDir: partsDir, documentsBase: documentsBase, mediaRoot: mediaRoot)
        self.transfer = tm
        let idx = IndexService(db: db, connection: conn, scheduler: sch, log: log) { [weak tm] cameraKey, storageId, handle in
            tm?.watchNewHandle(cameraKey: cameraKey, storageId: storageId, handle: handle)
        }
        self.index = idx
        self.thumbs = ThumbService(connection: conn, scheduler: sch, cache: cache, log: log)
        self.live = LiveCaptureEngine(db: db, connection: conn, scheduler: sch, transfer: tm, settings: settings, log: log)

        tm.requestForegroundService = { [weak self] in
            self?.log.i("Service", "前台服务已请求（iOS 前台内传输，无系统前台服务）")
        }
        conn.onConnected = { [weak self] connected in
            self?.log.i("App", "相机已就绪：\(connected.cameraName) @ \(connected.host)")
            self?.transfer.resumePending()
            if settings.current.liveModeEnabled { self?.live.resumeIfEnabled() }
        }
        conn.onDisconnected = { [weak self] in
            self?.log.i("App", "连接已断开，传输队列保留在本地等待续传")
        }
    }

    /// Called by the app on launch / foreground (Android `AppGraph.onAppForeground`).
    public func onAppForeground() {
        transfer.resumePending()
        if settings.current.liveModeEnabled { live.resumeIfEnabled() }
    }
}