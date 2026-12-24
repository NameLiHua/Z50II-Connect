import XCTest
import PTPCore
@testable import AppCore

final class IndexServiceTests: XCTestCase {
    private func makeGraph(_ name: String) throws -> (AppGraph, DemoPtpServer, UserDefaults, String, URL) {
        let (defaults, suite) = makeDefaults()
        let dir = makeTempDirectory(name)
        let server = try DemoPtpServer().start()
        let db = try AppDatabase.inMemory()
        let log = DiagnosticLog(fileURL: dir.appendingPathComponent("diagnostics.log"))
        let settings = SettingsStore(defaults: defaults)
        let graph = AppGraph(settings: settings, db: db, log: log,
                             thumbCacheDir: dir.appendingPathComponent("thumbs_v2"),
                             partsDir: dir.appendingPathComponent("parts"),
                             documentsBase: dir.appendingPathComponent("docs"),
                             mediaRoot: dir.appendingPathComponent("docs").appendingPathComponent("Z50II Connect"),
                             enableDiscoveryFallback: false)
        return (graph, server, defaults, suite, dir)
    }

    func testSyncIndexesAllDemoObjectsAndRefreshPicksUpNewHandle() throws {
        let (graph, server, defaults, suite, _) = try makeGraph("index")
        defer {
            server.close()
            defaults.removePersistentDomain(forName: suite)
        }
        graph.connection.connectHotspot(host: "127.0.0.1", port: server.port)
        XCTAssertTrue(waitUntil(description: "connected") { isConnected(graph.connection.currentState) })
        XCTAssertTrue(waitUntil(25, description: "index finished") {
            let st = graph.index.currentState
            return !st.syncing && st.lastMessage.hasPrefix("索引完成")
        })
        let key = try XCTUnwrap(graph.connection.currentCameraKey)
        XCTAssertEqual(key, "z50ii-DEMO00000001")
        XCTAssertEqual(try graph.db.objectCount(cameraKey: key), 120)
        XCTAssertEqual(try graph.db.countLoaded(cameraKey: key), 120)
        let counts = try graph.db.counts(cameraKey: key)
        XCTAssertEqual(counts.total, 120)
        XCTAssertEqual(counts.loaded, 120)
        XCTAssertEqual(counts.protected, 7)
        XCTAssertEqual(counts.imported, 0)

        let jpg = try XCTUnwrap(try graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 51))
        XCTAssertEqual(jpg.filename, "DSC_0051.JPG")
        XCTAssertEqual(jpg.ext, "JPG")
        XCTAssertEqual(jpg.kind, "IMAGE")
        XCTAssertEqual(jpg.size, 210000)
        XCTAssertTrue(jpg.infoLoaded)
        XCTAssertTrue(jpg.isProtected)
        XCTAssertEqual(jpg.fingerprint, LogicalFingerprint.of(filename: "DSC_0051.JPG", size: 210000))

        let nef = try XCTUnwrap(try graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 12))
        XCTAssertEqual(nef.ext, "NEF")
        XCTAssertEqual(nef.kind, "IMAGE")
        XCTAssertEqual(nef.size, 680000)

        let heif = try XCTUnwrap(try graph.db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 17))
        XCTAssertEqual(heif.ext, "HEIF")

        // Descending handle order (newest first) as the Browse grid expects.
        let all = try graph.db.objectsDescending(cameraKey: key)
        XCTAssertEqual(all.first?.handle, 120)
        XCTAssertEqual(all.last?.handle, 1)
        XCTAssertEqual(try graph.db.protectedObjects(cameraKey: key).count, 7)

        // Incremental: a photo added on the camera is reported via onNewHandle after refresh.
        let newHandle = try server.addPhoto(ext: "JPG")
        XCTAssertEqual(newHandle, 121)
        let seen = NSMutableArray()
        let lock = NSLock()
        graph.index.onNewHandle = { cameraKey, storageId, handle in
            lock.lock(); seen.add("\(cameraKey)|\(storageId)|\(handle)"); lock.unlock()
        }
        graph.index.refresh()
        XCTAssertTrue(waitUntil(25, description: "incremental handle") {
            (try? graph.db.objectCount(cameraKey: key)) == 121 && seen.count == 1
        })
        XCTAssertEqual(seen.firstObject as? String, "z50ii-DEMO00000001|65537|121")
        XCTAssertEqual(try graph.db.countLoaded(cameraKey: key), 121)
    }

    func testDisconnectStopsSyncAndReportsWaiting() throws {
        let (graph, server, defaults, suite, _) = try makeGraph("index-disconnect")
        defer {
            server.close()
            defaults.removePersistentDomain(forName: suite)
        }
        graph.connection.connectHotspot(host: "127.0.0.1", port: server.port)
        XCTAssertTrue(waitUntil(description: "connected") { isConnected(graph.connection.currentState) })
        XCTAssertTrue(waitUntil(25, description: "index finished") {
            let st = graph.index.currentState
            return !st.syncing && st.lastMessage.hasPrefix("索引完成")
        })
        graph.connection.disconnect()
        XCTAssertTrue(waitUntil(description: "waiting") { graph.index.currentState.lastMessage == "等待连接相机" })
        XCTAssertFalse(graph.index.currentState.syncing)

        // Refresh while disconnected is a no-op.
        graph.index.refresh()
        XCTAssertEqual(graph.index.currentState.lastMessage, "等待连接相机")
    }
}