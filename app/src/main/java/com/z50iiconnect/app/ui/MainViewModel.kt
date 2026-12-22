package com.z50iiconnect.app.ui

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import coil.imageLoader
import com.z50iiconnect.app.AppGraph
import com.z50iiconnect.app.data.CameraEntity
import com.z50iiconnect.app.data.CameraObjectEntity
import com.z50iiconnect.app.data.IndexCounts
import com.z50iiconnect.app.data.ObjectKeys
import com.z50iiconnect.app.data.TransferTaskEntity
import com.z50iiconnect.app.ptp.ConnectionDoctor
import com.z50iiconnect.app.ptp.IndexSyncState
import com.z50iiconnect.app.ptp.CheckStatus
import com.z50iiconnect.app.service.TransferService
import com.z50iiconnect.app.transfer.LiveState
import com.z50iiconnect.app.transfer.LockedScanState
import com.z50iiconnect.app.transfer.TransferRuntimeState
import com.z50iiconnect.ptp.PtpDeviceInfo
import com.z50iiconnect.ptp.PtpStorageInfo
import com.z50iiconnect.ptp.logic.TransferFormat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import java.io.File

@OptIn(ExperimentalCoroutinesApi::class)
class MainViewModel(app: Application) : AndroidViewModel(app) {
    private val graph = AppGraph.get(app)
    private val db = graph.db

    val connectionState = graph.connection.state
    val pairing = graph.connection.pairing
    val settings = graph.settings.state
    val deviceInfo: StateFlow<PtpDeviceInfo?> = graph.connection.deviceInfo
    val storageInfos: StateFlow<List<PtpStorageInfo>> = graph.connection.storageInfos
    val indexState: StateFlow<IndexSyncState> = graph.index.state
    val runtime: StateFlow<TransferRuntimeState> = graph.transfer.runtime
    val summary: StateFlow<com.z50iiconnect.app.transfer.TransferSummary> =
        graph.transfer.summaryFlow().stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), com.z50iiconnect.app.transfer.TransferSummary())
    val lockedState: StateFlow<LockedScanState> = graph.transfer.lockedState
    val liveState: StateFlow<LiveState> = graph.live.state

    private val cameraKey: StateFlow<String?> = graph.connection.cameraKey

    val counts: StateFlow<IndexCounts> = cameraKey.flatMapLatest { key ->
        if (key.isNullOrBlank()) flowOf(IndexCounts()) else db.objectDao().observeCounts(key)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), IndexCounts())

    val allObjects: StateFlow<List<CameraObjectEntity>> = cameraKey.flatMapLatest { key ->
        if (key.isNullOrBlank()) flowOf(emptyList()) else db.objectDao().observeAll(key)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())

    val protectedObjects: StateFlow<List<CameraObjectEntity>> = cameraKey.flatMapLatest { key ->
        if (key.isNullOrBlank()) flowOf(emptyList()) else db.objectDao().observeProtected(key)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())

    val baselineCount: StateFlow<Int> = cameraKey.flatMapLatest { key ->
        if (key.isNullOrBlank()) flowOf(0) else db.lockedDao().observeBaselineCount(key)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), 0)

    val tasks: StateFlow<List<TransferTaskEntity>> = db.transferDao().observeRecent()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())

    val failedTasks: StateFlow<List<TransferTaskEntity>> = db.transferDao().observeFailed()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())

    private val _discoveredHosts = MutableStateFlow<List<String>>(emptyList())
    val discoveredHosts: StateFlow<List<String>> = _discoveredHosts.asStateFlow()
    private val _scanningHosts = MutableStateFlow(false)
    val scanningHosts: StateFlow<Boolean> = _scanningHosts.asStateFlow()

    private val _wifiScanResults = MutableStateFlow<List<String>>(emptyList())
    val wifiScanResults: StateFlow<List<String>> = _wifiScanResults.asStateFlow()
    private val _scanningWifi = MutableStateFlow(false)
    val scanningWifi: StateFlow<Boolean> = _scanningWifi.asStateFlow()

    private val _doctorChecks = MutableStateFlow<List<com.z50iiconnect.app.ptp.DoctorCheck>>(emptyList())
    val doctorChecks: StateFlow<List<com.z50iiconnect.app.ptp.DoctorCheck>> = _doctorChecks.asStateFlow()

    private val _logTail = MutableStateFlow("")
    val logTail: StateFlow<String> = _logTail.asStateFlow()

    private val _thumbCacheBytes = MutableStateFlow(0L)
    val thumbCacheBytes: StateFlow<Long> = _thumbCacheBytes.asStateFlow()

    private val _messages = MutableSharedFlow<String>(extraBufferCapacity = 8)
    val messages: SharedFlow<String> = _messages.asSharedFlow()

    val latestCamera: Flow<CameraEntity?> = db.cameraDao().observeLatest()

    init {
        refreshDoctor()
        refreshCacheSize()
        refreshDiagnostics()
    }

    fun onAppForeground() {
        graph.onAppForeground()
        refreshDoctor()
        refreshCacheSize()
    }

    fun emitMessage(message: String) {
        viewModelScope.launch { _messages.emit(message) }
    }

    // region connection

    fun connectHotspot(host: String) {
        if (host.isBlank()) {
            emitMessage("请填写相机 IP 或先扫描")
            return
        }
        graph.connection.connectHotspot(host)
        refreshDoctor()
    }

    fun connectAp(ssid: String, password: String) {
        if (ssid.isBlank()) {
            emitMessage("请填写或选择相机 Wi-Fi 名称")
            return
        }
        if (password.isNotEmpty() && password.length < 8) {
            emitMessage("相机 Wi-Fi 密码通常为 8 位，请核对相机屏幕上的密码")
        }
        graph.connection.connectAp(ssid, password)
        refreshDoctor()
    }

    fun disconnect() {
        if (graph.live.state.value.active) graph.live.disable()
        graph.connection.disconnect()
        refreshDoctor()
    }

    fun retryConnection() = graph.connection.retryLast()

    fun pairCamera() {
        graph.connection.pairCamera()
    }

    fun clearPairingState() {
        graph.connection.clearPairingState()
    }

    fun setAutoPairSmartDevice(value: Boolean) {
        graph.settings.setAutoPairSmartDevice(value)
        emitMessage(if (value) "已开启：连接相机后自动完成配对" else "已关闭自动配对；可在设置里手动点“配对相机”")
    }

    /** On launch, silently try the last successful hotspot camera if the user enabled auto-reconnect. */
    fun tryAutoConnect() {
        val s = graph.settings.current
        if (s.autoReconnect && s.lastTopology == com.z50iiconnect.app.data.SettingsStore.TOPOLOGY_HOTSPOT && s.lastHost.isNotBlank()) {
            graph.connection.tryAutoConnect()
        }
    }

/** Reconnect to the last remembered hotspot camera, refreshing the host field state in ConnectionManager. */
    fun retryOrLastHotspot() {
        val s = graph.settings.current
        if (s.lastTopology == com.z50iiconnect.app.data.SettingsStore.TOPOLOGY_HOTSPOT && s.lastHost.isNotBlank()) {
            graph.connection.connectHotspot(s.lastHost)
        } else if (s.lastHost.isNotBlank()) {
            graph.connection.connectHotspot(s.lastHost)
        } else {
            emitMessage("没有上次连接记录，请先扫描或输入相机 IP")
        }
    }

    fun forgetConnection() {
        graph.settings.forgetConnection()
        emitMessage("已忘记上次连接记录")
    }

    fun scanHotspotHosts() {
        if (_scanningHosts.value) return
        viewModelScope.launch(Dispatchers.IO) {
            _scanningHosts.value = true
            try {
                _discoveredHosts.value = graph.connection.scanHotspotHosts()
                if (_discoveredHosts.value.isEmpty()) emitMessage("未在手机网段内找到 15740 端口，请按提示检查相机热点连接")
            } catch (e: Throwable) {
                emitMessage("扫描失败：${e.message}")
            } finally {
                _scanningHosts.value = false
            }
        }
    }

    fun scanWifiNetworks() {
        if (_scanningWifi.value) return
        viewModelScope.launch(Dispatchers.IO) {
            _scanningWifi.value = true
            try {
                _wifiScanResults.value = graph.wifiBinder.scanWifiNetworks()
                if (_wifiScanResults.value.isEmpty()) emitMessage("没有扫描到 Wi-Fi。可打开系统 Wi-Fi 页面确认，或直接在下方手动输入相机 SSID")
            } catch (e: Throwable) {
                emitMessage("扫描 Wi-Fi 失败：${e.message}")
            } finally {
                _scanningWifi.value = false
            }
        }
    }

    fun refreshDoctor() {
        viewModelScope.launch(Dispatchers.IO) {
            _doctorChecks.value = runCatching { ConnectionDoctor.inspect(getApplication()) }.getOrDefault(emptyList())
        }
    }

    // endregion

    // region index / thumbnails

    fun refreshIndex() = graph.index.refresh()

    suspend fun mediaUriFor(obj: CameraObjectEntity): String? {
        if (obj.fingerprint.isNotBlank()) {
            db.ledgerDao().find(obj.cameraKey, obj.fingerprint)?.mediaUri?.let { return it }
        }
        return db.transferDao().findActiveOrCompleted(
            obj.cameraKey, obj.storageId, obj.handle, obj.size,
        )?.mediaUri
    }

    fun smallCached(obj: CameraObjectEntity): File? = graph.thumbs.cachedSmall(obj)
    fun largeCached(obj: CameraObjectEntity): File? = graph.thumbs.cachedLarge(obj)
    suspend fun loadSmall(obj: CameraObjectEntity): File? = graph.thumbs.smallFile(obj)
    suspend fun loadLarge(obj: CameraObjectEntity): File? = graph.thumbs.largeFile(obj)

    fun refreshCacheSize() {
        viewModelScope.launch(Dispatchers.IO) {
            _thumbCacheBytes.value = runCatching { graph.thumbCache.totalBytes() }.getOrDefault(0L)
        }
    }

    fun clearThumbCache() {
        viewModelScope.launch(Dispatchers.IO) {
            runCatching { getApplication<Application>().imageLoader.memoryCache?.clear() }
            graph.thumbCache.clear()
            _thumbCacheBytes.value = 0L
            emitMessage("缩略图缓存已清理")
        }
    }

    // endregion

    // region transfers

    fun enqueueBrowse(selected: List<CameraObjectEntity>) {
        viewModelScope.launch {
            val r = graph.transfer.enqueue(selected, ObjectKeys.MODE_BROWSE)
            emitMessage(r.message)
        }
    }

    fun enqueueVideos(selected: List<CameraObjectEntity>) {
        viewModelScope.launch {
            val r = graph.transfer.enqueue(selected, ObjectKeys.MODE_VIDEO)
            emitMessage(r.message)
        }
    }

    fun enqueueLocked(selected: List<CameraObjectEntity>) {
        viewModelScope.launch {
            val r = graph.transfer.enqueue(selected, ObjectKeys.MODE_LOCKED)
            emitMessage(r.message)
        }
    }

    fun retryTask(id: Long) = graph.transfer.retryTask(id)

    fun setQueuePaused(paused: Boolean) = graph.transfer.setQueuePaused(paused)

    fun cancelTask(id: Long) = graph.transfer.cancelTask(id)

    fun cancelAllPending() {
        viewModelScope.launch {
            val n = graph.transfer.cancelAllPending()
            emitMessage(if (n > 0) "已取消 $n 项待传任务" else "没有可取消的待传任务")
        }
    }

    fun ensureServiceForTransfer() {
        TransferService.start(getApplication())
    }

    // endregion

    // region locked mode

    fun startLockedScan() {
        if (graph.settings.current.lockedWatchEnabled) {
            // scan itself enables watch; nothing to pre-set
        }
        graph.transfer.startLockedScan()
        graph.transfer.requestServiceIfNeeded()
    }

    fun resetLockedBaseline() = graph.transfer.resetLockedBaseline()

    fun setLockedWatchEnabled(value: Boolean) {
        graph.settings.setLockedWatchEnabled(value)
        emitMessage(if (value) "已开启锁定增量监听" else "已关闭锁定增量监听；新锁定照片可在锁定页手动重扫")
    }

    // endregion

    // region live

    fun enableLive() {
        graph.live.enable()
        TransferService.start(getApplication())
    }

    fun disableLive() {
        graph.live.disable()
    }

    // endregion

    // region settings

    fun setImportPreviouslyLocked(value: Boolean) {
        graph.settings.setImportPreviouslyLocked(value)
        if (!value) {
            emitMessage("关闭后：首次扫描会把当前所有锁定照片记为基线，不导入旧锁定照片")
        } else {
            emitMessage("开启后：所有锁定且未导入过的照片都会进入传输队列")
        }
    }

    fun setTransferFormat(value: TransferFormat) = graph.settings.setTransferFormat(value)

    fun setAutoReconnect(value: Boolean) = graph.settings.setAutoReconnect(value)

    fun setDiagnosticsEnabled(value: Boolean) = graph.settings.setDiagnosticsEnabled(value)

    fun setDeleteAfterBrowse(value: Boolean) = graph.settings.setDeleteAfterBrowse(value)
    fun setDeleteAfterVideo(value: Boolean) = graph.settings.setDeleteAfterVideo(value)
    fun setDeleteAfterLocked(value: Boolean) = graph.settings.setDeleteAfterLocked(value)
    fun setDeleteAfterLive(value: Boolean) = graph.settings.setDeleteAfterLive(value)

    fun setDarkTheme(value: Boolean) {
        graph.settings.setDarkTheme(value)
        emitMessage(if (value) "已切换到深色主题" else "已切换到白色主题")
    }

    fun refreshDiagnostics() {
        viewModelScope.launch(Dispatchers.IO) {
            _logTail.value = graph.log.readTail(220)
        }
    }

    fun clearDiagnosticsLog() {
        graph.log.clear()
        refreshDiagnostics()
        emitMessage("诊断日志已清空")
    }

    fun doctorSummary(): String {
        val state = connectionState.value
        // Read synchronously: refreshDiagnostics() is async, so reading _logTail right after it returned "暂无诊断日志".
        val tail = graph.log.readTail(220)
        _logTail.value = tail
        val extra = buildString {
            appendLine("状态=$state")
            appendLine("诊断配置=${graph.connection.currentConfigSummary()}")
            appendLine("索引=${indexState.value.lastMessage}")
            appendLine("运行=${runtime.value}")
            appendLine("日志尾部：")
            append(tail)
        }
        return ConnectionDoctor.summaryText(getApplication(), extra)
    }

    // endregion
}