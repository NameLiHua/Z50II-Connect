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

    public init(settings: SettingsStore, db: AppDatabase, log: DiagnosticLog, thumbCacheDir: URL,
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
        self.index = IndexService(db: db, connection: conn, scheduler: sch, log: log)
        self.thumbs = ThumbService(connection: conn, scheduler: sch, cache: cache, log: log)

        conn.onConnected = { [weak self] connected in
            self?.log.i("App", "相机已就绪：\(connected.cameraName) @ \(connected.host)")
        }
        conn.onDisconnected = { [weak self] in
            self?.log.i("App", "连接已断开")
        }
    }
}