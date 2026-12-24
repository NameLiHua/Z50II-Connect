import XCTest
import PTPCore
@testable import AppCore

final class LiveTests: XCTestCase {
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
        env.graph.live.disable()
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

    private func waitBaseline(_ env: Env, count: Int = 120, timeout: TimeInterval = 20) -> Bool {
        waitUntil(timeout, description: "live baseline \(count)") {
            let s = env.graph.live.currentState
            return s.active && !s.paused && s.baselineCount == count && s.lastMessage.contains("监听中")
        }
    }

    func testEnableBuildsBaselineThenDisableStopsEngine() throws {
        let env = try makeEnv("live-baseline")
        defer { teardown(env) }
        let key = try connectAndIndex(env)

        env.graph.live.enable()
        XCTAssertTrue(env.graph.settings.current.liveModeEnabled)
        XCTAssertTrue(waitBaseline(env))
        let st = env.graph.live.currentState
        XCTAssertEqual(st.lastMessage, "监听中：现有 120 个对象已设为基线，新拍的照片会自动传入")
        XCTAssertEqual(st.detected, 0)
        XCTAssertEqual(try env.graph.db.liveSeenHandles(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID).count, 120)
        XCTAssertTrue(env.graph.log.readTail(maxLines: 800).contains("即拍即传基线完成：120 个对象（fresh=true）"))

        env.graph.live.disable()
        let stopped = env.graph.live.currentState
        XCTAssertFalse(stopped.active)
        XCTAssertEqual(stopped.lastMessage, "即拍即传已关闭")
        XCTAssertFalse(env.graph.settings.current.liveModeEnabled)
        XCTAssertTrue(env.graph.log.readTail(maxLines: 800).contains("即拍即传已关闭（累计发现 0 张新照片）"))

        // Disabled engine must ignore new photos pushed via the event socket and handles diff.
        _ = try env.server.simulateCapture(ext: "JPG")
        Thread.sleep(forTimeInterval: 2.8)
        XCTAssertEqual(try env.graph.db.liveSeenHandles(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID).count, 120)
        XCTAssertEqual(((try? env.graph.db.tasks(mode: ObjectKeys.modeLive, limit: 50)) ?? []).count, 0)
        XCTAssertEqual(env.graph.live.currentState.detected, 0)
    }

    func testEventSocketCaptureEnqueuedLiveAndTransferred() throws {
        let env = try makeEnv("live-event")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        env.graph.live.enable()
        XCTAssertTrue(waitBaseline(env))

        let h = try env.server.simulateCapture(ext: "JPG")
        XCTAssertEqual(h, 121)
        XCTAssertTrue(waitUntil(20, description: "live detected + enqueued") {
            let s = env.graph.live.currentState
            return s.detected == 1 && s.lastMessage.contains("已自动入队")
        })
        let st = env.graph.live.currentState
        XCTAssertEqual(st.lastDetectedName, "DSC_0121.JPG")
        XCTAssertEqual(st.baselineCount, 120)

        XCTAssertTrue(waitUntil(30, description: "live task completed") {
            guard let t = try? env.graph.db.task(id: 1) else { return false }
            return t.status == TaskStatus.completed
        })
        let task = try XCTUnwrap(try env.graph.db.task(id: 1))
        XCTAssertEqual(task.mode, ObjectKeys.modeLive)
        XCTAssertEqual(task.priority, 100)
        XCTAssertEqual(task.handle, h)
        XCTAssertEqual(task.totalBytes, 210_000)
        XCTAssertEqual(task.mediaUri, "Z50II Connect/Pictures/DSC_0121.JPG")
        XCTAssertTrue(FileManager.default.fileExists(atPath: env.documents.appendingPathComponent("Z50II Connect/Pictures/DSC_0121.JPG").path))

        let seen = try env.graph.db.liveSeenHandles(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID)
        XCTAssertEqual(seen.count, 121)
        XCTAssertTrue(seen.contains(h))
        XCTAssertEqual(env.graph.live.currentState.detected, 1)
        let logText = env.graph.log.readTail(maxLines: 1000)
        XCTAssertTrue(logText.contains("即拍即传发现新对象 handle=121 DSC_0121.JPG"))
        XCTAssertTrue(logText.contains("传输完成 DSC_0121.JPG"))
    }

    func testFormatFilterAppliesToLivePhotos() throws {
        let env = try makeEnv("live-format")
        defer { teardown(env) }
        _ = try connectAndIndex(env)
        env.graph.settings.setTransferFormat(.raw)
        env.graph.live.enable()
        XCTAssertTrue(waitBaseline(env))

        // JPG captured while format=RAW: detected + marked seen, but not auto-queued.
        let jpg = try env.server.simulateCapture(ext: "JPG")
        XCTAssertEqual(jpg, 121)
        XCTAssertTrue(waitUntil(20, description: "jpg detected but filtered") {
            let s = env.graph.live.currentState
            return s.detected == 1 && s.lastMessage.contains("不符合当前照片格式，未自动传输")
        })
        XCTAssertEqual(env.graph.live.currentState.lastMessage, "新照片 DSC_0121.JPG 不符合当前照片格式，未自动传输")
        XCTAssertEqual(((try? env.graph.db.tasks(mode: ObjectKeys.modeLive, limit: 50)) ?? []).count, 0)

        // NEF captured: accepted by RAW filter and transferred with live priority.
        let nef = try env.server.simulateCapture(ext: "NEF")
        XCTAssertEqual(nef, 122)
        XCTAssertTrue(waitUntil(20, description: "nef detected + enqueued") {
            let s = env.graph.live.currentState
            return s.detected == 2 && s.lastMessage.contains("已自动入队")
        })
        XCTAssertEqual(env.graph.live.currentState.lastDetectedName, "DSC_0122.NEF")
        XCTAssertTrue(waitUntil(40, description: "nef live task completed") {
            guard let t = try? env.graph.db.task(id: 1) else { return false }
            return t.status == TaskStatus.completed
        })
        let task = try XCTUnwrap(try env.graph.db.task(id: 1))
        XCTAssertEqual(task.handle, nef)
        XCTAssertEqual(task.mode, ObjectKeys.modeLive)
        XCTAssertEqual(task.priority, 100)
        XCTAssertEqual(task.totalBytes, 680_000)
        // RAW goes to the Download folder (MediaPublisher.topDirectory takes the first segment of
        // MediaKinds.relativeDir, whose RAW branch is "Download/Z50II Connect/RAW").
        XCTAssertEqual(task.mediaUri, "Z50II Connect/Download/DSC_0122.NEF")
    }

    func testResumeKeepsBaselineAndHandlesDiffPicksUpCapture() throws {
        let env = try makeEnv("live-resume")
        defer { teardown(env) }
        let key = try connectAndIndex(env)
        env.graph.live.enable()
        XCTAssertTrue(waitBaseline(env))
        env.graph.live.disable()
        XCTAssertFalse(env.graph.live.currentState.active)

        // Photo taken while live transfer was switched off (baseline still holds handles 1...120).
        let h = try env.server.addPhoto(ext: "JPG")
        XCTAssertEqual(h, 121)

        env.graph.settings.setLiveModeEnabled(true)
        env.graph.live.resumeIfEnabled()
        XCTAssertTrue(waitUntil(25, description: "resume picked up new photo via handles diff") {
            let s = env.graph.live.currentState
            return s.active && s.detected == 1 && s.lastMessage.contains("已自动入队")
        })
        XCTAssertEqual(env.graph.live.currentState.lastDetectedName, "DSC_0121.JPG")
        XCTAssertTrue(env.graph.log.readTail(maxLines: 1200).contains("即拍即传恢复既有基线（未重建）"))

        let seen = try env.graph.db.liveSeenHandles(cameraKey: key, storageId: DemoPtpServer.CARD_STORAGE_ID)
        XCTAssertEqual(seen.count, 121)
        XCTAssertTrue(seen.contains(h))
        XCTAssertTrue(waitUntil(30, description: "resumed live task completed") {
            guard let t = try? env.graph.db.task(id: 1) else { return false }
            return t.status == TaskStatus.completed
        })
        let task = try XCTUnwrap(try env.graph.db.task(id: 1))
        XCTAssertEqual(task.handle, h)
        XCTAssertEqual(task.mode, ObjectKeys.modeLive)
        XCTAssertEqual(task.priority, 100)
        XCTAssertEqual(task.mediaUri, "Z50II Connect/Pictures/DSC_0121.JPG")
    }
}