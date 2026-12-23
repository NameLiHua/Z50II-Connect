package com.z50iiconnect.app.transfer

import com.z50iiconnect.app.data.AppDatabase
import com.z50iiconnect.app.data.DiagnosticLog
import com.z50iiconnect.app.data.LiveSeenEntity
import com.z50iiconnect.app.data.ObjectKeys
import com.z50iiconnect.app.data.SettingsStore
import com.z50iiconnect.app.data.makeSkeleton
import com.z50iiconnect.app.ptp.ConnectionManager
import com.z50iiconnect.app.ptp.ConnectionState
import com.z50iiconnect.app.ptp.PtpScheduler
import com.z50iiconnect.ptp.Ptp
import com.z50iiconnect.ptp.PtpDatasets
import com.z50iiconnect.ptp.PtpException
import com.z50iiconnect.ptp.logic.LogicalFingerprint
import com.z50iiconnect.ptp.logic.MediaKinds
import com.z50iiconnect.ptp.logic.ObjectKind
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.filterIsInstance
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.concurrent.ConcurrentHashMap

data class LiveState(
    val active: Boolean = false,
    val paused: Boolean = false,
    val baselineCount: Int = 0,
    val detected: Int = 0,
    val lastDetectedName: String = "",
    val lastMessage: String = "",
)

/**
 * "即拍即传": once enabled, all handles currently on the card become the baseline (LiveSeen rows).
 * New handles are discovered from three independent sources: the event socket (0x4002/0xC101/0x400D),
 * Nikon's 0x90C7 event queue polling, and a periodic handles-diff fallback. Both photos (subject to
 * the photo format filter) and videos are queued immediately with highest priority.
 */
class LiveCaptureEngine(
    private val db: AppDatabase,
    private val connection: ConnectionManager,
    private val scheduler: PtpScheduler,
    private val transferManager: TransferManager,
    private val settings: SettingsStore,
    private val log: DiagnosticLog,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val baselineMutex = Mutex()
    private val inFlightHandles = ConcurrentHashMap.newKeySet<Int>()
    private var engineJob: Job? = null
    private var baselineGate: CompletableDeferred<Unit> = CompletableDeferred()

    private val _state = MutableStateFlow(LiveState())
    val state: StateFlow<LiveState> = _state.asStateFlow()

    /** User pressed the switch ON: rebuild baseline from whatever is on the camera right now. */
    fun enable() {
        settings.setLiveModeEnabled(true)
        startEngine(freshBaseline = true)
    }

    /** Called after process/service restart: keep persisted LiveSeen baseline so photos taken meanwhile are not lost. */
    fun resumeIfEnabled() {
        if (!settings.current.liveModeEnabled) return
        if (_state.value.active && engineJob?.isActive == true) return
        startEngine(freshBaseline = false)
    }

    fun disable() {
        settings.setLiveModeEnabled(false)
        engineJob?.cancel()
        engineJob = null
        baselineGate = CompletableDeferred()
        val cur = _state.value
        _state.value = LiveState(active = false, baselineCount = cur.baselineCount, detected = cur.detected, lastMessage = "即拍即传已关闭")
        log.i(TAG, "即拍即传已关闭（累计发现 ${cur.detected} 张新照片）")
    }

    private fun startEngine(freshBaseline: Boolean) {
        engineJob?.cancel()
        val gate = CompletableDeferred<Unit>()
        baselineGate = gate
        _state.value = LiveState(active = true, baselineCount = 0, detected = 0, lastMessage = "准备即拍即传，读取相机现有照片作为基线…")
        log.i(TAG, "启动即拍即传 freshBaseline=$freshBaseline")
        engineJob = scope.launch {
            coroutineScope {
                launch { baselineLoop(gate, freshBaseline) }
                launch { pollLoop(gate) }
                launch { eventLoop(gate) }
            }
        }
    }

    private suspend fun baselineLoop(gate: CompletableDeferred<Unit>, fresh: Boolean) {
        while (gate.isActive && currentCoroutineContext().isActive) {
            val st = connection.state.filterIsInstance<ConnectionState.Connected>().first()
            try {
                baselineMutex.withLock {
                    val existingAny = st.cardIds.any { db.liveSeenDao().handles(st.cameraKey, it).isNotEmpty() }
                    if (fresh || !existingAny) {
                        if (fresh) db.liveSeenDao().clear(st.cameraKey)
                        val now = System.currentTimeMillis()
                        var count = 0
                        for (card in st.cardIds) {
                            val handles = scheduler.submit(PtpScheduler.PRIORITY_LIVE_POLL) { c -> c.getObjectHandles(card, 0, 0) }.await()
                            handles.chunked(500).forEach { chunk ->
                                db.liveSeenDao().insertAll(chunk.map { LiveSeenEntity(st.cameraKey, card, it, now) })
                            }
                            count += handles.size
                        }
                        _state.update {
                            it.copy(
                                active = true,
                                paused = false,
                                baselineCount = count,
                                lastMessage = "监听中：现有 $count 个对象已设为基线，新拍的照片会自动传入",
                            )
                        }
                        log.i(TAG, "即拍即传基线完成：$count 个对象（fresh=$fresh）")
                    } else {
                        _state.update {
                            it.copy(active = true, paused = false, lastMessage = "监听中：已恢复上次基线，继续检查相机新照片")
                        }
                        log.i(TAG, "即拍即传恢复既有基线（未重建）")
                    }
                    gate.complete(Unit)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                log.w(TAG, "初始化即拍即传基线失败，准备重试：${e.message}")
                _state.update { it.copy(paused = true, lastMessage = "读取相机现有照片失败，等待重连后重试：${e.message}") }
                delay(1_500)
            }
        }
    }

    private suspend fun pollLoop(gate: CompletableDeferred<Unit>) {
        baselineGate.await()
        while (currentCoroutineContext().isActive) {
            val connected = connection.state.value as? ConnectionState.Connected
            if (connected == null) {
                _state.update { it.copy(paused = true, lastMessage = "连接中断，等待自动重连后继续即拍即传…") }
                val st = connection.state.filterIsInstance<ConnectionState.Connected>().first()
                _state.update { it.copy(paused = false, lastMessage = "相机已重连，继续即拍即传监听") }
                continue
            }
            try {
                val device = connection.deviceInfo.value
                if (device?.supportsOperation(Ptp.OP_NIKON_GET_EVENT) == true) {
                    val queued = scheduler.submit(PtpScheduler.PRIORITY_LIVE_POLL) { c -> c.getNikonEventQueue() }.await()
                    for (ev in queued) {
                        if (isAddedEvent(ev.code)) {
                            val handle = ev.params.firstOrNull()?.toInt() ?: continue
                            processCandidate(connected, handle, null)
                        }
                    }
                }
                for (card in connected.cardIds) {
                    val handles = scheduler.submit(PtpScheduler.PRIORITY_LIVE_POLL) { c -> c.getObjectHandles(card, 0, 0) }.await()
                    val seen = db.liveSeenDao().handles(connected.cameraKey, card).toHashSet()
                    val fresh = handles.filter { it !in seen }.sorted()
                    for (h in fresh) {
                        if (!currentCoroutineContext().isActive) break
                        processCandidate(connected, h, card)
                    }
                }
                delay(2_200)
            } catch (e: CancellationException) {
                throw e
            } catch (e: PtpException) {
                log.w(TAG, "即拍即传轮询 PTP 错误：${Ptp.responseName(e.code)}")
                delay(1_500)
            } catch (e: Throwable) {
                log.w(TAG, "即拍即传轮询失败：${e.message}")
                if (connection.currentClient() != null) connection.recoverFromCommandFailure(e.message ?: "即拍即传轮询失败")
                _state.update { it.copy(paused = true, lastMessage = "等待相机重连后继续监听…") }
                val st = connection.state.filterIsInstance<ConnectionState.Connected>().first()
                _state.update { it.copy(paused = false, lastMessage = "相机已重连，继续即拍即传监听") }
            }
        }
    }

    private suspend fun eventLoop(gate: CompletableDeferred<Unit>) {
        connection.events.collect { ev ->
            if (!gate.isCompleted || !isAddedEvent(ev.code)) return@collect
            val handle = ev.params.firstOrNull()?.toInt() ?: return@collect
            val st = connection.state.value as? ConnectionState.Connected ?: return@collect
            scope.launch { processCandidate(st, handle, null) }
        }
    }

    private fun isAddedEvent(code: Int): Boolean =
        code == Ptp.EVENT_OBJECT_ADDED || code == Ptp.EVENT_OBJECT_ADDED_IN_SDRAM || code == Ptp.EVENT_NIKON_OBJECT_ADDED_VARIANT

    private suspend fun processCandidate(st: ConnectionState.Connected, handle: Int, storageHint: Long?) {
        if (!inFlightHandles.add(handle)) return
        try {
            val cameraKey = st.cameraKey
            val info = scheduler.submit(PtpScheduler.PRIORITY_LIVE_POLL) { c -> c.getObjectInfo(handle) }.await()
            val storageId = info.storageId.takeIf { it != 0L } ?: storageHint ?: st.cardIds.firstOrNull() ?: return
            val seen = db.liveSeenDao().handles(cameraKey, storageId)
            if (handle in seen) return
            val now = System.currentTimeMillis()
            db.objectDao().insertSkeletons(listOf(makeSkeleton(cameraKey, storageId, handle, now)))
            val ext = MediaKinds.extensionOf(info.filename, info.format)
            val kind = MediaKinds.kindOf(ext, info.format)
            val fp = LogicalFingerprint.of(info.filename, info.compressedSize)
            db.objectDao().updateInfo(
                cameraKey, storageId, handle, info.filename, ext, info.format, kind.name,
                info.compressedSize, info.imagePixWidth.toInt(), info.imagePixHeight.toInt(),
                info.protectionStatus, PtpDatasets.parseCaptureTimeMs(info.captureDate),
                info.captureDate, info.thumbCompressedSize, fp, now,
            )
            val obj = db.objectDao().find(cameraKey, storageId, handle) ?: return
            // Mark seen before enqueue so event/queue/diff sources never process the same handle twice.
            db.liveSeenDao().insertAll(listOf(LiveSeenEntity(cameraKey, storageId, handle, now)))
            val isVideo = obj.kindEnum == ObjectKind.VIDEO
            val label = if (isVideo) "新视频" else "新照片"
            _state.update {
                it.copy(
                    active = true,
                    detected = it.detected + 1,
                    lastDetectedName = obj.filename,
                    lastMessage = "发现${if (isVideo) "新视频" else "新照片"}：${obj.filename}（${obj.size / 1024}KB）",
                )
            }
            log.i(TAG, "即拍即传发现新对象 handle=$handle ${obj.filename} kind=${obj.kind} size=${obj.size}")
            transferManager.watchNewObject(obj)
            when {
                obj.kindEnum == ObjectKind.VIDEO -> {
                    val r = transferManager.enqueue(listOf(obj), ObjectKeys.MODE_LIVE)
                    _state.update { it.copy(lastMessage = if (r.added > 0) "$label ${obj.filename} 已自动入队" else "$label ${obj.filename} 已存在，跳过") }
                }
                obj.kindEnum == ObjectKind.IMAGE && settings.current.transferFormat.accepts(ObjectKind.IMAGE, obj.ext) -> {
                    val r = transferManager.enqueue(listOf(obj), ObjectKeys.MODE_LIVE)
                    _state.update { it.copy(lastMessage = if (r.added > 0) "$label ${obj.filename} 已自动入队" else "$label ${obj.filename} 已存在，跳过") }
                }
                obj.kindEnum == ObjectKind.IMAGE -> {
                    _state.update { it.copy(lastMessage = "$label ${obj.filename} 不符合当前照片格式，未自动传输") }
                }
                else -> Unit
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: PtpException) {
            log.w(TAG, "即拍即传处理 handle=$handle 失败：${Ptp.responseName(e.code)}")
        } catch (e: Throwable) {
            log.w(TAG, "即拍即传处理 handle=$handle 异常：${e.message}")
        } finally {
            inFlightHandles.remove(handle)
        }
    }

    companion object {
        private const val TAG = "Live"
    }
}