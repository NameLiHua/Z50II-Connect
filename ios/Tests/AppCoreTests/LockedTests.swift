import XCTest
import PTPCore
@testable import AppCore

final class LockedTests: XCTestCase {
    private static let cardKey = "\(DemoPtpServer.CARD_STORAGE_ID)"
    private static let protectedHandles: Set<Int> = [17, 34, 51, 68, 85, 102, 119]

    private struct Env {
        let graph: AppGraph
        let server: DemoPtpServer
        let defaults: UserDefaults
        let suite: String
        let dir: URL
        var documents: URL { dir.appendingPathComponent("docs") }
    }

    private func makeEnv(_ name: String) throws -> Env {
        let (defaults, suite) = makeDefaults()
        let dir = makeTempDirectory(name)
        let server = try DemoPtpServer().start()
        let db = try AppDatabase.inMemory()
        let log = DiagnosticLog(fileURL: dir.appendingPathComponent("diagnostics.log"))
        let settings = SettingsStore(defaults: defaults)
        let docs = dir.appendingPathComponent("docs")
        let graph = AppGraph(
            settings: settings, db: db, log: log,
            thumbCacheDir: dir.appendingPathComponent("thumbs_v2"),
            partsDir: dir.appendingPathComponent("parts"),
            documentsBase: docs,
            mediaRoot: docs.appendingPathComponent("Z50II Connect"),
            enableDiscoveryFallback: false
        )
        return Env(graph: graph, server: server, defaults: defaults, suite: suite, dir: dir)
    }

    private func teardown(_ env: Env) {
        env.server.close()
        env.defaults.removePersistentDomain(forName: env.suite)
    }

    private func connectAndIndex(_ env: Env) throws -> String {
        env.graph.connection.connectHotspot(host: "127.0.0.1", port: env.server.port)
        XCTAssertTrue(waitUntil(description: "connected") { isConnected(env.graph.connection.currentState) })
        XCTAssertTrue(waitUntil(25, description: "index finished") {
            let st = env.graph.index.currentState
            return !st.syncing && st.lastMessage.hasPrefix("索引完成")
        })
        return try XCTUnwrap(env.graph.connection.currentCameraKey)
    }

    private func waitLockedIdle(_ env: Env, timeout: TimeInterval = 30, lastResultContains: String? = nil) -> Bool {
        waitUntil(timeout, description: "locked scan idle") {
            let st = env.graph.transfer.currentLockedState
            if st.scanning { return false }
            if let needle = lastResultContains { return st.lastResult.contains(needle) }
            return !st.lastResult.isEmpty
        }
    }

    /// Runs a full locked scan with the queue paused so enqueued tasks stay observable as QUEUED.
    private func runPausedFullScan(_ env: Env) -> Bool {
        env.graph.transfer.setQueuePaused(true)
        env.graph.transfer.startLockedScan(forceFullScan: true)
        return waitLockedIdle(env)
    }

    func testFullScanRecordsBaselineAndSkipsOldLocked() throws {
        let env = try makeEnv("locked-baseline")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        XCTAssertFalse(env.graph.settings.current.importPreviouslyLocked)

        XCTAssertTrue(runPausedFullScan(env))
        let st = env.graph.transfer.currentLockedState
        XCTAssertEqual(st.total, 120)
        XCTAssertEqual(st.scanned, 120)
        XCTAssertTrue(st.lastResult.contains("记为基线"), "unexpected lastResult: \(st.lastResult)")
        XCTAssertNil(st.error)

        // Baseline recorded for all 7 protected objects, card state initialized, nothing queued.
        XCTAssertEqual(try env.graph.db.baselineCountAll(cameraKey: key), 7)
        let cardState = try env.graph.db.lockedState(cameraKey: key, cardKey: Self.cardKey)
        XCTAssertEqual(cardState?.initialized, true)
        XCTAssertEqual(((try? env.graph.db.recentTasks(limit: 50)) ?? []).count, 0)
        XCTAssertEqual(try env.graph.db.countPendingTasks(), 0)
        XCTAssertTrue(env.graph.settings.current.lockedWatchEnabled)

        // Second tap uses the fast path (baseline + local index ready): nothing new to download.
        Thread.sleep(forTimeInterval: 0.3)
        env.graph.transfer.startLockedScan(forceFullScan: false)
        XCTAssertTrue(waitLockedIdle(env, lastResultContains: "没有新的待下载锁定内容"))
        XCTAssertEqual(((try? env.graph.db.recentTasks(limit: 50)) ?? []).count, 0)
    }

    func testImportOldLockedEnqueuesAllProtected() throws {
        let env = try makeEnv("locked-import-old")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        env.graph.settings.setImportPreviouslyLocked(true)

        XCTAssertTrue(runPausedFullScan(env))
        let st = env.graph.transfer.currentLockedState
        XCTAssertTrue(st.lastResult.contains("新入队 7 项"), "unexpected lastResult: \(st.lastResult)")

        let tasks = try env.graph.db.tasks(mode: ObjectKeys.modeLocked, limit: 50)
        XCTAssertEqual(tasks.count, 7)
        XCTAssertEqual(Set(tasks.map { $0.handle }), Self.protectedHandles)
        XCTAssertTrue(tasks.allSatisfy { $0.status == TaskStatus.queued && $0.priority == 30 && $0.mode == ObjectKeys.modeLocked })
        XCTAssertTrue(tasks.allSatisfy { $0.deleteAfterTransfer == false })
        // With "import previously locked" ON no baseline fingerprints are recorded.
        XCTAssertEqual(try env.graph.db.baselineCountAll(cameraKey: key), 0)
        // Resume the queue: all 7 tasks drain to completion (worker respects pause flag).
        env.graph.transfer.setQueuePaused(false)
        XCTAssertTrue(waitUntil(60, description: "all locked tasks completed") {
            let all = (try? env.graph.db.tasks(mode: ObjectKeys.modeLocked, limit: 50)) ?? []
            return all.count == 7 && all.allSatisfy { $0.status == TaskStatus.completed }
        })
    }

    func testLockEventAutoEnqueuesNewlyLockedPhoto() throws {
        let env = try makeEnv("locked-event")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        XCTAssertTrue(runPausedFullScan(env))

        // A newly shot photo starts unprotected and is known to the local index as unprotected.
        let handle = try env.server.addPhoto(name: "LATE.JPG", ext: "JPG", forceProtected: false)
        env.graph.index.refresh()
        XCTAssertTrue(waitUntil(25, description: "late photo indexed") {
            (try? env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: handle))?.infoLoaded == true
        })
        let before = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: handle))
        XCTAssertFalse(before.isProtected)

        // User locks it in camera playback: the camera flips the protection bit and pushes ObjectInfoChanged.
        env.server.setProtected(handle: handle, protected: true)
        env.server.queueVendorEvent(code: Ptp.EVENT_OBJECT_INFO_CHANGED, param: Int64(handle))
        env.server.pushEvent(code: Ptp.EVENT_OBJECT_INFO_CHANGED, Int64(handle))

        XCTAssertTrue(waitUntil(20, description: "lock event enqueued") {
            ((try? env.graph.db.tasks(mode: ObjectKeys.modeLocked, limit: 50)) ?? []).contains { $0.handle == handle }
        })
        let tasks = try env.graph.db.tasks(mode: ObjectKeys.modeLocked, limit: 50)
        XCTAssertEqual(tasks.count, 1)
        let t = try XCTUnwrap(tasks.first)
        XCTAssertEqual(t.handle, handle)
        XCTAssertEqual(t.priority, 30)
        XCTAssertEqual(t.status, TaskStatus.queued)
        XCTAssertEqual(t.totalBytes, 210_000) // 180_000 + (121 % 7 = 2) * 15_000
        let after = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: handle))
        XCTAssertTrue(after.isProtected)
        XCTAssertTrue(env.graph.transfer.currentLockedState.lastResult.contains("发现新锁定内容"))
    }

    func testRefreshLockedStatusUpdatesProtectionFromCamera() throws {
        let env = try makeEnv("locked-refresh")
        defer { teardown(env) }
        let key = try connectAndIndex(env)

        env.server.setProtected(handle: 51, protected: false)
        env.server.setProtected(handle: 1, protected: true)
        env.graph.transfer.refreshLockedStatus()
        XCTAssertTrue(waitLockedIdle(env, lastResultContains: "锁定状态已刷新"))
        let st = env.graph.transfer.currentLockedState
        XCTAssertEqual(st.scanned, 120)
        XCTAssertEqual(st.total, 120)
        XCTAssertTrue(st.lastResult.contains("锁定 7 项"), "unexpected lastResult: \(st.lastResult)")

        let o51 = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 51))
        let o1 = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 1))
        XCTAssertFalse(o51.isProtected)
        XCTAssertTrue(o1.isProtected)
        XCTAssertEqual(try env.graph.db.protectedObjects(cameraKey: key).count, 7)
        // Refresh only updates protection bits; it never enqueues downloads.
        XCTAssertEqual(((try? env.graph.db.recentTasks(limit: 50)) ?? []).count, 0)
    }

    func testResetLockedBaselineClearsState() throws {
        let env = try makeEnv("locked-reset")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        XCTAssertTrue(runPausedFullScan(env))
        XCTAssertEqual(try env.graph.db.baselineCountAll(cameraKey: key), 7)

        env.graph.transfer.resetLockedBaseline()
        XCTAssertTrue(waitUntil(10, description: "baseline reset") {
            env.graph.transfer.currentLockedState.lastResult.contains("已重置锁定基线")
        })
        XCTAssertEqual(try env.graph.db.baselineCountAll(cameraKey: key), 0)
        XCTAssertNil(try env.graph.db.lockedState(cameraKey: key, cardKey: Self.cardKey))
        // Nothing queued or deleted by the reset itself.
        XCTAssertEqual(((try? env.graph.db.recentTasks(limit: 50)) ?? []).count, 0)
        XCTAssertTrue(try env.server.snapshotHandles().contains(51))
    }

    func testLockedModeTransferAndDeleteArmed() throws {
        let env = try makeEnv("locked-transfer")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        env.graph.settings.setDeleteAfterLocked(true)
        let obj = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 51))
        XCTAssertTrue(obj.isProtected)

        let r = env.graph.transfer.enqueue([obj], mode: ObjectKeys.modeLocked)
        XCTAssertEqual(r.added, 1)
        XCTAssertEqual(try env.graph.db.task(id: 1)?.priority, 30)
        XCTAssertEqual(try env.graph.db.task(id: 1)?.mode, ObjectKeys.modeLocked)
        XCTAssertEqual(try env.graph.db.task(id: 1)?.deleteAfterTransfer, true)

        XCTAssertTrue(waitUntil(40, description: "locked task completed and deleted") {
            guard let t = try? env.graph.db.task(id: 1) else { return false }
            return t.status == TaskStatus.completed && t.deleteDone == true
        })
        let task = try XCTUnwrap(try env.graph.db.task(id: 1))
        XCTAssertNil(task.deleteError)
        XCTAssertEqual(task.mediaUri, "Z50II Connect/Pictures/DSC_0051.JPG")
        XCTAssertTrue(FileManager.default.fileExists(atPath: env.documents.appendingPathComponent("Z50II Connect/Pictures/DSC_0051.JPG").path))
        XCTAssertFalse(try env.server.snapshotHandles().contains(51))
        XCTAssertNotNil(try env.graph.db.findLedger(cameraKey: key, fingerprint: obj.fingerprint))
        XCTAssertTrue(env.graph.log.readTail(maxLines: 800).contains("已删除相机原片 DSC_0051.JPG"))
    }
}