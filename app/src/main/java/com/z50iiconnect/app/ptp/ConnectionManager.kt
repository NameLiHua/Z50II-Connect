package com.z50iiconnect.app.ptp

import android.content.Context
import com.z50iiconnect.app.data.AppDatabase
import com.z50iiconnect.app.data.CameraEntity
import com.z50iiconnect.app.data.DiagnosticLog
import com.z50iiconnect.app.data.SettingsStore
import com.z50iiconnect.ptp.Ptp
import com.z50iiconnect.ptp.PtpDeviceInfo
import com.z50iiconnect.ptp.PtpEvent
import com.z50iiconnect.ptp.PtpException
import com.z50iiconnect.ptp.PtpIpClient
import com.z50iiconnect.ptp.PtpIpException
import com.z50iiconnect.ptp.PtpStorageInfo
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import java.io.IOException
import java.util.Locale

enum class StepState { PENDING, RUNNING, OK, FAILED }

data class ConnectStep(
    val title: String,
    val state: StepState = StepState.PENDING,
    val detail: String = "",
)

sealed interface ConnectionState {
    data object Disconnected : ConnectionState
    data class Preparing(val steps: List<ConnectStep>) : ConnectionState
    data class Connected(
        val cameraKey: String,
        val cameraName: String,
        val host: String,
        val port: Int,
        val topology: String,
        val device: PtpDeviceInfo,
        val cardIds: List<Long>,
        val storageInfos: List<PtpStorageInfo>,
    ) : ConnectionState

    data class Reconnecting(
        val attempt: Int,
        val nextDelayMs: Long,
        val lastError: String,
        val host: String,
        val steps: List<ConnectStep> = emptyList(),
    ) : ConnectionState

    data class Failed(
        val message: String,
        val hint: String,
        val host: String? = null,
    ) : ConnectionState
}

private data class ActiveConfig(
    val topology: String,
    val host: String,
    val port: Int,
    val ssid: String = "",
    val password: String = "",
)

private sealed interface ConnectOutcome {
    data object Success : ConnectOutcome
    data class Failure(val message: String, val hint: String, val fatal: Boolean = false) : ConnectOutcome
}

/** Progress of Nikon's smart-device pairing (0x9439 / 0x952B / 0x935A). */
data class SmartPairingState(
    val running: Boolean = false,
    val done: Boolean = false,
    val error: Boolean = false,
    val code: String = "",
    val message: String = "",
)

private class StepFailure(val index: Int, override val message: String, val hint: String, val fatal: Boolean = false) : Exception(message)

/**
 * Owns discovery, network binding, PTP/IP handshake and reconnect supervision.
 * A connection loss never kills the transfer queue: the supervisor reconnects on its own with
 * capped backoff while the foreground service keeps the process alive.
 */
class ConnectionManager(
    private val context: Context,
    private val db: AppDatabase,
    private val settings: SettingsStore,
    private val log: DiagnosticLog,
    val wifiBinder: WifiBinder,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val connectMutex = Mutex()

    private val _state = MutableStateFlow<ConnectionState>(ConnectionState.Disconnected)
    val state: StateFlow<ConnectionState> = _state.asStateFlow()

    private val _events = MutableSharedFlow<PtpEvent>(extraBufferCapacity = 64)
    val events: SharedFlow<PtpEvent> = _events.asSharedFlow()

    private val _deviceInfo = MutableStateFlow<PtpDeviceInfo?>(null)
    val deviceInfo: StateFlow<PtpDeviceInfo?> = _deviceInfo.asStateFlow()
    private val _storageInfos = MutableStateFlow<List<PtpStorageInfo>>(emptyList())
    val storageInfos: StateFlow<List<PtpStorageInfo>> = _storageInfos.asStateFlow()
    private val _cameraKey = MutableStateFlow<String?>(null)
    val cameraKey: StateFlow<String?> = _cameraKey.asStateFlow()

    private val _pairing = MutableStateFlow(SmartPairingState())
    val pairing: StateFlow<SmartPairingState> = _pairing.asStateFlow()
    private val pairingMutex = Mutex()
    private val autoPairAttempted = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()

    @Volatile
    private var activeClient: PtpIpClient? = null

    @Volatile
    private var activeConfig: ActiveConfig? = null

    @Volatile
    private var lastAttemptConfig: ActiveConfig? = null

    private var connectJob: Job? = null
    private var reconnectJob: Job? = null
    private var wakeSignal: CompletableDeferred<Unit>? = null
    private var lastReconnectReason: String = ""

    var onConnected: (suspend (ConnectionState.Connected) -> Unit)? = null
    var onDisconnected: (() -> Unit)? = null

    init {
        wifiBinder.onApLost = {
            log.w(TAG, "系统报告相机 Wi-Fi 连接丢失")
            scope.launch { handleApLinkLost() }
        }
    }

    fun currentClient(): PtpIpClient? {
        val c = activeClient ?: return null
        if (c.isClosed || !c.isSessionOpen) return null
        return c
    }

    fun isConnected(): Boolean = _state.value is ConnectionState.Connected

    fun currentConfigSummary(): String = activeConfig?.let { "${it.topology} ${it.host}:${it.port} ssid=${it.ssid}" } ?: "无"

    // region public connection API

    fun connectHotspot(host: String) {
        val h = host.trim()
        if (h.isBlank()) return
        startManualConnect(ActiveConfig(SettingsStore.TOPOLOGY_HOTSPOT, h, Ptp.DEFAULT_PORT))
    }

    fun connectAp(ssid: String, password: String) {
        val s = ssid.trim()
        if (s.isBlank()) return
        startManualConnect(ActiveConfig(SettingsStore.TOPOLOGY_AP, "", Ptp.DEFAULT_PORT, s, password))
    }

    private fun startManualConnect(cfg: ActiveConfig) {
        lastAttemptConfig = cfg
        activeConfig = cfg
        _pairing.value = SmartPairingState()
        log.i(TAG, "开始手动连接：topology=${cfg.topology} host='${cfg.host}' ssid='${cfg.ssid}'")
        connectJob?.cancel()
        reconnectJob?.cancel()
        connectJob = scope.launch {
            connectMutex.withLock {
                val old = activeClient
                activeClient = null
                runCatching { old?.close() }
                val outcome = doConnect(cfg, reconnectAttempt = 0)
                when (outcome) {
                    is ConnectOutcome.Failure -> {
                        log.e(TAG, "连接失败：${outcome.message}")
                        _state.value = ConnectionState.Failed(outcome.message, outcome.hint, cfg.host)
                        if (outcome.fatal) {
                            activeConfig = null
                            wifiBinder.releaseAp()
                        }
                    }
                    ConnectOutcome.Success -> Unit
                }
            }
        }
    }

    /** Retry the last attempted route without requiring the user to re-enter data. */
    fun retryLast() {
        val cfg = lastAttemptConfig ?: return
        startManualConnect(cfg)
    }

    /** Reconnect to the last successfully remembered route (hotspot mode only; AP needs re-join). */
    fun tryAutoConnect() {
        val s = settings.current
        if (_state.value !is ConnectionState.Disconnected) return
        if (s.lastTopology == SettingsStore.TOPOLOGY_HOTSPOT && s.lastHost.isNotBlank()) {
            scope.launch {
                if (NetworkUtils.portOpen(s.lastHost, s.lastPort, 700)) {
                    startManualConnect(ActiveConfig(SettingsStore.TOPOLOGY_HOTSPOT, s.lastHost, s.lastPort))
                }
            }
        }
    }

    fun disconnect() {
        log.i(TAG, "用户主动断开连接")
        connectJob?.cancel()
        reconnectJob?.cancel()
        reconnectJob = null
        wakeSignal?.complete(Unit)
        activeConfig = null
        val cfg = lastAttemptConfig
        val old = activeClient
        activeClient = null
        if (cfg != null && cfg.topology == SettingsStore.TOPOLOGY_HOTSPOT) {
            runCatching { old?.closeSession(); old?.close() }
        } else {
            runCatching { old?.close() }
        }
        wifiBinder.releaseAp()
        _deviceInfo.value = null
        _storageInfos.value = emptyList()
        _pairing.value = SmartPairingState()
        _state.value = ConnectionState.Disconnected
        runCatching { onDisconnected?.invoke() }
    }

    /**
     * Completes Nikon's smart-device pairing so the body leaves its "连接向导" screen
     * and keeps the network profile instead of dropping Wi-Fi when the wizard is closed.
     */
    fun pairCamera() {
        val client = activeClient
        if (client == null || client.isClosed || _state.value !is ConnectionState.Connected) {
            _pairing.value = SmartPairingState(error = true, message = "请先连接相机，再点“配对相机”")
            return
        }
        if (_pairing.value.running) return
        scope.launch { pairingMutex.withLock { runPairing(client, manual = true) } }
    }

    fun clearPairingState() {
        _pairing.value = SmartPairingState()
    }

    private fun maybeAutoPairSmartDevice(client: PtpIpClient, cameraKey: String) {
        if (!settings.current.autoPairSmartDevice) return
        if (settings.current.smartPairedCameraKey == cameraKey) return
        if (!autoPairAttempted.add(cameraKey)) return
        scope.launch {
            delay(700)
            pairingMutex.withLock {
                if (activeClient === client && !client.isClosed) runPairing(client, manual = false)
            }
        }
    }

    private fun runPairing(client: PtpIpClient, manual: Boolean) {
        if (activeClient !== client || client.isClosed) {
            _pairing.value = SmartPairingState(error = true, message = "相机连接已断开，配对没有执行")
            return
        }
        val key = _cameraKey.value ?: ""
        log.i(TAG, "开始相机配对（${if (manual) "手动" else "连接后自动"}）：0x9439 → 0x952B → 0x935A")
        _pairing.value = SmartPairingState(
            running = true,
            message = "正在向相机注册本机。若相机屏幕弹出确认，请在相机上按 OK（J 键）…",
        )
        try {
            val code = client.pairAsSmartDevice()
            if (key.isNotBlank()) settings.setSmartPairedCameraKey(key)
            val codeText = if (code.isBlank()) "" else "（配对码 $code）"
            log.i(TAG, "相机配对完成$codeText；相机应退出连接向导并保存网络")
            _pairing.value = SmartPairingState(
                done = true,
                code = code,
                message = "配对完成$codeText。相机已记住本机并保存网络；若相机退出了连接向导，之后可直接连接。",
            )
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            val msg = "${e.javaClass.simpleName}: ${e.message ?: "未知错误"}"
            log.e(TAG, "相机配对失败：$msg", e)
            _pairing.value = SmartPairingState(
                error = true,
                message = "配对失败：$msg。可确认相机停在连接向导后重试；不配对也能继续在当前向导页浏览和传图。",
            )
            // Socket timeout / broken stream leaves the PTP channel out of sync: reconnect cleanly.
            if (e !is PtpException) handleClientLost(client, e)
        }
    }

    /** Used when a command transaction fails but the event socket has not noticed EOF yet. */
    fun recoverFromCommandFailure(reason: String) {
        val c = activeClient ?: return
        if (_state.value !is ConnectionState.Connected) return
        handleClientLost(c, IOException(reason))
    }

    fun nudgeReconnect() {
        wakeSignal?.complete(Unit)
    }

    suspend fun scanHotspotHosts(): List<String> {
        log.i(TAG, "热点模式：扫描本机私有网段寻找相机 15740 端口")
        val s = settings.current
        val found = NetworkUtils.discoverHotspotHosts(s.lastHost.ifBlank { null }, Ptp.DEFAULT_PORT, timeoutMs = 450)
        log.i(TAG, "热点模式扫描结果：$found")
        return found
    }

    // endregion

    private fun stepTitles(): List<ConnectStep> = listOf(
        ConnectStep("手机网络已就绪"),
        ConnectStep("发现相机地址"),
        ConnectStep("15740 端口可达"),
        ConnectStep("PTP/IP 握手"),
        ConnectStep("打开 PTP 会话"),
        ConnectStep("读取相机与存储卡"),
    )

    private fun updateStep(steps: List<ConnectStep>, index: Int, state: StepState, detail: String): List<ConnectStep> =
        steps.mapIndexed { i, s -> if (i == index) s.copy(state = state, detail = detail) else s }

    private fun publishSteps(attempt: Int, steps: List<ConnectStep>, cfg: ActiveConfig?) {
        _state.value = if (attempt <= 0) {
            ConnectionState.Preparing(steps)
        } else {
            ConnectionState.Reconnecting(attempt, 0, lastReconnectReason, cfg?.host ?: "", steps)
        }
    }

    private suspend fun doConnect(cfg: ActiveConfig, reconnectAttempt: Int): ConnectOutcome {
        val callerContext = kotlinx.coroutines.currentCoroutineContext()
        var steps = stepTitles()
        var targetHost = cfg.host
        var workingConfig = cfg
        var client: PtpIpClient? = null
        try {
            publishSteps(reconnectAttempt, steps, workingConfig)
            callerContext.ensureActive()

            // Step 1: network ready.
            if (cfg.topology == SettingsStore.TOPOLOGY_AP) {
                if (reconnectAttempt > 0) {
                    if (!wifiBinder.isApBound()) {
                        throw StepFailure(
                            0,
                            "相机 Wi-Fi「${cfg.ssid}」连接已断开",
                            "下一步：回到连接页重新选择相机 Wi-Fi 并输入相机屏幕上的密码（出于安全考虑不保存密码）。",
                            fatal = true,
                        )
                    }
                    if (targetHost.isBlank()) targetHost = wifiBinder.boundGateway ?: "192.168.1.1"
                    steps = updateStep(steps, 0, StepState.OK, "仍连接相机 Wi-Fi「${cfg.ssid}」")
                } else {
                    steps = updateStep(steps, 0, StepState.RUNNING, "正在加入相机 Wi-Fi「${cfg.ssid}」…")
                    publishSteps(reconnectAttempt, steps, workingConfig)
                    callerContext.ensureActive()
                    val binding = wifiBinder.joinCameraAp(cfg.ssid, cfg.password)
                    targetHost = binding.gateway
                    workingConfig = cfg.copy(host = targetHost)
                    activeConfig = workingConfig
                    lastAttemptConfig = workingConfig
                    steps = updateStep(steps, 0, StepState.OK, "已加入相机 Wi-Fi「${cfg.ssid}」，相机网关 $targetHost")
                }
            } else {
                wifiBinder.acquireRadioLock()
                steps = updateStep(steps, 0, StepState.OK, "热点模式：本机 Wi-Fi 与热点网络已就绪")
            }
            publishSteps(reconnectAttempt, steps, workingConfig)
            callerContext.ensureActive()

            // Step 2: discover camera address.
            steps = updateStep(steps, 1, StepState.RUNNING, "正在确认相机地址…")
            publishSteps(reconnectAttempt, steps, workingConfig)
            if (targetHost.isBlank()) {
                throw StepFailure(1, "没有相机地址", "下一步：在连接页点击“扫描并连接”，或手动填写相机获取到的 IP。")
            }
            steps = updateStep(steps, 1, StepState.OK, "相机地址 $targetHost")
            publishSteps(reconnectAttempt, steps, workingConfig)
            callerContext.ensureActive()

            // Step 3: TCP port reachable. For hotspot reconnects, rediscover if DHCP gave a new IP.
            steps = updateStep(steps, 2, StepState.RUNNING, "正在探测 TCP ${workingConfig.port}…")
            publishSteps(reconnectAttempt, steps, workingConfig)
            var tcpStart = System.currentTimeMillis()
            var open = NetworkUtils.portOpen(targetHost, workingConfig.port, 2_500)
            if (!open && cfg.topology == SettingsStore.TOPOLOGY_HOTSPOT) {
                val found = NetworkUtils.discoverHotspotHosts(null, workingConfig.port, 380)
                if (found.isNotEmpty()) {
                    targetHost = found.first()
                    workingConfig = workingConfig.copy(host = targetHost)
                    activeConfig = workingConfig
                    lastAttemptConfig = workingConfig
                    open = true
                    tcpStart = System.currentTimeMillis()
                }
            }
            if (!open && cfg.topology == SettingsStore.TOPOLOGY_AP) {
                // Gateway hint from the system can be empty/incorrect on some phones: scan the joined subnet.
                steps = updateStep(steps, 2, StepState.RUNNING, "网关无响应，正在扫描已加入的相机局域网…")
                publishSteps(reconnectAttempt, steps, workingConfig)
                val found = NetworkUtils.discoverHotspotHosts(null, workingConfig.port, 380)
                if (found.isNotEmpty()) {
                    targetHost = found.first()
                    workingConfig = workingConfig.copy(host = targetHost)
                    activeConfig = workingConfig
                    lastAttemptConfig = workingConfig
                    open = true
                    tcpStart = System.currentTimeMillis()
                }
            }
            if (!open) {
                throw StepFailure(
                    2,
                    "无法连接到 ${workingConfig.host.ifBlank { targetHost }}:${workingConfig.port}（15740 端口不可达）",
                    "下一步：① 热点模式：确认相机已连上这台手机的热点，相机 Wi-Fi 菜单显示已连接；② 相机热点模式：确认手机已加入相机 Wi-Fi 且相机仍停留在“Wi-Fi 连接”等待界面；③ 关闭 VPN；④ 回到连接页扫描或切换另一种连接方式。",
                )
            }
            steps = updateStep(steps, 2, StepState.OK, "TCP $targetHost:${workingConfig.port} 可达（${System.currentTimeMillis() - tcpStart}ms）")
            publishSteps(reconnectAttempt, steps, workingConfig)
            callerContext.ensureActive()

            // Step 4: PTP/IP handshake (command + event channels).
            steps = updateStep(steps, 3, StepState.RUNNING, "正在发送 PTP/IP Init_Command 与 Init_Event…")
            publishSteps(reconnectAttempt, steps, workingConfig)
            val handshakeStart = System.currentTimeMillis()
            lateinit var newClient: PtpIpClient
            newClient = PtpIpClient(
                host = targetHost,
                port = workingConfig.port,
                friendlyName = "Z50II Connect",
                connectTimeoutMs = 5_000,
                readTimeoutMs = 12_000,
                onEvent = { event -> dispatchEvent(event) },
                onDisconnect = { error -> handleClientLost(newClient, error) },
            )
            client = newClient
            callerContext.ensureActive()
            val ack = try {
                log.i(TAG, "步骤4：开始 PTP/IP 握手 $targetHost:${workingConfig.port}")
                newClient.connect()
            } catch (e: PtpIpException) {
                throw StepFailure(
                    3,
                    "PTP/IP 握手被相机拒绝（${e.message}）",
                    "下一步：从最近任务彻底关闭 SnapBridge、尼康影速传等应用；在相机上取消之前的连接并重新进入 Wi-Fi 连接界面；重启相机 Wi-Fi 后再试。",
                )
            }
            log.i(TAG, "握手成功：${ack.cameraName} conn=${ack.connectionNumber} events=${newClient.eventsAvailable}")
            steps = updateStep(steps, 3, StepState.OK, "握手成功：${ack.cameraName}（${System.currentTimeMillis() - handshakeStart}ms）")
            publishSteps(reconnectAttempt, steps, workingConfig)
            callerContext.ensureActive()

            // Step 5: open session.
            steps = updateStep(steps, 4, StepState.RUNNING, "正在打开 PTP 会话…")
            publishSteps(reconnectAttempt, steps, workingConfig)
            try {
                newClient.openSession()
            } catch (e: PtpException) {
                log.e(TAG, "OpenSession 返回错误：${Ptp.responseName(e.code)} (${e.code})")
                val hint = if (e.code == Ptp.RESP_SESSION_ALREADY_OPEN || e.code == Ptp.RESP_DEVICE_BUSY) {
                    "下一步：相机会话正被其他应用占用。请彻底关闭 SnapBridge、尼康影速传；若仍失败，关闭再打开相机 Wi-Fi，必要时重启相机。"
                } else {
                    "下一步：相机可能正在切换模式或忙。等相机指示灯停止闪烁后重试；若持续失败请重启相机 Wi-Fi。"
                }
                throw StepFailure(4, "打开 PTP 会话失败（${Ptp.responseName(e.code)}）", hint)
            }
            log.i(TAG, "OpenSession 成功")
            steps = updateStep(steps, 4, StepState.OK, "PTP 会话已打开")
            publishSteps(reconnectAttempt, steps, workingConfig)
            callerContext.ensureActive()

            // Step 6: read camera + card info.
            steps = updateStep(steps, 5, StepState.RUNNING, "正在读取相机与存储卡信息…")
            publishSteps(reconnectAttempt, steps, workingConfig)
            val device = newClient.getDeviceInfo()
            log.i(TAG, "DeviceInfo：${device.manufacturer} ${device.model} fw=${device.deviceVersion} serial=${device.serialNumber} ops=${device.operationsSupported.size}")
            val standardIds = runCatching { newClient.getStorageIds() }.getOrDefault(emptyList())
            val nikonIds = if (device.supportsOperation(Ptp.OP_NIKON_STORAGE_IDS)) {
                runCatching { newClient.getNikonStorageIds() }.getOrDefault(emptyList())
            } else {
                emptyList()
            }
            val allIds = (nikonIds + standardIds).distinct()
            val infos = allIds.mapNotNull { sid -> runCatching { newClient.getStorageInfo(sid) }.getOrNull() }
            val cardIds = nikonIds.filter { id -> infos.firstOrNull { it.id == id }?.isSdram != true }
                .ifEmpty { infos.filter { it.isUsableCard && !it.isSdram }.map { it.id } }
                .distinct()
            if (cardIds.isEmpty()) {
                throw StepFailure(
                    5,
                    "没有找到可用的存储卡",
                    "下一步：确认相机里装有存储卡且已插好，等相机开机完成后再重试。",
                )
            }
            callerContext.ensureActive()
            val cameraName = "${device.manufacturer} ${device.model}".trim().ifBlank { "NIKON Z 50II" }
            val cameraKey = "z50ii-" + device.serialNumber.ifBlank { "default" }.replace(Regex("[^A-Za-z0-9_-]"), "_")
            val cardSummary = infos.filter { it.id in cardIds }.joinToString("；") { si ->
                "剩余 ${"%.1f".format(Locale.US, si.freeSpace / 1024.0 / 1024.0 / 1024.0)}GB / ${"%.1f".format(Locale.US, si.maxCapacity / 1024.0 / 1024.0 / 1024.0)}GB"
            }.ifBlank { "${cardIds.size} 张存储卡" }
            log.i(TAG, "存储：ids=$allIds cardIds=$cardIds $cardSummary")
            steps = updateStep(steps, 5, StepState.OK, "$cameraName · 固件 ${device.deviceVersion} · $cardSummary")
            callerContext.ensureActive()

            // Success: publish state atomically.
            val now = System.currentTimeMillis()
            activeClient = newClient
            activeConfig = workingConfig
            lastAttemptConfig = workingConfig
            _cameraKey.value = cameraKey
            _deviceInfo.value = device
            _storageInfos.value = infos
            db.cameraDao().upsert(
                CameraEntity(
                    cameraKey = cameraKey,
                    name = cameraName,
                    lastHost = targetHost,
                    lastPort = workingConfig.port,
                    lastTopology = workingConfig.topology,
                    lastConnectedAt = now,
                ),
            )
            settings.rememberSuccess(workingConfig.topology, targetHost, workingConfig.port, workingConfig.ssid)
            val connected = ConnectionState.Connected(
                cameraKey = cameraKey,
                cameraName = cameraName,
                host = targetHost,
                port = workingConfig.port,
                topology = workingConfig.topology,
                device = device,
                cardIds = cardIds,
                storageInfos = infos,
            )
            _state.value = connected
            log.i(TAG, "连接成功：$cameraName key=$cameraKey host=$targetHost topology=${workingConfig.topology} cards=$cardIds")
            log.i(TAG, "步骤完成：${steps.joinToString(" | ") { "${it.title}=${it.state}" }}")
            maybeAutoPairSmartDevice(newClient, cameraKey)
            onConnected?.let { callback -> runCatching { callback(connected) } }
            return ConnectOutcome.Success
        } catch (e: CancellationException) {
            runCatching { client?.close() }
            throw e
        } catch (e: StepFailure) {
            val detail = "${e.message}。${e.hint}"
            val failedSteps = updateStep(steps, e.index, StepState.FAILED, detail)
            log.e(TAG, "连接步骤 ${e.index + 1} 失败：${e.message}")
            client?.let { c ->
                if (c !== activeClient) runCatching { c.close() }
            }
            // For reconnect loops the caller renders the failure; leave a readable last state.
            if (reconnectAttempt > 0) publishSteps(reconnectAttempt, failedSteps, workingConfig)
            return ConnectOutcome.Failure(e.message, e.hint, e.fatal)
        } catch (e: Throwable) {
            val msg = "${e.javaClass.simpleName}: ${e.message ?: "未知错误"}"
            log.e(TAG, "连接异常", e)
            client?.let { c -> if (c !== activeClient) runCatching { c.close() } }
            return ConnectOutcome.Failure(
                "连接中断：$msg",
                "下一步：确认相机仍处于 Wi-Fi 连接界面且电量充足，关闭 VPN 与其它相机应用后重试。",
            )
        }
    }

    private fun dispatchEvent(event: PtpEvent) {
        scope.launch {
            _events.emit(event)
        }
    }

    private fun handleClientLost(lost: PtpIpClient, error: Throwable?) {
        // Called from the PTP event reader thread or a socket failure; treat as unexpected loss.
        synchronized(this) {
            if (activeClient !== lost) return
            activeClient = null
        }
        runCatching { lost.close() }
        val cfg = activeConfig
        val reason = error?.message ?: "相机连接已断开"
        log.w(TAG, "连接意外中断：$reason")
        if (cfg == null) {
            _state.value = ConnectionState.Disconnected
            return
        }
        lastReconnectReason = reason
        runCatching { onDisconnected?.invoke() }
        scope.launch { startReconnectLoop(cfg, reason) }
    }

    private fun handleApLinkLost() {
        if (_state.value !is ConnectionState.Connected && activeClient == null) return
        val cfg = activeConfig ?: return
        val old = activeClient
        activeClient = null
        runCatching { old?.close() }
        lastReconnectReason = "相机 Wi-Fi 连接已断开"
        runCatching { onDisconnected?.invoke() }
        scope.launch { startReconnectLoop(cfg, "相机 Wi-Fi 连接已断开") }
    }

    private suspend fun startReconnectLoop(cfg: ActiveConfig, initialReason: String) {
        reconnectJob?.cancel()
        var attempt = 1
        var reason = initialReason
        reconnectJob = scope.launch {
            while (isActive) {
                if (!settings.current.autoReconnect) {
                    log.i(TAG, "自动重连已关闭，停止重连")
                    _state.value = ConnectionState.Failed("连接已断开", "下一步：点击“重新连接”或回到连接页重新连接相机。", cfg.host)
                    break
                }
                val delayMs = if (attempt == 1) 1_000L else backoff(attempt)
                lastReconnectReason = reason
                _state.value = ConnectionState.Reconnecting(attempt, delayMs, reason, cfg.host)
                val signal = CompletableDeferred<Unit>()
                wakeSignal = signal
                withTimeoutOrNull(delayMs) { signal.await() }
                wakeSignal = null
                if (!isActive) break
                val outcome = try {
                    connectMutex.withLock { doConnect(cfg, reconnectAttempt = attempt) }
                } catch (e: CancellationException) {
                    throw e
                }
                when (outcome) {
                    ConnectOutcome.Success -> {
                        log.i(TAG, "自动重连成功（第 $attempt 次尝试）")
                        break
                    }
                    is ConnectOutcome.Failure -> {
                        reason = outcome.message
                        if (outcome.fatal) {
                            activeConfig = null
                            _state.value = ConnectionState.Failed(outcome.message, outcome.hint, cfg.host)
                            break
                        }
                        attempt++
                        log.w(TAG, "自动重连第 ${attempt - 1} 次尝试失败：${outcome.message}")
                    }
                }
            }
        }
    }

    private fun backoff(attempt: Int): Long = when {
        attempt <= 2 -> 2_000L
        attempt == 3 -> 4_000L
        attempt == 4 -> 8_000L
        else -> 15_000L
    }

    companion object {
        private const val TAG = "Connection"
    }
}