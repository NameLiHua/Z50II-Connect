import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public struct DatabaseError: Error, LocalizedError, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
    public var errorDescription: String? { message }
}

public struct CameraRecord: Equatable {
    public var cameraKey: String
    public var name: String
    public var lastHost: String
    public var lastPort: Int
    public var lastTopology: String
    public var lastConnectedAt: Int64

    public init(cameraKey: String, name: String, lastHost: String = "", lastPort: Int = 15740,
                lastTopology: String = "", lastConnectedAt: Int64 = 0) {
        self.cameraKey = cameraKey
        self.name = name
        self.lastHost = lastHost
        self.lastPort = lastPort
        self.lastTopology = lastTopology
        self.lastConnectedAt = lastConnectedAt
    }
}

public struct CameraObjectRecord: Equatable {
    public var cameraKey: String
    public var storageId: Int64
    public var handle: Int
    public var filename: String
    public var ext: String
    public var format: Int
    public var kind: String
    public var size: Int64
    public var width: Int
    public var height: Int
    public var protection: Int
    public var captureTimeMs: Int64?
    public var captureDate: String
    public var thumbSize: Int64
    public var infoLoaded: Bool
    public var fingerprint: String
    public var imported: Bool
    public var importedSha256: String?
    public var updatedAt: Int64

    public init(cameraKey: String, storageId: Int64, handle: Int, filename: String = "", ext: String = "",
                format: Int = 0, kind: String = "OTHER", size: Int64 = 0, width: Int = 0, height: Int = 0,
                protection: Int = 0, captureTimeMs: Int64? = nil, captureDate: String = "", thumbSize: Int64 = 0,
                infoLoaded: Bool = false, fingerprint: String = "", imported: Bool = false,
                importedSha256: String? = nil, updatedAt: Int64 = 0) {
        self.cameraKey = cameraKey
        self.storageId = storageId
        self.handle = handle
        self.filename = filename
        self.ext = ext
        self.format = format
        self.kind = kind
        self.size = size
        self.width = width
        self.height = height
        self.protection = protection
        self.captureTimeMs = captureTimeMs
        self.captureDate = captureDate
        self.thumbSize = thumbSize
        self.infoLoaded = infoLoaded
        self.fingerprint = fingerprint
        self.imported = imported
        self.importedSha256 = importedSha256
        self.updatedAt = updatedAt
    }
}

public enum ObjectKeys {
    public static let modeBrowse = "BROWSE"
    public static let modeVideo = "VIDEO"
    public static let modeLocked = "LOCKED"
    public static let modeLive = "LIVE"
}

public enum TaskStatus {
    public static let queued = "QUEUED"
    public static let partial = "PARTIAL"
    public static let waitingRetry = "WAITING_RETRY"
    public static let verifying = "VERIFYING"
    public static let failed = "FAILED"
    public static let completed = "COMPLETED"
    public static let cancelled = "CANCELLED"
    public static let runnable: Set<String> = [queued, partial, waitingRetry, verifying]
    public static let inProgress: Set<String> = runnable
}

/// SQLite database with the same 7 tables/columns as Android Room `AppDatabase` (version 2).
public final class AppDatabase {
    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()
    public let path: String

    public init(path: String) throws {
        self.path = path
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        if rc != SQLITE_OK {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite open failed (\(rc))"
            if let db = db { sqlite3_close(db) }
            throw DatabaseError("打开数据库失败：\(msg)")
        }
        self.handle = db
        do {
            try migrate()
        } catch {
            sqlite3_close(db)
            self.handle = nil
            throw error
        }
    }

    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(path: ":memory:")
    }

    deinit {
        if let h = handle { sqlite3_close(h) }
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if let h = handle {
            sqlite3_close(h)
            handle = nil
        }
    }

    // MARK: - Schema

    private static let schemaSQL = """
    CREATE TABLE IF NOT EXISTS cameras (
      cameraKey TEXT PRIMARY KEY, name TEXT NOT NULL,
      lastHost TEXT NOT NULL DEFAULT '', lastPort INTEGER NOT NULL DEFAULT 15740,
      lastTopology TEXT NOT NULL DEFAULT '', lastConnectedAt INTEGER NOT NULL DEFAULT 0);

    CREATE TABLE IF NOT EXISTS camera_objects (
      cameraKey TEXT NOT NULL, storageId INTEGER NOT NULL, handle INTEGER NOT NULL,
      filename TEXT NOT NULL DEFAULT '', ext TEXT NOT NULL DEFAULT '', format INTEGER NOT NULL DEFAULT 0,
      kind TEXT NOT NULL DEFAULT 'OTHER', size INTEGER NOT NULL DEFAULT 0,
      width INTEGER NOT NULL DEFAULT 0, height INTEGER NOT NULL DEFAULT 0,
      protection INTEGER NOT NULL DEFAULT 0, captureTimeMs INTEGER,
      captureDate TEXT NOT NULL DEFAULT '', thumbSize INTEGER NOT NULL DEFAULT 0,
      infoLoaded INTEGER NOT NULL DEFAULT 0, fingerprint TEXT NOT NULL DEFAULT '',
      imported INTEGER NOT NULL DEFAULT 0, importedSha256 TEXT, updatedAt INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (cameraKey, storageId, handle));
    CREATE INDEX IF NOT EXISTS idx_objects_camera ON camera_objects(cameraKey);
    CREATE INDEX IF NOT EXISTS idx_objects_camera_protection ON camera_objects(cameraKey, protection);
    CREATE INDEX IF NOT EXISTS idx_objects_camera_info ON camera_objects(cameraKey, infoLoaded);
    CREATE INDEX IF NOT EXISTS idx_objects_camera_fp ON camera_objects(cameraKey, fingerprint);

    CREATE TABLE IF NOT EXISTS locked_baseline (
      cameraKey TEXT NOT NULL, cardKey TEXT NOT NULL, fingerprint TEXT NOT NULL, createdAt INTEGER NOT NULL,
      PRIMARY KEY (cameraKey, cardKey, fingerprint));

    CREATE TABLE IF NOT EXISTS locked_card_state (
      cameraKey TEXT NOT NULL, cardKey TEXT NOT NULL, initialized INTEGER NOT NULL, updatedAt INTEGER NOT NULL,
      PRIMARY KEY (cameraKey, cardKey));

    CREATE TABLE IF NOT EXISTS import_ledger (
      cameraKey TEXT NOT NULL, fingerprint TEXT NOT NULL, sha256 TEXT NOT NULL, filename TEXT NOT NULL,
      size INTEGER NOT NULL, mediaUri TEXT, importedAt INTEGER NOT NULL,
      PRIMARY KEY (cameraKey, fingerprint));
    CREATE INDEX IF NOT EXISTS idx_ledger_sha ON import_ledger(cameraKey, sha256);

    CREATE TABLE IF NOT EXISTS transfer_tasks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      cameraKey TEXT NOT NULL, storageId INTEGER NOT NULL, handle INTEGER NOT NULL,
      filename TEXT NOT NULL, ext TEXT NOT NULL, kind TEXT NOT NULL, format INTEGER NOT NULL,
      totalBytes INTEGER NOT NULL, committedOffset INTEGER NOT NULL DEFAULT 0,
      chunkBytes INTEGER NOT NULL DEFAULT 1048576, status TEXT NOT NULL DEFAULT 'QUEUED',
      attempts INTEGER NOT NULL DEFAULT 0, error TEXT, remoteFingerprint TEXT NOT NULL,
      priority INTEGER NOT NULL DEFAULT 0, mode TEXT NOT NULL DEFAULT 'BROWSE', mediaUri TEXT,
      deleteAfterTransfer INTEGER NOT NULL DEFAULT 0, deleteDone INTEGER NOT NULL DEFAULT 0,
      deleteError TEXT, createdAt INTEGER NOT NULL, updatedAt INTEGER NOT NULL);
    CREATE INDEX IF NOT EXISTS idx_tasks_status ON transfer_tasks(status);
    CREATE INDEX IF NOT EXISTS idx_tasks_obj ON transfer_tasks(cameraKey, storageId, handle, totalBytes);

    CREATE TABLE IF NOT EXISTS live_seen (
      cameraKey TEXT NOT NULL, storageId INTEGER NOT NULL, handle INTEGER NOT NULL, seenAt INTEGER NOT NULL,
      PRIMARY KEY (cameraKey, storageId, handle));

    PRAGMA user_version = 2;
    """

    private func migrate() throws {
        try execScript(AppDatabase.schemaSQL)
    }

    private func execScript(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { throw DatabaseError("数据库已关闭") }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(h, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "sqlite error \(rc)"
            if let e = errMsg { sqlite3_free(e) }
            throw DatabaseError("建表失败：\(msg)")
        }
    }

    // MARK: - Low-level helpers

    private func prepare(_ sql: String, _ binds: [Any?]) throws -> OpaquePointer {
        guard let h = handle else { throw DatabaseError("数据库已关闭") }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(h, sql, -1, &stmt, nil) != SQLITE_OK || stmt == nil {
            throw DatabaseError("SQL 准备失败：\(String(cString: sqlite3_errmsg(h)))")
        }
        for (i, v) in binds.enumerated() {
            let idx = Int32(i + 1)
            let rc: Int32
            switch v {
            case nil:
                rc = sqlite3_bind_null(stmt, idx)
            case let b as Bool:
                rc = sqlite3_bind_int(stmt, idx, b ? 1 : 0)
            case let n as Int:
                rc = sqlite3_bind_int64(stmt, idx, Int64(n))
            case let n as Int64:
                rc = sqlite3_bind_int64(stmt, idx, n)
            case let n as Int32:
                rc = sqlite3_bind_int(stmt, idx, n)
            case let s as String:
                rc = sqlite3_bind_text(stmt, idx, s, -1, sqliteTransient)
            case let d as Double:
                rc = sqlite3_bind_double(stmt, idx, d)
            default:
                rc = sqlite3_bind_text(stmt, idx, "\(v!)", -1, sqliteTransient)
            }
            if rc != SQLITE_OK {
                sqlite3_finalize(stmt)
                throw DatabaseError("SQL 绑定失败：\(String(cString: sqlite3_errmsg(h)))")
            }
        }
        return stmt!
    }

    private func columnString(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: c)
    }

    private func columnOptionalString(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        if sqlite3_column_type(stmt, index) == SQLITE_NULL { return nil }
        return columnString(stmt, index)
    }

    public func execute(_ sql: String, _ binds: [Any?] = []) throws {
        lock.lock()
        defer { lock.unlock() }
        let stmt = try prepare(sql, binds)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        if rc != SQLITE_DONE && rc != SQLITE_ROW {
            throw DatabaseError("SQL 执行失败：\(String(cString: sqlite3_errmsg(handle)))")
        }
    }

    public func scalarInt(_ sql: String, _ binds: [Any?] = []) throws -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        let stmt = try prepare(sql, binds)
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW { return sqlite3_column_int64(stmt, 0) }
        return 0
    }

    public func scalarString(_ sql: String, _ binds: [Any?] = []) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        let stmt = try prepare(sql, binds)
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return columnOptionalString(stmt, 0)
        }
        return nil
    }

    // MARK: - Introspection (diagnostics & tests)

    public func tableNames() throws -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let stmt = try prepare("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name", [])
        defer { sqlite3_finalize(stmt) }
        var out: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(columnString(stmt, 0))
        }
        return out
    }

    public func columnNames(_ table: String) throws -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let stmt = try prepare("PRAGMA table_info(\(table))", [])
        defer { sqlite3_finalize(stmt) }
        var out: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(columnString(stmt, 1))
        }
        return out
    }

    public func userVersion() throws -> Int64 {
        try scalarInt("PRAGMA user_version")
    }

    // MARK: - cameras

    public func upsertCamera(_ c: CameraRecord) throws {
        try execute(
            "INSERT OR REPLACE INTO cameras (cameraKey, name, lastHost, lastPort, lastTopology, lastConnectedAt) VALUES (?, ?, ?, ?, ?, ?)",
            [c.cameraKey, c.name, c.lastHost, c.lastPort, c.lastTopology, c.lastConnectedAt]
        )
    }

    public func allCameras() throws -> [CameraRecord] {
        lock.lock()
        defer { lock.unlock() }
        let stmt = try prepare("SELECT cameraKey, name, lastHost, lastPort, lastTopology, lastConnectedAt FROM cameras ORDER BY lastConnectedAt DESC", [])
        defer { sqlite3_finalize(stmt) }
        var out: [CameraRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(CameraRecord(
                cameraKey: columnString(stmt, 0),
                name: columnString(stmt, 1),
                lastHost: columnString(stmt, 2),
                lastPort: Int(sqlite3_column_int64(stmt, 3)),
                lastTopology: columnString(stmt, 4),
                lastConnectedAt: sqlite3_column_int64(stmt, 5)
            ))
        }
        return out
    }

    public func camera(key: String) throws -> CameraRecord? {
        try allCameras().first { $0.cameraKey == key }
    }

    // MARK: - camera_objects

    public func upsertObject(_ o: CameraObjectRecord) throws {
        try execute(
            """
            INSERT OR REPLACE INTO camera_objects
            (cameraKey, storageId, handle, filename, ext, format, kind, size, width, height, protection,
             captureTimeMs, captureDate, thumbSize, infoLoaded, fingerprint, imported, importedSha256, updatedAt)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [o.cameraKey, o.storageId, o.handle, o.filename, o.ext, o.format, o.kind, o.size, o.width, o.height,
             o.protection, o.captureTimeMs, o.captureDate, o.thumbSize, o.infoLoaded, o.fingerprint, o.imported,
             o.importedSha256, o.updatedAt]
        )
    }

    public func cameraObjects(cameraKey: String) throws -> [CameraObjectRecord] {
        lock.lock()
        defer { lock.unlock() }
        let stmt = try prepare(
            """
            SELECT cameraKey, storageId, handle, filename, ext, format, kind, size, width, height, protection,
                   captureTimeMs, captureDate, thumbSize, infoLoaded, fingerprint, imported, importedSha256, updatedAt
            FROM camera_objects WHERE cameraKey = ? ORDER BY handle ASC
            """,
            [cameraKey]
        )
        defer { sqlite3_finalize(stmt) }
        var out: [CameraObjectRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let captureTime: Int64? = sqlite3_column_type(stmt, 11) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 11)
            out.append(CameraObjectRecord(
                cameraKey: columnString(stmt, 0),
                storageId: sqlite3_column_int64(stmt, 1),
                handle: Int(sqlite3_column_int64(stmt, 2)),
                filename: columnString(stmt, 3),
                ext: columnString(stmt, 4),
                format: Int(sqlite3_column_int64(stmt, 5)),
                kind: columnString(stmt, 6),
                size: sqlite3_column_int64(stmt, 7),
                width: Int(sqlite3_column_int64(stmt, 8)),
                height: Int(sqlite3_column_int64(stmt, 9)),
                protection: Int(sqlite3_column_int64(stmt, 10)),
                captureTimeMs: captureTime,
                captureDate: columnString(stmt, 12),
                thumbSize: sqlite3_column_int64(stmt, 13),
                infoLoaded: sqlite3_column_int64(stmt, 14) != 0,
                fingerprint: columnString(stmt, 15),
                imported: sqlite3_column_int64(stmt, 16) != 0,
                importedSha256: columnOptionalString(stmt, 17),
                updatedAt: sqlite3_column_int64(stmt, 18)
            ))
        }
        return out
    }

    public func objectCount(cameraKey: String) throws -> Int {
        Int(try scalarInt("SELECT COUNT(*) FROM camera_objects WHERE cameraKey = ?", [cameraKey]))
    }
}