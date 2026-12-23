package com.z50iiconnect.app.ptp

import com.z50iiconnect.app.data.AppDatabase
import com.z50iiconnect.app.data.DiagnosticLog
import com.z50iiconnect.app.data.makeSkeleton
import com.z50iiconnect.ptp.Ptp
import com.z50iiconnect.ptp.PtpDatasets
import com.z50iiconnect.ptp.PtpException
import com.z50iiconnect.ptp.logic.LogicalFingerprint
import com.z50iiconnect.ptp.logic.MediaKinds
import com.z50iiconnect.ptp.logic.ObjectKind
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class IndexSyncState(
    val syncing: Boolean = false,
    val cardsTotal: Int = 0,
    val cardsDone: Int = 0,
    val loadingInfo: Boolean = false,
    val loadedCount: Int = 0,
    val totalToLoad: Int = 0,
    val lastMessage: String = "尚未读取相机索引",
)

/**
 * Incremental, crash-safe camera indexer.
 *
 * 1. Handle enumeration is a cheap PTP call; missing handles become lightweight skeleton rows
 *    immediately, so the grid has the right count/order on the very first frame after connecting.
 * 2. ObjectInfo + fingerprints are filled in the background at the lowest scheduler priority,
 *    newest handles first, and every row is persisted so a process death or reconnect resumes
 *    with zero rework for already-indexed items.
 */
class IndexRepository(
    private val db: AppDatabase,
    private val connection: ConnectionManager,
    private val scheduler: PtpScheduler,
    private val log: DiagnosticLog,
    private val onNewHandle: ((cameraKey: String, storageId: Long, handle: Int) -> Unit)? = null,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val refreshTick = MutableStateFlow(0)
    private val _state = MutableStateFlow(IndexSyncState())
    val state: StateFlow<IndexSyncState> = _state.asStateFlow()

    init {
        scope.launch {
            combine(connection.state, refreshTick) { st, _ -> st }.collectLatest { st ->
                if (st is ConnectionState.Connected) runSync(st) else _state.update {
                    it.copy(syncing = false, loadingInfo = false, lastMessage = "等待连接相机")
                }
            }
        }
    }

    fun refresh() {
        log.i(TAG, "手动刷新相机索引")
        refreshTick.update { it + 1 }
    }

    private suspend fun runSync(st: ConnectionState.Connected) {
        val cameraKey = st.cameraKey
        val dao = db.objectDao()
        val started = System.currentTimeMillis()
        _state.value = IndexSyncState(syncing = true, cardsTotal = st.cardIds.size, lastMessage = "正在读取存储卡句柄…")
        var totalHandles = 0
        for ((cardIndex, cardId) in st.cardIds.withIndex()) {
            val handles = try {
                scheduler.submit(PtpScheduler.PRIORITY_INDEX) { client -> client.getObjectHandles(cardId, 0, 0) }.await()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                log.e(TAG, "读取句柄失败 card=0x${cardId.toString(16)}", e)
                _state.update { it.copy(cardsDone = cardIndex + 1, lastMessage = "读取存储卡 0x${cardId.toString(16)} 失败：${e.message}") }
                continue
            }
            val now = System.currentTimeMillis()
            val existing = dao.getHandles(cameraKey, cardId).toHashSet()
            val present = handles.toHashSet()
            val newOnes = handles.filter { it !in existing }
            newOnes.chunked(500).forEach { chunk ->
                dao.insertSkeletons(chunk.map { makeSkeleton(cameraKey, cardId, it, now) })
            }
            // Skip initial bulk imports; only incremental additions are "newly introduced" and watched.
            if (existing.isNotEmpty()) {
                newOnes.forEach { onNewHandle?.invoke(cameraKey, cardId, it) }
            }
            val removed = existing.filter { it !in present }
            removed.chunked(500).forEach { chunk ->
                dao.deleteHandles(cameraKey, cardId, chunk)
            }
            totalHandles += handles.size
            log.i(TAG, "卡 0x${cardId.toString(16)}：句柄 ${handles.size}，新增 $newOnes，移除 $removed")
            _state.update {
                it.copy(
                    syncing = true,
                    cardsDone = cardIndex + 1,
                    totalToLoad = totalHandles,
                    lastMessage = "已读取存储卡 ${cardIndex + 1}/${st.cardIds.size}（${handles.size} 个对象）",
                )
            }
        }

        val refs = dao.getUnloadedRefs(cameraKey)
        _state.update {
            it.copy(
                loadingInfo = true,
                totalToLoad = refs.size,
                loadedCount = 0,
                lastMessage = if (refs.isEmpty()) "索引已是新的" else "后台读取照片信息 0/${refs.size}",
            )
        }
        var loaded = 0
        var failed = 0
        for (ref in refs) {
            try {
                val info = scheduler.submit(PtpScheduler.PRIORITY_INDEX) { client -> client.getObjectInfo(ref.handle) }.await()
                val ext = MediaKinds.extensionOf(info.filename, info.format)
                val kind = MediaKinds.kindOf(ext, info.format)
                val fp = LogicalFingerprint.of(info.filename, info.compressedSize)
                dao.updateInfo(
                    cameraKey = cameraKey,
                    storageId = ref.storageId,
                    handle = ref.handle,
                    filename = info.filename,
                    ext = ext,
                    format = info.format,
                    kind = kind.name,
                    size = info.compressedSize,
                    width = info.imagePixWidth.toInt(),
                    height = info.imagePixHeight.toInt(),
                    protection = info.protectionStatus,
                    captureTimeMs = PtpDatasets.parseCaptureTimeMs(info.captureDate),
                    captureDate = info.captureDate,
                    thumbSize = info.thumbCompressedSize,
                    fingerprint = fp,
                    now = System.currentTimeMillis(),
                )
                loaded++
                if (loaded % 3 == 0 || loaded == refs.size) {
                    _state.update {
                        it.copy(loadedCount = loaded, lastMessage = "后台读取照片信息 $loaded/${refs.size}")
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: PtpException) {
                failed++
                if (e.code == Ptp.RESP_INVALID_OBJECT_HANDLE) {
                    runCatching { dao.deleteHandles(cameraKey, ref.storageId, listOf(ref.handle)) }
                }
                if (failed <= 3) log.w(TAG, "GetObjectInfo 失败 handle=${ref.handle}: ${Ptp.responseName(e.code)}")
            } catch (e: Throwable) {
                log.w(TAG, "后台信息读取被中断：${e.message}")
                _state.update {
                    it.copy(
                        syncing = false,
                        loadingInfo = false,
                        lastMessage = "连接中断，重连后自动继续读取索引（已读取 $loaded 项）",
                    )
                }
                return
            }
        }
        val elapsed = System.currentTimeMillis() - started
        _state.update {
            IndexSyncState(
                syncing = false,
                cardsTotal = st.cardIds.size,
                cardsDone = st.cardIds.size,
                loadingInfo = false,
                loadedCount = loaded,
                totalToLoad = refs.size,
                lastMessage = if (failed > 0) "索引完成：${totalHandles} 个对象，读取信息 $loaded 项，失败 $failed 项（${elapsed}ms）"
                else "索引完成：${totalHandles} 个对象，读取信息 $loaded 项（${elapsed}ms）",
            )
        }
        log.i(TAG, "索引同步完成 total=$totalHandles loaded=$loaded failed=$failed elapsed=${elapsed}ms")
    }

    companion object {
        private const val TAG = "Index"
    }
}