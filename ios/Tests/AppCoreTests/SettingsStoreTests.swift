import XCTest
import PTPCore
@testable import AppCore

final class SettingsStoreTests: XCTestCase {
    func testDefaultsMatchAndroid() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let s = SettingsStore(defaults: defaults).current
        XCTAssertFalse(s.importPreviouslyLocked)
        XCTAssertEqual(s.transferFormat, .all)
        XCTAssertTrue(s.autoReconnect)
        XCTAssertFalse(s.liveModeEnabled)
        XCTAssertFalse(s.lockedWatchEnabled)
        XCTAssertEqual(s.lastTopology, "")
        XCTAssertEqual(s.lastSsid, "")
        XCTAssertEqual(s.lastHost, "")
        XCTAssertEqual(s.lastPort, 15740)
        XCTAssertTrue(s.diagnosticsEnabled)
        XCTAssertTrue(s.autoPairSmartDevice)
        XCTAssertEqual(s.smartPairedCameraKey, "")
        XCTAssertFalse(s.deleteAfterBrowse)
        XCTAssertFalse(s.deleteAfterVideo)
        XCTAssertFalse(s.deleteAfterLocked)
        XCTAssertFalse(s.deleteAfterLive)
        XCTAssertFalse(s.darkTheme)
        XCTAssertFalse(s.queuePaused)
    }

    func testSettersPersistAcrossInstances() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        store.setTransferFormat(.jpeg)
        store.setAutoReconnect(false)
        store.setDarkTheme(true)
        store.setImportPreviouslyLocked(true)
        store.setDeleteAfterVideo(true)
        store.setQueuePaused(true)
        store.setDiagnosticsEnabled(false)
        store.setAutoPairSmartDevice(false)
        store.setSmartPairedCameraKey("z50ii-X")

        let reloaded = SettingsStore(defaults: defaults).current
        XCTAssertEqual(reloaded.transferFormat, .jpeg)
        XCTAssertFalse(reloaded.autoReconnect)
        XCTAssertTrue(reloaded.darkTheme)
        XCTAssertTrue(reloaded.importPreviouslyLocked)
        XCTAssertTrue(reloaded.deleteAfterVideo)
        XCTAssertTrue(reloaded.queuePaused)
        XCTAssertFalse(reloaded.diagnosticsEnabled)
        XCTAssertFalse(reloaded.autoPairSmartDevice)
        XCTAssertEqual(reloaded.smartPairedCameraKey, "z50ii-X")
        XCTAssertEqual(defaults.string(forKey: "transfer_format"), "JPEG")
    }

    func testRememberSuccessAndForgetConnection() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        store.setSmartPairedCameraKey("z50ii-A")
        store.rememberSuccess(topology: SettingsStore.topologyHotspot, host: "192.168.43.100", port: 15740, ssid: "")
        XCTAssertEqual(store.current.lastTopology, "HOTSPOT")
        XCTAssertEqual(store.current.lastHost, "192.168.43.100")
        XCTAssertEqual(store.current.lastPort, 15740)
        XCTAssertEqual(store.current.lastSsid, "")

        // Empty ssid must not overwrite the remembered SSID.
        store.rememberSuccess(topology: SettingsStore.topologyAp, host: "192.168.1.1", port: 15740, ssid: "Z50II_1234")
        store.rememberSuccess(topology: SettingsStore.topologyAp, host: "192.168.1.1", port: 15740, ssid: "")
        XCTAssertEqual(store.current.lastSsid, "Z50II_1234")
        XCTAssertEqual(store.current.lastTopology, "AP")

        store.forgetConnection()
        XCTAssertEqual(store.current.lastTopology, "")
        XCTAssertEqual(store.current.lastSsid, "")
        XCTAssertEqual(store.current.lastHost, "")
        XCTAssertEqual(store.current.lastPort, 15740)
        XCTAssertEqual(store.current.smartPairedCameraKey, "")
    }
}