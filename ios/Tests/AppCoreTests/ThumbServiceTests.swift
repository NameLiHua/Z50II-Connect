import XCTest
import PTPCore
@testable import AppCore

final class ThumbServiceTests: XCTestCase {
    func testSmallAndLargeThumbnailsLoadAndCache() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = makeTempDirectory("thumbs-service")
        let server = try DemoPtpServer().start()
        defer { server.close() }
        let db = try AppDatabase.inMemory()
        let log = DiagnosticLog(fileURL: dir.appendingPathComponent("diagnostics.log"))
        let settings = SettingsStore(defaults: defaults)
        let graph = AppGraph(settings: settings, db: db, log: log,
                             thumbCacheDir: dir.appendingPathComponent("thumbs_v2"),
                             partsDir: dir.appendingPathComponent("parts"),
                             documentsBase: dir.appendingPathComponent("docs"),
                             mediaRoot: dir.appendingPathComponent("docs").appendingPathComponent("Z50II Connect"),
                             enableDiscoveryFallback: false)
        graph.connection.connectHotspot(host: "127.0.0.1", port: server.port)
        XCTAssertTrue(waitUntil(description: "connected") { isConnected(graph.connection.currentState) })
        XCTAssertTrue(waitUntil(25, description: "index finished") {
            let st = graph.index.currentState
            return !st.syncing && st.lastMessage.hasPrefix("索引完成")
        })
        let key = try XCTUnwrap(graph.connection.currentCameraKey)
        let obj = try XCTUnwrap(try db.findObject(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 51))

        XCTAssertNotNil(graph.thumbs.keyOf(obj))
        XCTAssertNil(graph.thumbs.cachedSmall(obj))
        XCTAssertNil(graph.thumbs.cachedLarge(obj))

        let small = try XCTUnwrap(graph.thumbs.smallFile(obj))
        XCTAssertTrue(FileManager.default.fileExists(atPath: small.path))
        XCTAssertGreaterThan(try Data(contentsOf: small).count, 0)
        XCTAssertEqual(graph.thumbs.cachedSmall(obj)?.path, small.path)
        XCTAssertNil(graph.thumbs.cachedLarge(obj))

        let large = try XCTUnwrap(graph.thumbs.largeFile(obj))
        XCTAssertNotEqual(large.path, small.path)
        let data = try Data(contentsOf: large)
        XCTAssertGreaterThan(data.count, 1000)
        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8])
        XCTAssertEqual(graph.thumbs.cachedLarge(obj)?.path, large.path)

        // Skeleton rows (info not loaded yet) never hit the camera.
        let skeleton = CameraObjectRecord.skeleton(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID, handle: 999, now: 0)
        XCTAssertNil(graph.thumbs.keyOf(skeleton))
        XCTAssertNil(graph.thumbs.smallFile(skeleton))

        XCTAssertGreaterThan(graph.thumbCache.totalBytes(), 0)
        graph.thumbCache.clear()
        XCTAssertNil(graph.thumbs.cachedSmall(obj))
        XCTAssertEqual(graph.thumbCache.totalBytes(), 0)
    }
}