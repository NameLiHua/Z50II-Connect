import Foundation
import SQLite3

// DAO layer mirroring Android `Daos.kt` (CameraObjectDao / LockedDao / LedgerDao / TransferDao / LiveSeenDao).
// All statements are synchronous; callers run them from background queues (or the serial transfer worker).

private let objectColumns = "cameraKey, storageId, handle, filename, ext, format, kind, size, width, height, protection, captureTimeMs, captureDate, thumbSize, infoLoaded, fingerprint, imported, importedSha256, updatedAt"
private let taskColumns = "id, cameraKey, storageId, handle, filename, ext, kind, format, totalBytes, committedOffset, chunkBytes, status, attempts, error, remoteFingerprint, priority, mode, mediaUri, deleteAfterTransfer, deleteDone, deleteError, createdAt, updatedAt"

extension AppDatabase {

    // MARK: - Row mappers

    func readObject(_ stmt: OpaquePointer) -> CameraObjectRecord {
        let captureTime: Int64? = sqlite3_column_type(stmt, 11) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 11)
        return CameraObjectRecord(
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
        )
    }

    func readTask(_ stmt: OpaquePointer) -> TransferTaskRecord {
        TransferTaskRecord(
            id: sqlite3_column_int64(stmt, 0),
            cameraKey: columnString(stmt, 1),
            storageId: sqlite3_column_int64(stmt, 2),
            handle: Int(sqlite3_column_int64(stmt, 3)),
            filename: columnString(stmt, 4),
            ext: columnString(stmt, 5),
            kind: columnString(stmt, 6),
            format: Int(sqlite3_column_int64(stmt, 7)),
            totalBytes: sqlite3_column_int64(stmt, 8),
            committedOffset: sqlite3_column_int64(stmt, 9),
            chunkBytes: sqlite3_column_int64(stmt, 10),
            status: columnString(stmt, 11),
            attempts: Int(sqlite3_column_int64(stmt, 12)),
            error: columnOptionalString(stmt, 13),
            remoteFingerprint: columnString(stmt, 14),
            priority: Int(sqlite3_column_int64(stmt, 15)),
            mode: columnString(stmt, 16),
            mediaUri: columnOptionalString(stmt, 17),
            deleteAfterTransfer: sqlite3_column_int64(stmt, 18) != 0,
            deleteDone: sqlite3_column_int64(stmt, 19) != 0,
            deleteError: columnOptionalString(stmt, 20),
            createdAt: sqlite3_column_int64(stmt, 21),
            updatedAt: sqlite3_column_int64(stmt, 22)
        )
    }

    func queryObjects(_ sql: String, _ binds: [Any?] = []) throws -> [CameraObjectRecord] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(sql, binds); defer { sqlite3_finalize(stmt) }
        var out: [CameraObjectRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append(readObject(stmt)) }
        return out
    }

    func queryTasks(_ sql: String, _ binds: [Any?] = []) throws -> [TransferTaskRecord] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(sql, binds); defer { sqlite3_finalize(stmt) }
        var out: [TransferTaskRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append(readTask(stmt)) }
        return out
    }

    // MARK: - camera_objects

    public func objectsDescending(cameraKey: String) throws -> [CameraObjectRecord] {
        try queryObjects("SELECT \(objectColumns) FROM camera_objects WHERE cameraKey = ? ORDER BY handle DESC", [cameraKey])
    }

    public func protectedObjects(cameraKey: String) throws -> [CameraObjectRecord] {
        try queryObjects("SELECT \(objectColumns) FROM camera_objects WHERE cameraKey = ? AND protection != 0 ORDER BY handle DESC", [cameraKey])
    }

    public func objectHandles(cameraKey: String, storageId: Int64) throws -> [Int] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare("SELECT handle FROM camera_objects WHERE cameraKey = ? AND storageId = ? ORDER BY handle ASC", [cameraKey, storageId])
        defer { sqlite3_finalize(stmt) }
        var out: [Int] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append(Int(sqlite3_column_int64(stmt, 0))) }
        return out
    }

    public func countLoaded(cameraKey: String) throws -> Int {
        Int(try scalarInt("SELECT COUNT(*) FROM camera_objects WHERE cameraKey = ? AND infoLoaded = 1", [cameraKey]))
    }

    public func unloadedRefs(cameraKey: String) throws -> [HandleRef] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare("SELECT storageId, handle FROM camera_objects WHERE cameraKey = ? AND infoLoaded = 0 ORDER BY handle DESC", [cameraKey])
        defer { sqlite3_finalize(stmt) }
        var out: [HandleRef] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(HandleRef(storageId: sqlite3_column_int64(stmt, 0), handle: Int(sqlite3_column_int64(stmt, 1))))
        }
        return out
    }

    public func insertSkeletons(cameraKey: String, storageId: Int64, handles: [Int], now: Int64) throws {
        guard !handles.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        try execute("BEGIN IMMEDIATE")
        do {
            for h in handles {
                try execute(
                    "INSERT OR IGNORE INTO camera_objects (\(objectColumns)) VALUES (?, ?, ?, '', '', 0, 'OTHER', 0, 0, 0, 0, NULL, '', 0, 0, '', 0, NULL, ?)",
                    [cameraKey, storageId, h, now]
                )
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    public func deleteHandles(cameraKey: String, storageId: Int64, handles: [Int]) throws {
        guard !handles.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        try execute("BEGIN IMMEDIATE")
        do {
            var idx = 0
            while idx < handles.count {
                let chunk = Array(handles[idx..<min(idx + 400, handles.count)])
                let marks = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                try execute(
                    "DELETE FROM camera_objects WHERE cameraKey = ? AND storageId = ? AND handle IN (\(marks))",
                    [cameraKey, storageId] + chunk.map { $0 as Any? }
                )
                idx += 400
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    public func deleteCardObjects(cameraKey: String, storageId: Int64) throws {
        try execute("DELETE FROM camera_objects WHERE cameraKey = ? AND storageId = ?", [cameraKey, storageId])
    }

    public func updateObjectInfo(_ o: CameraObjectRecord) throws {
        try execute(
            """
            UPDATE camera_objects SET filename = ?, ext = ?, format = ?, kind = ?, size = ?, width = ?, height = ?,
              protection = ?, captureTimeMs = ?, captureDate = ?, thumbSize = ?, infoLoaded = 1, fingerprint = ?, updatedAt = ?
            WHERE cameraKey = ? AND storageId = ? AND handle = ?
            """,
            [o.filename, o.ext, o.format, o.kind, o.size, o.width, o.height, o.protection, o.captureTimeMs,
             o.captureDate, o.thumbSize, o.fingerprint, o.updatedAt, o.cameraKey, o.storageId, o.handle]
        )
    }

    public func updateProtection(cameraKey: String, storageId: Int64, handle: Int, protection: Int, now: Int64) throws {
        try execute(
            "UPDATE camera_objects SET protection = ?, updatedAt = ? WHERE cameraKey = ? AND storageId = ? AND handle = ?",
            [protection, now, cameraKey, storageId, handle]
        )
    }

    public func markImported(cameraKey: String, fingerprint: String, sha256: String, now: Int64) throws {
        try execute(
            "UPDATE camera_objects SET imported = 1, importedSha256 = ?, updatedAt = ? WHERE cameraKey = ? AND fingerprint = ?",
            [sha256, now, cameraKey, fingerprint]
        )
    }

    public func findObject(cameraKey: String, storageId: Int64, handle: Int) throws -> CameraObjectRecord? {
        try queryObjects(
            "SELECT \(objectColumns) FROM camera_objects WHERE cameraKey = ? AND storageId = ? AND handle = ? LIMIT 1",
            [cameraKey, storageId, handle]
        ).first
    }

    public func findObject(cameraKey: String, handle: Int) throws -> CameraObjectRecord? {
        try queryObjects(
            "SELECT \(objectColumns) FROM camera_objects WHERE cameraKey = ? AND handle = ? LIMIT 1",
            [cameraKey, handle]
        ).first
    }

    public func findObject(cameraKey: String, fingerprint: String) throws -> CameraObjectRecord? {
        try queryObjects(
            "SELECT \(objectColumns) FROM camera_objects WHERE cameraKey = ? AND fingerprint = ? LIMIT 1",
            [cameraKey, fingerprint]
        ).first
    }

    public func counts(cameraKey: String) throws -> IndexCounts {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(
            """
            SELECT COUNT(*),
                   COALESCE(SUM(CASE WHEN infoLoaded = 1 THEN 1 ELSE 0 END), 0),
                   COALESCE(SUM(CASE WHEN protection != 0 THEN 1 ELSE 0 END), 0),
                   COALESCE(SUM(CASE WHEN imported = 1 THEN 1 ELSE 0 END), 0)
            FROM camera_objects WHERE cameraKey = ?
            """,
            [cameraKey]
        )
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return IndexCounts(
                total: Int(sqlite3_column_int64(stmt, 0)),
                loaded: Int(sqlite3_column_int64(stmt, 1)),
                protected: Int(sqlite3_column_int64(stmt, 2)),
                imported: Int(sqlite3_column_int64(stmt, 3))
            )
        }
        return IndexCounts()
    }

    // MARK: - locked

    public func insertBaseline(cameraKey: String, cardKey: String, fingerprints: [String], now: Int64) throws {
        guard !fingerprints.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        try execute("BEGIN IMMEDIATE")
        do {
            for fp in fingerprints {
                try execute(
                    "INSERT OR IGNORE INTO locked_baseline (cameraKey, cardKey, fingerprint, createdAt) VALUES (?, ?, ?, ?)",
                    [cameraKey, cardKey, fp, now]
                )
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    public func baselineFingerprints(cameraKey: String, cardKey: String) throws -> [String] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare("SELECT fingerprint FROM locked_baseline WHERE cameraKey = ? AND cardKey = ?", [cameraKey, cardKey])
        defer { sqlite3_finalize(stmt) }
        var out: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append(columnString(stmt, 0)) }
        return out
    }

    public func baselineCount(cameraKey: String, cardKey: String) throws -> Int {
        Int(try scalarInt("SELECT COUNT(*) FROM locked_baseline WHERE cameraKey = ? AND cardKey = ?", [cameraKey, cardKey]))
    }

    public func baselineCountAll(cameraKey: String) throws -> Int {
        Int(try scalarInt("SELECT COUNT(*) FROM locked_baseline WHERE cameraKey = ?", [cameraKey]))
    }

    public func clearBaseline(cameraKey: String) throws {
        try execute("DELETE FROM locked_baseline WHERE cameraKey = ?", [cameraKey])
    }

    public func clearBaselineForCard(cameraKey: String, cardKey: String) throws {
        try execute("DELETE FROM locked_baseline WHERE cameraKey = ? AND cardKey = ?", [cameraKey, cardKey])
    }

    public func lockedState(cameraKey: String, cardKey: String) throws -> LockedCardStateRecord? {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(
            "SELECT cameraKey, cardKey, initialized, updatedAt FROM locked_card_state WHERE cameraKey = ? AND cardKey = ? LIMIT 1",
            [cameraKey, cardKey]
        )
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return LockedCardStateRecord(
                cameraKey: columnString(stmt, 0), cardKey: columnString(stmt, 1),
                initialized: sqlite3_column_int64(stmt, 2) != 0, updatedAt: sqlite3_column_int64(stmt, 3)
            )
        }
        return nil
    }

    public func putLockedState(_ s: LockedCardStateRecord) throws {
        try execute(
            "INSERT OR REPLACE INTO locked_card_state (cameraKey, cardKey, initialized, updatedAt) VALUES (?, ?, ?, ?)",
            [s.cameraKey, s.cardKey, s.initialized, s.updatedAt]
        )
    }

    public func lockedStates(cameraKey: String) throws -> [LockedCardStateRecord] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(
            "SELECT cameraKey, cardKey, initialized, updatedAt FROM locked_card_state WHERE cameraKey = ?",
            [cameraKey]
        )
        defer { sqlite3_finalize(stmt) }
        var out: [LockedCardStateRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(LockedCardStateRecord(
                cameraKey: columnString(stmt, 0), cardKey: columnString(stmt, 1),
                initialized: sqlite3_column_int64(stmt, 2) != 0, updatedAt: sqlite3_column_int64(stmt, 3)
            ))
        }
        return out
    }

    public func clearLockedStates(cameraKey: String) throws {
        try execute("DELETE FROM locked_card_state WHERE cameraKey = ?", [cameraKey])
    }

    // MARK: - import_ledger

    public func upsertLedger(_ r: ImportLedgerRecord) throws {
        try execute(
            "INSERT OR REPLACE INTO import_ledger (cameraKey, fingerprint, sha256, filename, size, mediaUri, importedAt) VALUES (?, ?, ?, ?, ?, ?, ?)",
            [r.cameraKey, r.fingerprint, r.sha256, r.filename, r.size, r.mediaUri, r.importedAt]
        )
    }

    public func ledgerFingerprints(cameraKey: String) throws -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare("SELECT fingerprint FROM import_ledger WHERE cameraKey = ?", [cameraKey])
        defer { sqlite3_finalize(stmt) }
        var out = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW { out.insert(columnString(stmt, 0)) }
        return out
    }

    public func findLedger(cameraKey: String, fingerprint: String) throws -> ImportLedgerRecord? {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(
            "SELECT cameraKey, fingerprint, sha256, filename, size, mediaUri, importedAt FROM import_ledger WHERE cameraKey = ? AND fingerprint = ? LIMIT 1",
            [cameraKey, fingerprint]
        )
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return ImportLedgerRecord(
                cameraKey: columnString(stmt, 0), fingerprint: columnString(stmt, 1),
                sha256: columnString(stmt, 2), filename: columnString(stmt, 3),
                size: sqlite3_column_int64(stmt, 4), mediaUri: columnOptionalString(stmt, 5),
                importedAt: sqlite3_column_int64(stmt, 6)
            )
        }
        return nil
    }

    public func ledgerCount(cameraKey: String) throws -> Int {
        Int(try scalarInt("SELECT COUNT(*) FROM import_ledger WHERE cameraKey = ?", [cameraKey]))
    }

    // MARK: - transfer_tasks

    /// Returns the new row id, or -1 when the unique (cameraKey, storageId, handle, totalBytes, active-status) index ignored it.
    public func insertTask(_ t: TransferTaskRecord) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        let before = sqlite3_total_changes(handle)
        try execute(
            """
            INSERT OR IGNORE INTO transfer_tasks
            (cameraKey, storageId, handle, filename, ext, kind, format, totalBytes, committedOffset, chunkBytes,
             status, attempts, error, remoteFingerprint, priority, mode, mediaUri, deleteAfterTransfer,
             deleteDone, deleteError, createdAt, updatedAt)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [t.cameraKey, t.storageId, t.handle, t.filename, t.ext, t.kind, t.format, t.totalBytes,
             t.committedOffset, t.chunkBytes, t.status, t.attempts, t.error, t.remoteFingerprint, t.priority,
             t.mode, t.mediaUri, t.deleteAfterTransfer, t.deleteDone, t.deleteError, t.createdAt, t.updatedAt]
        )
        let after = sqlite3_total_changes(handle)
        if after == before { return -1 }
        return sqlite3_last_insert_rowid(handle)
    }

    public func task(id: Int64) throws -> TransferTaskRecord? {
        try queryTasks("SELECT \(taskColumns) FROM transfer_tasks WHERE id = ? LIMIT 1", [id]).first
    }

    public func runnableTasks() throws -> [TransferTaskRecord] {
        try queryTasks(
            "SELECT \(taskColumns) FROM transfer_tasks WHERE status IN ('QUEUED','PARTIAL','WAITING_RETRY','VERIFYING') ORDER BY priority DESC, id ASC"
        )
    }

    public func recentTasks(limit: Int = 120) throws -> [TransferTaskRecord] {
        try queryTasks("SELECT \(taskColumns) FROM transfer_tasks ORDER BY updatedAt DESC, id DESC LIMIT ?", [limit])
    }

    public func tasks(mode: String, limit: Int = 60) throws -> [TransferTaskRecord] {
        try queryTasks("SELECT \(taskColumns) FROM transfer_tasks WHERE mode = ? ORDER BY id DESC LIMIT ?", [mode, limit])
    }

    public func findActiveOrCompleted(cameraKey: String, storageId: Int64, handle: Int, totalBytes: Int64) throws -> TransferTaskRecord? {
        try queryTasks(
            """
            SELECT \(taskColumns) FROM transfer_tasks
            WHERE cameraKey = ? AND storageId = ? AND handle = ? AND totalBytes = ?
              AND status IN ('QUEUED','PARTIAL','WAITING_RETRY','VERIFYING','COMPLETED')
            ORDER BY id DESC LIMIT 1
            """,
            [cameraKey, storageId, handle, totalBytes]
        ).first
    }

    public func updateTaskProgress(id: Int64, status: String, offset: Int64, chunkBytes: Int64, attempts: Int, error: String?, now: Int64) throws {
        try execute(
            "UPDATE transfer_tasks SET status = ?, committedOffset = ?, chunkBytes = ?, attempts = ?, error = ?, updatedAt = ? WHERE id = ?",
            [status, offset, chunkBytes, attempts, error, now, id]
        )
    }

    public func updateTaskStatus(id: Int64, status: String, error: String?, now: Int64) throws {
        try execute(
            "UPDATE transfer_tasks SET status = ?, error = ?, updatedAt = ? WHERE id = ?",
            [status, error, now, id]
        )
    }

    public func updateTaskStatusWithOffset(id: Int64, status: String, offset: Int64, error: String?, now: Int64) throws {
        try execute(
            "UPDATE transfer_tasks SET status = ?, committedOffset = ?, error = ?, updatedAt = ? WHERE id = ?",
            [status, offset, error, now, id]
        )
    }

    public func requeueTask(id: Int64, now: Int64) throws {
        try execute("UPDATE transfer_tasks SET status = 'QUEUED', attempts = 0, error = NULL, updatedAt = ? WHERE id = ?", [now, id])
    }

    public func markTaskCompleted(id: Int64, mediaUri: String?, now: Int64) throws {
        try execute(
            "UPDATE transfer_tasks SET status = 'COMPLETED', committedOffset = totalBytes, error = NULL, mediaUri = ?, updatedAt = ? WHERE id = ?",
            [mediaUri, now, id]
        )
    }

    public func updateDeleteResult(id: Int64, done: Bool, error: String?, now: Int64) throws {
        try execute(
            "UPDATE transfer_tasks SET deleteDone = ?, deleteError = ?, updatedAt = ? WHERE id = ?",
            [done, error, now, id]
        )
    }

    public func pendingCameraDeletes() throws -> [TransferTaskRecord] {
        try queryTasks(
            "SELECT \(taskColumns) FROM transfer_tasks WHERE status = 'COMPLETED' AND deleteAfterTransfer = 1 AND deleteDone = 0 AND deleteError IS NULL ORDER BY id ASC"
        )
    }

    public func cancelTask(id: Int64, now: Int64) throws {
        try execute("UPDATE transfer_tasks SET status = 'CANCELLED', updatedAt = ? WHERE id = ?", [now, id])
    }

    public func deleteCancelledTasks() throws {
        try execute("DELETE FROM transfer_tasks WHERE status = 'CANCELLED'")
    }

    public func countPendingTasks() throws -> Int {
        Int(try scalarInt("SELECT COUNT(*) FROM transfer_tasks WHERE status IN ('QUEUED','PARTIAL','WAITING_RETRY','VERIFYING')"))
    }

    public func activeOrDoneFingerprints(cameraKey: String) throws -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(
            "SELECT remoteFingerprint FROM transfer_tasks WHERE cameraKey = ? AND status IN ('QUEUED','PARTIAL','WAITING_RETRY','VERIFYING','COMPLETED')",
            [cameraKey]
        )
        defer { sqlite3_finalize(stmt) }
        var out = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW { out.insert(columnString(stmt, 0)) }
        return out
    }

    public func countFailedTasks() throws -> Int {
        Int(try scalarInt("SELECT COUNT(*) FROM transfer_tasks WHERE status = 'FAILED'"))
    }

    public func resetInterruptedToQueued(now: Int64) throws {
        try execute(
            "UPDATE transfer_tasks SET status = 'QUEUED', error = NULL, updatedAt = ? WHERE status IN ('WAITING_RETRY','VERIFYING')",
            [now]
        )
    }

    public func failedTasks(limit: Int = 30) throws -> [TransferTaskRecord] {
        try queryTasks("SELECT \(taskColumns) FROM transfer_tasks WHERE status = 'FAILED' ORDER BY updatedAt DESC LIMIT ?", [limit])
    }

    // MARK: - live_seen

    public func insertLiveSeen(cameraKey: String, storageId: Int64, handles: [Int], now: Int64) throws {
        guard !handles.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        try execute("BEGIN IMMEDIATE")
        do {
            for h in handles {
                try execute(
                    "INSERT OR IGNORE INTO live_seen (cameraKey, storageId, handle, seenAt) VALUES (?, ?, ?, ?)",
                    [cameraKey, storageId, h, now]
                )
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    public func liveSeenHandles(cameraKey: String, storageId: Int64) throws -> [Int] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare("SELECT handle FROM live_seen WHERE cameraKey = ? AND storageId = ? ORDER BY handle ASC", [cameraKey, storageId])
        defer { sqlite3_finalize(stmt) }
        var out: [Int] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append(Int(sqlite3_column_int64(stmt, 0))) }
        return out
    }

    public func clearLiveSeen(cameraKey: String) throws {
        try execute("DELETE FROM live_seen WHERE cameraKey = ?", [cameraKey])
    }
}