import XCTest
import PTPCore
@testable import AppCore

final class ConnectionServiceTests: XCTestCase {
    private func makeLog(_ dir: URL) -> DiagnosticLog {
        DiagnosticLog(fileURL: dir.appendingPathComponent("diagnostics.log"))
    }

    func testConnectHotspotFullFlowAndAutoPairing() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = makeTempDirectory()
        let server = try DemoPtpServer().start()
        defer { server.close() }
        let db = try AppDatabase.inMemory()
        let log = makeLog(dir)
        let settings = SettingsStore(defaults: defaults)
        let service = ConnectionService(settings: settings, db: db, log: log, enableDiscoveryFallback: false)

        service.connectHotspot(host: "127.0.0.1", port: server.port)
        XCTAssertTrue(waitUntil(description: "connected") { isConnected(service.currentState) })

        guard case .connected(let info) = service.currentState else { return XCTFail("not connected") }
        XCTAssertEqual(info.cameraName, "NIKON CORPORATION NIKON Z 50II")
        XCTAssertEqual(info.cameraKey, "z50ii-DEMO00000001")
        XCTAssertEqual(info.host, "127.0.0.1")
        XCTAssertEqual(info.port, server.port)
        XCTAssertEqual(info.topology, "HOTSPOT")
        XCTAssertEqual(info.cardIds, [DemoPtpServer.CARD_STORAGE_ID])
        XCTAssertEqual(info.device.serialNumber, "DEMO00000001")
        XCTAssertEqual(info.device.deviceVersion, "C 1.11")
        XCTAssertEqual(info.storageInfos.count, 2)
        XCTAssertNotNil(service.currentClient())
        XCTAssertEqual(service.currentCameraKey, "z50ii-DEMO00000001")
        XCTAssertEqual(settings.current.lastHost, "127.0.0.1")
        XCTAssertEqual(settings.current.lastPort, server.port)
        XCTAssertEqual(settings.current.lastTopology, "HOTSPOT")

        let cameras = try db.allCameras()
        XCTAssertEqual(cameras.count, 1)
        XCTAssertEqual(cameras.first?.cameraKey, "z50ii-DEMO00000001")
        XCTAssertEqual(cameras.first?.name, "NIKON CORPORATION NIKON Z 50II")
        XCTAssertEqual(cameras.first?.lastHost, "127.0.0.1")
        XCTAssertEqual(cameras.first?.lastTopology, "HOTSPOT")

        // Auto pairing fires ~0.7s after a successful connect.
        XCTAssertTrue(waitUntil(6, description: "auto paired") {
            settings.current.smartPairedCameraKey == "z50ii-DEMO00000001" && server.paired
        })
        XCTAssertTrue(waitUntil(2, description: "pairing state done") {
            service.currentPairing.done && service.currentPairing.code == "1472"
        })
        let logText = log.readTail(maxLines: 300)
        XCTAssertTrue(logText.contains("连接成功"))
        XCTAssertTrue(logText.contains("相机配对完成"))
    }

    func testDisconnectClearsStateAndTryAutoConnectReconnects() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = makeTempDirectory()
        let server = try DemoPtpServer().start()
        defer { server.close() }
        let db = try AppDatabase.inMemory()
        let settings = SettingsStore(defaults: defaults)
        let service = ConnectionService(settings: settings, db: db, log: makeLog(dir), enableDiscoveryFallback: false)

        service.connectHotspot(host: "127.0.0.1", port: server.port)
        XCTAssertTrue(waitUntil(description: "connected") { isConnected(service.currentState) })

        service.disconnect()
        XCTAssertFalse(isConnected(service.currentState))
        if case .disconnected = service.currentState {} else { XCTFail("expected disconnected") }
        XCTAssertNil(service.currentClient())
        XCTAssertNil(service.currentCameraKey)
        XCTAssertNil(service.currentDeviceInfo)

        // Remembered host is 127.0.0.1 (port is not remembered by settings; auto connect uses lastPort=15740).
        // Use a fresh service with explicit auto connect and a lastHost/lastPort pointing at the demo port.
        settings.rememberSuccess(topology: "HOTSPOT", host: "127.0.0.1", port: server.port, ssid: "")
        let service2 = ConnectionService(settings: settings, db: db, log: makeLog(dir), enableDiscoveryFallback: false)
        service2.tryAutoConnect()
        XCTAssertTrue(waitUntil(description: "auto connected") { isConnected(service2.currentState) })
        service2.disconnect()
    }

    func testPortClosedFailsAtStepThree() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = makeTempDirectory()
        let server = try DemoPtpServer(initialObjects: 0)
        let closedPort = server.port
        server.close()
        let db = try AppDatabase.inMemory()
        let settings = SettingsStore(defaults: defaults)
        let log = makeLog(dir)
        let service = ConnectionService(settings: settings, db: db, log: log, enableDiscoveryFallback: false)

        service.connectHotspot(host: "127.0.0.1", port: closedPort)
        XCTAssertTrue(waitUntil(description: "failed") { isFailed(service.currentState) })
        guard case .failed(let message, let hint, let host) = service.currentState else { return XCTFail("expected failed") }
        XCTAssertTrue(message.contains("无法连接到 127.0.0.1:\(closedPort)"), message)
        XCTAssertFalse(hint.isEmpty)
        XCTAssertEqual(host, "127.0.0.1")
        XCTAssertNil(service.currentClient())
        XCTAssertTrue(try db.allCameras().isEmpty)
        let logText = log.readTail(maxLines: 200)
        XCTAssertTrue(logText.contains("连接步骤 3 失败"), logText)
    }

    func testHandshakeRejectedFailsAtStepFour() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = makeTempDirectory()
        let server = try DemoPtpServer(initialObjects: 2).start()
        defer { server.close() }
        let db = try AppDatabase.inMemory()
        let settings = SettingsStore(defaults: defaults)
        let service = ConnectionService(settings: settings, db: db, log: makeLog(dir), enableDiscoveryFallback: false)
        server.failNextInit = true

        service.connectHotspot(host: "127.0.0.1", port: server.port)
        XCTAssertTrue(waitUntil(description: "failed") { isFailed(service.currentState) })
        guard case .failed(let message, let hint, _) = service.currentState else { return XCTFail("expected failed") }
        XCTAssertTrue(message.contains("PTP/IP 握手被相机拒绝"), message)
        XCTAssertTrue(hint.contains("SnapBridge"))
        XCTAssertNil(service.currentClient())
    }

    func testSessionAlreadyOpenFailsAtStepFive() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = makeTempDirectory()
        let server = try DemoPtpServer(initialObjects: 2).start()
        defer { server.close() }
        let db = try AppDatabase.inMemory()
        let settings = SettingsStore(defaults: defaults)
        let service = ConnectionService(settings: settings, db: db, log: makeLog(dir), enableDiscoveryFallback: false)
        server.sessionAlreadyOpenOnce = true

        service.connectHotspot(host: "127.0.0.1", port: server.port)
        XCTAssertTrue(waitUntil(description: "failed") { isFailed(service.currentState) })
        guard case .failed(let message, let hint, _) = service.currentState else { return XCTFail("expected failed") }
        XCTAssertTrue(message.contains("SessionAlreadyOpen"), message)
        XCTAssertTrue(hint.contains("SnapBridge"))
        XCTAssertNil(service.currentClient())
    }

    func testReconnectAfterServerDropsConnection() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = makeTempDirectory()
        let server = try DemoPtpServer(initialObjects: 2).start()
        defer { server.close() }
        let db = try AppDatabase.inMemory()
        let settings = SettingsStore(defaults: defaults)
        let service = ConnectionService(settings: settings, db: db, log: makeLog(dir), enableDiscoveryFallback: false)
        // Disable auto pairing to keep this test focused on reconnect timing.
        settings.setAutoPairSmartDevice(false)

        service.connectHotspot(host: "127.0.0.1", port: server.port)
        XCTAssertTrue(waitUntil(description: "connected") { isConnected(service.currentState) })
        let connectionsBefore = server.connectionCount

        server.forceDisconnectClients()
        XCTAssertTrue(waitUntil(3, description: "reconnecting attempt 1") { isReconnecting(service.currentState) })
        if case .reconnecting(let attempt, let delay, let lastError, let host, _) = service.currentState {
            XCTAssertEqual(attempt, 1)
            XCTAssertEqual(delay, 1_000)
            XCTAssertFalse(lastError.isEmpty)
            XCTAssertEqual(host, "127.0.0.1")
        }
        XCTAssertTrue(waitUntil(8, description: "reconnected") { isConnected(service.currentState) })
        XCTAssertGreaterThan(server.connectionCount, connectionsBefore)
        XCTAssertNotNil(service.currentClient())

        service.disconnect()
        XCTAssertFalse(isConnected(service.currentState))
    }

    func testManualPairingFailureDoesNotCrash() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = makeTempDirectory()
        let server = try DemoPtpServer(initialObjects: 2).start()
        defer { server.close() }
        let db = try AppDatabase.inMemory()
        let settings = SettingsStore(defaults: defaults)
        settings.setAutoPairSmartDevice(false)
        let service = ConnectionService(settings: settings, db: db, log: makeLog(dir), enableDiscoveryFallback: false)

        // Pairing before connecting is rejected with a message instead of crashing.
        service.pairCamera()
        XCTAssertTrue(waitUntil(2, description: "pairing error") { service.currentPairing.error && !service.currentPairing.message.isEmpty })

        service.connectHotspot(host: "127.0.0.1", port: server.port)
        XCTAssertTrue(waitUntil(description: "connected") { isConnected(service.currentState) })
        service.clearPairingState()
        service.pairCamera()
        XCTAssertTrue(waitUntil(5, description: "manual pairing done") {
            service.currentPairing.done && server.pairingCompleteCount >= 1
        })
        XCTAssertEqual(settings.current.smartPairedCameraKey, "z50ii-DEMO00000001")
        service.disconnect()
    }
}