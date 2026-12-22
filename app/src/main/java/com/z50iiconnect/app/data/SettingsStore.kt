package com.z50iiconnect.app.data

import android.content.Context
import android.content.SharedPreferences
import com.z50iiconnect.ptp.Ptp
import com.z50iiconnect.ptp.logic.TransferFormat
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

data class AppSettings(
    val importPreviouslyLocked: Boolean = false,
    val transferFormat: TransferFormat = TransferFormat.ALL,
    val autoReconnect: Boolean = true,
    val liveModeEnabled: Boolean = false,
    val lockedWatchEnabled: Boolean = false,
    val lastTopology: String = "",
    val lastSsid: String = "",
    val lastHost: String = "",
    val lastPort: Int = Ptp.DEFAULT_PORT,
    val diagnosticsEnabled: Boolean = true,
    val autoPairSmartDevice: Boolean = true,
    val smartPairedCameraKey: String = "",
    val deleteAfterBrowse: Boolean = false,
    val deleteAfterVideo: Boolean = false,
    val deleteAfterLocked: Boolean = false,
    val deleteAfterLive: Boolean = false,
    val darkTheme: Boolean = false,
    val queuePaused: Boolean = false,
)

class SettingsStore(context: Context) {
    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences("z50ii_settings", Context.MODE_PRIVATE)
    private val _state = MutableStateFlow(read())
    val state: StateFlow<AppSettings> = _state

    val current: AppSettings get() = _state.value

    private fun read(): AppSettings = AppSettings(
        importPreviouslyLocked = prefs.getBoolean(KEY_IMPORT_LOCKED, false),
        transferFormat = TransferFormat.fromName(prefs.getString(KEY_FORMAT, TransferFormat.ALL.name)),
        autoReconnect = prefs.getBoolean(KEY_AUTO_RECONNECT, true),
        liveModeEnabled = prefs.getBoolean(KEY_LIVE_ENABLED, false),
        lockedWatchEnabled = prefs.getBoolean(KEY_LOCKED_WATCH, false),
        lastTopology = prefs.getString(KEY_LAST_TOPOLOGY, "") ?: "",
        lastSsid = prefs.getString(KEY_LAST_SSID, "") ?: "",
        lastHost = prefs.getString(KEY_LAST_HOST, "") ?: "",
        lastPort = prefs.getInt(KEY_LAST_PORT, Ptp.DEFAULT_PORT),
        diagnosticsEnabled = prefs.getBoolean(KEY_DIAGNOSTICS, true),
        autoPairSmartDevice = prefs.getBoolean(KEY_AUTO_PAIR, true),
        smartPairedCameraKey = prefs.getString(KEY_SMART_PAIRED_CAMERA, "") ?: "",
        deleteAfterBrowse = prefs.getBoolean(KEY_DELETE_BROWSE, false),
        deleteAfterVideo = prefs.getBoolean(KEY_DELETE_VIDEO, false),
        deleteAfterLocked = prefs.getBoolean(KEY_DELETE_LOCKED, false),
        deleteAfterLive = prefs.getBoolean(KEY_DELETE_LIVE, false),
        darkTheme = prefs.getBoolean(KEY_DARK_THEME, false),
        queuePaused = prefs.getBoolean(KEY_QUEUE_PAUSED, false),
    )

    private inline fun edit(crossinline block: (SharedPreferences.Editor) -> Unit) {
        val editor = prefs.edit()
        block(editor)
        editor.apply()
        _state.value = read()
    }

    fun setImportPreviouslyLocked(value: Boolean) = edit { it.putBoolean(KEY_IMPORT_LOCKED, value) }
    fun setTransferFormat(value: TransferFormat) = edit { it.putString(KEY_FORMAT, value.name) }
    fun setAutoReconnect(value: Boolean) = edit { it.putBoolean(KEY_AUTO_RECONNECT, value) }
    fun setLiveModeEnabled(value: Boolean) = edit { it.putBoolean(KEY_LIVE_ENABLED, value) }
    fun setLockedWatchEnabled(value: Boolean) = edit { it.putBoolean(KEY_LOCKED_WATCH, value) }
    fun setDiagnosticsEnabled(value: Boolean) = edit { it.putBoolean(KEY_DIAGNOSTICS, value) }
    fun setAutoPairSmartDevice(value: Boolean) = edit { it.putBoolean(KEY_AUTO_PAIR, value) }
    fun setSmartPairedCameraKey(value: String) = edit { it.putString(KEY_SMART_PAIRED_CAMERA, value) }
    fun setDeleteAfterBrowse(value: Boolean) = edit { it.putBoolean(KEY_DELETE_BROWSE, value) }
    fun setDeleteAfterVideo(value: Boolean) = edit { it.putBoolean(KEY_DELETE_VIDEO, value) }
    fun setDeleteAfterLocked(value: Boolean) = edit { it.putBoolean(KEY_DELETE_LOCKED, value) }
    fun setDeleteAfterLive(value: Boolean) = edit { it.putBoolean(KEY_DELETE_LIVE, value) }
    fun setDarkTheme(value: Boolean) = edit { it.putBoolean(KEY_DARK_THEME, value) }
    fun setQueuePaused(value: Boolean) = edit { it.putBoolean(KEY_QUEUE_PAUSED, value) }

    fun rememberSuccess(topology: String, host: String, port: Int, ssid: String = "") = edit {
        it.putString(KEY_LAST_TOPOLOGY, topology)
        it.putString(KEY_LAST_HOST, host)
        it.putInt(KEY_LAST_PORT, port)
        if (ssid.isNotBlank()) it.putString(KEY_LAST_SSID, ssid)
    }

    fun forgetConnection() = edit {
        it.remove(KEY_LAST_TOPOLOGY)
        it.remove(KEY_LAST_SSID)
        it.remove(KEY_LAST_HOST)
        it.remove(KEY_LAST_PORT)
        it.remove(KEY_SMART_PAIRED_CAMERA)
    }

    companion object {
        const val TOPOLOGY_HOTSPOT = "HOTSPOT"
        const val TOPOLOGY_AP = "AP"
        private const val KEY_IMPORT_LOCKED = "import_previously_locked"
        private const val KEY_FORMAT = "transfer_format"
        private const val KEY_AUTO_RECONNECT = "auto_reconnect"
        private const val KEY_LIVE_ENABLED = "live_mode_enabled"
        private const val KEY_LOCKED_WATCH = "locked_watch_enabled"
        private const val KEY_LAST_TOPOLOGY = "last_topology"
        private const val KEY_LAST_SSID = "last_ssid"
        private const val KEY_LAST_HOST = "last_host"
        private const val KEY_LAST_PORT = "last_port"
        private const val KEY_DIAGNOSTICS = "diagnostics_enabled"
        private const val KEY_AUTO_PAIR = "auto_pair_smart_device"
        private const val KEY_SMART_PAIRED_CAMERA = "smart_paired_camera_key"
        private const val KEY_DELETE_BROWSE = "delete_after_browse"
        private const val KEY_DELETE_VIDEO = "delete_after_video"
        private const val KEY_DELETE_LOCKED = "delete_after_locked"
        private const val KEY_DELETE_LIVE = "delete_after_live"
        private const val KEY_DARK_THEME = "dark_theme"
        private const val KEY_QUEUE_PAUSED = "queue_paused"
    }
}