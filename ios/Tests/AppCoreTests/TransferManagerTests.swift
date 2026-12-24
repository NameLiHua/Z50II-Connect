import XCTest
import PTPCore
@testable import AppCore

final class TransferManagerTests: XCTestCase {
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

    private func waitTaskStatus(_ env: Env, id: Int64, timeout: TimeInterval = 30, _ predicate: (TransferTaskRecord?) -> Bool) -> Bool {
        waitUntil(timeout, description: "task #\(id) status") {
            predicate(try? env.graph.db.task(id: id))
        }
    }

    func testJpegEnqueueTransferVerifyPublishAndLedger() throws {
        let env = try makeEnv("transfer-jpeg")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        let jpg = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 51))

        let r = env.graph.transfer.enqueue([jpg], mode: ObjectKeys.modeBrowse)
        XCTAssertEqual(r.added, 1)
        XCTAssertEqual(r.skipped, 0)
        let task0 = try XCTUnwrap(try env.graph.db.task(id: 1))
        XCTAssertEqual(task0.totalBytes, 210000)
        XCTAssertEqual(task0.chunkBytes, 1 << 20)
        XCTAssertEqual(task0.priority, 20)

        XCTAssertTrue(waitTaskStatus(env, id: 1) { $0?.status == TaskStatus.completed })
        let task = try XCTUnwrap(try env.graph.db.task(id: 1))
        XCTAssertEqual(task.committedOffset, 210000)
        XCTAssertEqual(task.error, nil)
        let uri = try XCTUnwrap(task.mediaUri)
        XCTAssertEqual(uri, "Z50II Connect/Pictures/DSC_0051.JPG")

        let published = env.documents.appendingPathComponent(uri)
        XCTAssertTrue(FileManager.default.fileExists(atPath: published.path))
        let data = try Data(contentsOf: published)
        XCTAssertEqual(data.count, 210000)
        XCTAssertEqual(Array(data.prefix(3)), [0xFF, 0xD8, 0xFF])

        // Ledger + object imported flag + sha match the published file.
        let sha = try Sha256.ofFile(published)
        let ledger = try XCTUnwrap(try env.graph.db.findLedger(cameraKey: key, fingerprint: jpg.fingerprint))
        XCTAssertEqual(ledger.sha256, sha)
        XCTAssertEqual(ledger.size, 210000)
        XCTAssertEqual(ledger.mediaUri, uri)
        XCTAssertEqual(ledger.filename, "DSC_0051.JPG")
        let updated = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 51))
        XCTAssertTrue(updated.imported)
        XCTAssertEqual(updated.importedSha256, sha)

        // .part file cleaned up.
        let parts = (try? FileManager.default.contentsOfDirectory(atPath: env.dir.appendingPathComponent("parts").path)) ?? []
        XCTAssertTrue(parts.filter { $0.hasSuffix(".part") }.isEmpty)

        // Re-enqueue is skipped (already imported / in ledger).
        let again = env.graph.transfer.enqueue([updated], mode: ObjectKeys.modeBrowse)
        XCTAssertEqual(again.added, 0)
        XCTAssertEqual(again.skipped, 1)

        // Credentials/log trace.
        let logText = env.graph.log.readTail(maxLines: 400)
        XCTAssertTrue(logText.contains("传输完成 DSC_0051.JPG"))
    }

    func testVideoTransferUsesMoviesDirectoryAndMultiChunk() throws {
        let env = try makeEnv("transfer-video")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        let handle = try env.server.addPhoto(name: "CLIP.MOV", ext: "MOV")
        XCTAssertEqual(handle, 121)
        env.graph.index.refresh()
        XCTAssertTrue(waitUntil(25, description: "video indexed") {
            (try? env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: handle))?.infoLoaded == true
        })
        let video = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: handle))
        XCTAssertEqual(video.kind, "VIDEO")
        XCTAssertEqual(video.size, 2_600_000)

        let r = env.graph.transfer.enqueue([video], mode: ObjectKeys.modeBrowse)
        XCTAssertEqual(r.added, 1)
        XCTAssertTrue(waitTaskStatus(env, id: 1, timeout: 40) { $0?.status == TaskStatus.completed })
        let task = try XCTUnwrap(try env.graph.db.task(id: 1))
        XCTAssertEqual(task.chunkBytes, 2 << 20)
        XCTAssertEqual(task.committedOffset, 2_600_000)
        let uri = try XCTUnwrap(task.mediaUri)
        XCTAssertEqual(uri, "Z50II Connect/Movies/CLIP.MOV")
        let published = env.documents.appendingPathComponent(uri)
        let data = try Data(contentsOf: published)
        XCTAssertEqual(data.count, 2_600_000)
        XCTAssertEqual(Array(data.prefix(4)), [0x00, 0x00, 0x00, 0x14])
    }

    func testDropMidChunkResumesFromDurableOffset() throws {
        let env = try makeEnv("transfer-resume")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        let handle = try env.server.addPhoto(name: "DROP.MOV", ext: "MOV")
        env.graph.index.refresh()
        XCTAssertTrue(waitUntil(25, description: "video indexed") {
            (try? env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: handle))?.infoLoaded == true
        })
        let video = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: handle))

        // First partial response delivers 800 KB then drops the TCP connection without a response.
        env.server.dropNextPartialAfterBytes = 800_000
        let r = env.graph.transfer.enqueue([video], mode: ObjectKeys.modeBrowse)
        XCTAssertEqual(r.added, 1)
        XCTAssertTrue(waitTaskStatus(env, id: 1, timeout: 60) { $0?.status == TaskStatus.completed })
        let task = try XCTUnwrap(try env.graph.db.task(id: 1))
        XCTAssertGreaterThanOrEqual(task.attempts, 1)
        XCTAssertEqual(task.committedOffset, 2_600_000)
        let uri = try XCTUnwrap(task.mediaUri)
        let data = try Data(contentsOf: env.documents.appendingPathComponent(uri))
        XCTAssertEqual(data.count, 2_600_000)
        let fileSha = try Sha256.ofFile(env.documents.appendingPathComponent(uri))
        let ledgerSha = try XCTUnwrap(try env.graph.db.findLedger(cameraKey: key, fingerprint: video.fingerprint)).sha256
        XCTAssertEqual(fileSha, ledgerSha)
        let logText = env.graph.log.readTail(maxLines: 800)
        XCTAssertTrue(logText.contains("传输中断") || logText.contains("对齐落盘偏移") || logText.contains("继续"))
    }

    func testPauseBlocksEnqueueUntilResumed() throws {
        let env = try makeEnv("transfer-pause")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        let jpg = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 51))

        env.graph.transfer.setQueuePaused(true)
        XCTAssertTrue(env.graph.settings.current.queuePaused)
        let r = env.graph.transfer.enqueue([jpg], mode: ObjectKeys.modeBrowse)
        XCTAssertEqual(r.added, 1)
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertEqual(try env.graph.db.task(id: 1)?.status, TaskStatus.queued)
        XCTAssertEqual(env.graph.transfer.currentRuntime.message, "队列已暂停（已落盘进度保留）")

        env.graph.transfer.setQueuePaused(false)
        XCTAssertFalse(env.graph.settings.current.queuePaused)
        XCTAssertTrue(waitTaskStatus(env, id: 1) { $0?.status == TaskStatus.completed })
    }

    func testDeleteAfterTransferRemovesCameraOriginal() throws {
        let env = try makeEnv("transfer-delete")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        env.graph.settings.setDeleteAfterBrowse(true)
        let jpg = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 51))

        let r = env.graph.transfer.enqueue([jpg], mode: ObjectKeys.modeBrowse)
        XCTAssertEqual(r.added, 1)
        XCTAssertEqual(try env.graph.db.task(id: 1)?.deleteAfterTransfer, true)
        XCTAssertTrue(waitTaskStatus(env, id: 1, timeout: 40) { $0?.status == TaskStatus.completed && $0?.deleteDone == true })
        let task = try XCTUnwrap(try env.graph.db.task(id: 1))
        XCTAssertNil(task.deleteError)
        XCTAssertNotNil(task.mediaUri)

        // Object removed from the camera (demo server) and from the local index; ledger + file remain.
        XCTAssertFalse(try env.server.snapshotHandles().contains(51))
        XCTAssertNil(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 51))
        XCTAssertNotNil(try env.graph.db.findLedger(cameraKey: key, fingerprint: jpg.fingerprint))
        let uri = try XCTUnwrap(task.mediaUri)
        XCTAssertTrue(FileManager.default.fileExists(atPath: env.documents.appendingPathComponent(uri).path))
        XCTAssertTrue(env.graph.log.readTail(maxLines: 800).contains("已删除相机原片 DSC_0051.JPG"))
    }

    func testCancelAllPendingClearsQueue() throws {
        let env = try makeEnv("transfer-cancel")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        let jpg = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 51))
        let nef = try XCTUnwrap(try env.graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 12))
        env.graph.transfer.setQueuePaused(true)
        XCTAssertEqual(env.graph.transfer.enqueue([jpg, nef], mode: ObjectKeys.modeBrowse).added, 2)
        XCTAssertEqual(try env.graph.db.countPendingTasks(), 2)
        XCTAssertEqual(env.graph.transfer.cancelAllPending(), 2)
        XCTAssertEqual(try env.graph.db.countPendingTasks(), 0)
        XCTAssertEqual(try env.graph.db.task(id: 1)?.status, TaskStatus.cancelled)
        XCTAssertEqual(try env.graph.db.task(id: 2)?.status, TaskStatus.cancelled)
        // After cancelling, the same objects can be enqueued again (cancelled tasks don't block).
        env.graph.transfer.setQueuePaused(false)
        XCTAssertEqual(env.graph.transfer.enqueue([jpg], mode: ObjectKeys.modeBrowse).added, 1)
        XCTAssertTrue(waitTaskStatus(env, id: 3) { $0?.status == TaskStatus.completed })
    }
}
