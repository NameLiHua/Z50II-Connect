import Foundation
import Combine
import PTPCore

/// Mirrors app/.../data/SettingsStore.kt `AppSettings` field-for-field.
public struct AppSettings: Equatable {
    public var importPreviouslyLocked: Bool
    public var transferFormat: TransferFormat
    public var autoReconnect: Bool
    public var liveModeEnabled: Bool
    public var lockedWatchEnabled: Bool
    public var lastTopology: String
    public var lastSsid: String
    public var lastHost: String
    public var lastPort: Int
    public var diagnosticsEnabled: Bool
    public var autoPairSmartDevice: Bool
    public var smartPairedCameraKey: String
    public var deleteAfterBrowse: Bool
    public var deleteAfterVideo: Bool
    public var deleteAfterLocked: Bool
    public var deleteAfterLive: Bool
    public var darkTheme: Bool
    public var queuePaused: Bool

    public init(
        importPreviouslyLocked: Bool = false,
        transferFormat: TransferFormat = .all,
        autoReconnect: Bool = true,
        liveModeEnabled: Bool = false,
        lockedWatchEnabled: Bool = false,
        lastTopology: String = "",
        lastSsid: String = "",
        lastHost: String = "",
        lastPort: Int = Ptp.DEFAULT_PORT,
        diagnosticsEnabled: Bool = true,
        autoPairSmartDevice: Bool = true,
        smartPairedCameraKey: String = "",
        deleteAfterBrowse: Bool = false,
        deleteAfterVideo: Bool = false,
        deleteAfterLocked: Bool = false,
        deleteAfterLive: Bool = false,
        darkTheme: Bool = false,
        queuePaused: Bool = false
    ) {
        self.importPreviouslyLocked = importPreviouslyLocked
        self.transferFormat = transferFormat
        self.autoReconnect = autoReconnect
        self.liveModeEnabled = liveModeEnabled
        self.lockedWatchEnabled = lockedWatchEnabled
        self.lastTopology = lastTopology
        self.lastSsid = lastSsid
        self.lastHost = lastHost
        self.lastPort = lastPort
        self.diagnosticsEnabled = diagnosticsEnabled
        self.autoPairSmartDevice = autoPairSmartDevice
        self.smartPairedCameraKey = smartPairedCameraKey
        self.deleteAfterBrowse = deleteAfterBrowse
        self.deleteAfterVideo = deleteAfterVideo
        self.deleteAfterLocked = deleteAfterLocked
        self.deleteAfterLive = deleteAfterLive
        self.darkTheme = darkTheme
        self.queuePaused = queuePaused
    }
}

/// UserDefaults-backed settings store. Keys mirror the Android SharedPreferences file `z50ii_settings`.
public final class SettingsStore: ObservableObject {
    public static let topologyHotspot = "HOTSPOT"
    public static let topologyAp = "AP"

    private enum Key {
        static let importLocked = "import_previously_locked"
        static let format = "transfer_format"
        static let autoReconnect = "auto_reconnect"
        static let liveEnabled = "live_mode_enabled"
        static let lockedWatch = "locked_watch_enabled"
        static let lastTopology = "last_topology"
        static let lastSsid = "last_ssid"
        static let lastHost = "last_host"
        static let lastPort = "last_port"
        static let diagnostics = "diagnostics_enabled"
        static let autoPair = "auto_pair_smart_device"
        static let smartPairedCamera = "smart_paired_camera_key"
        static let deleteBrowse = "delete_after_browse"
        static let deleteVideo = "delete_after_video"
        static let deleteLocked = "delete_after_locked"
        static let deleteLive = "delete_after_live"
        static let darkTheme = "dark_theme"
        static let queuePaused = "queue_paused"
    }

    private let defaults: UserDefaults
    @Published public private(set) var current: AppSettings

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.current = SettingsStore.read(from: defaults)
    }

    public static func read(from defaults: UserDefaults) -> AppSettings {
        AppSettings(
            importPreviouslyLocked: defaults.bool(forKey: Key.importLocked),
            transferFormat: TransferFormat.fromName(defaults.string(forKey: Key.format) ?? TransferFormat.all.name),
            autoReconnect: defaults.object(forKey: Key.autoReconnect) == nil ? true : defaults.bool(forKey: Key.autoReconnect),
            liveModeEnabled: defaults.bool(forKey: Key.liveEnabled),
            lockedWatchEnabled: defaults.bool(forKey: Key.lockedWatch),
            lastTopology: defaults.string(forKey: Key.lastTopology) ?? "",
            lastSsid: defaults.string(forKey: Key.lastSsid) ?? "",
            lastHost: defaults.string(forKey: Key.lastHost) ?? "",
            lastPort: defaults.object(forKey: Key.lastPort) == nil ? Ptp.DEFAULT_PORT : defaults.integer(forKey: Key.lastPort),
            diagnosticsEnabled: defaults.object(forKey: Key.diagnostics) == nil ? true : defaults.bool(forKey: Key.diagnostics),
            autoPairSmartDevice: defaults.object(forKey: Key.autoPair) == nil ? true : defaults.bool(forKey: Key.autoPair),
            smartPairedCameraKey: defaults.string(forKey: Key.smartPairedCamera) ?? "",
            deleteAfterBrowse: defaults.bool(forKey: Key.deleteBrowse),
            deleteAfterVideo: defaults.bool(forKey: Key.deleteVideo),
            deleteAfterLocked: defaults.bool(forKey: Key.deleteLocked),
            deleteAfterLive: defaults.bool(forKey: Key.deleteLive),
            darkTheme: defaults.bool(forKey: Key.darkTheme),
            queuePaused: defaults.bool(forKey: Key.queuePaused)
        )
    }

    private func refresh() {
        current = SettingsStore.read(from: defaults)
    }

    public func setImportPreviouslyLocked(_ value: Bool) { defaults.set(value, forKey: Key.importLocked); refresh() }
    public func setTransferFormat(_ value: TransferFormat) { defaults.set(value.name, forKey: Key.format); refresh() }
    public func setAutoReconnect(_ value: Bool) { defaults.set(value, forKey: Key.autoReconnect); refresh() }
    public func setLiveModeEnabled(_ value: Bool) { defaults.set(value, forKey: Key.liveEnabled); refresh() }
    public func setLockedWatchEnabled(_ value: Bool) { defaults.set(value, forKey: Key.lockedWatch); refresh() }
    public func setDiagnosticsEnabled(_ value: Bool) { defaults.set(value, forKey: Key.diagnostics); refresh() }
    public func setAutoPairSmartDevice(_ value: Bool) { defaults.set(value, forKey: Key.autoPair); refresh() }
    public func setSmartPairedCameraKey(_ value: String) { defaults.set(value, forKey: Key.smartPairedCamera); refresh() }
    public func setDeleteAfterBrowse(_ value: Bool) { defaults.set(value, forKey: Key.deleteBrowse); refresh() }
    public func setDeleteAfterVideo(_ value: Bool) { defaults.set(value, forKey: Key.deleteVideo); refresh() }
    public func setDeleteAfterLocked(_ value: Bool) { defaults.set(value, forKey: Key.deleteLocked); refresh() }
    public func setDeleteAfterLive(_ value: Bool) { defaults.set(value, forKey: Key.deleteLive); refresh() }
    public func setDarkTheme(_ value: Bool) { defaults.set(value, forKey: Key.darkTheme); refresh() }
    public func setQueuePaused(_ value: Bool) { defaults.set(value, forKey: Key.queuePaused); refresh() }

    public func rememberSuccess(topology: String, host: String, port: Int, ssid: String = "") {
        defaults.set(topology, forKey: Key.lastTopology)
        defaults.set(host, forKey: Key.lastHost)
        defaults.set(port, forKey: Key.lastPort)
        if !ssid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            defaults.set(ssid, forKey: Key.lastSsid)
        }
        refresh()
    }

    public func forgetConnection() {
        defaults.removeObject(forKey: Key.lastTopology)
        defaults.removeObject(forKey: Key.lastSsid)
        defaults.removeObject(forKey: Key.lastHost)
        defaults.removeObject(forKey: Key.lastPort)
        defaults.removeObject(forKey: Key.smartPairedCamera)
        refresh()
    }
}