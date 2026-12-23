package com.z50iiconnect.app.transfer

import android.content.Context
import android.os.StatFs
import androidx.room.withTransaction
import com.z50iiconnect.app.BuildConfig
import com.z50iiconnect.app.data.AppDatabase
import com.z50iiconnect.app.data.CameraObjectEntity
import com.z50iiconnect.app.data.DiagnosticLog
import com.z50iiconnect.app.data.ImportLedgerEntity
import com.z50iiconnect.app.data.LockedBaselineEntity
import com.z50iiconnect.app.data.LockedCardStateEntity
import com.z50iiconnect.app.data.ObjectKeys
import com.z50iiconnect.app.data.SettingsStore
import com.z50iiconnect.app.data.TaskStatus
import com.z50iiconnect.app.data.ThumbCache
import com.z50iiconnect.app.data.TransferTaskEntity
import com.z50iiconnect.app.data.makeSkeleton
import com.z50iiconnect.app.ptp.ConnectionManager
import com.z50iiconnect.app.ptp.ConnectionState
import com.z50iiconnect.app.ptp.PtpScheduler
import com.z50iiconnect.ptp.Ptp
import com.z50iiconnect.ptp.PtpDatasets
import com.z50iiconnect.ptp.PtpException
import com.z50iiconnect.ptp.logic.ChunkPolicy
import com.z50iiconnect.ptp.logic.LockedPlan
import com.z50iiconnect.ptp.logic.LockedPlanner
import com.z50iiconnect.ptp.logic.LogicalFingerprint
import com.z50iiconnect.ptp.logic.MediaKinds
import com.z50iiconnect.ptp.logic.MediaValidator
import com.z50iiconnect.ptp.logic.NefEmbeddedJpeg
import com.z50iiconnect.ptp.logic.ObjectKind
import com.z50iiconnect.ptp.logic.RetryPolicy
import com.z50iiconnect.ptp.logic.Sha256
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.filterIsInstance
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.OutputStream
import java.io.RandomAccessFile
import java.util.concurrent.ConcurrentHashMap

data class EnqueueResult(val added: Int, val skipped: Int, val message: String)

data class TransferRuntimeState(
    val running: Boolean = false,
    val waitingForCamera: Boolean = false,
    val activeTaskId: Long? = null,
    val activeName: String = "",
    val activeProgress: Float = 0f,
    val activeMode: String = "",
    val message: String = "",
    val paused: Boolean = false,
    val speedBytesPerSec: Long = 0L,
    val etaSeconds: Long = -1L,
)

data class TransferSummary(
    val runtime: TransferRuntimeState = TransferRuntimeState(),
    val pending: Int = 0,
    val failed: Int = 0,
    val completed: Int = 0,
)

data class LockedScanState(
    val scanning: Boolean = false,
    val scanned: Int = 0,
    val total: Int = 0,
    val phase: String = "",
    val lastResult: String = "",
    val error: String? = null,
)

/**
 * Durable transfer engine for photos (V1/V2) and videos (V2.5+).
 *
 * One worker takes the highest-priority runnable task and submits one GetPartialObject chunk at a
 * time to the priority scheduler. After every chunk the committed offset, adaptive chunk size and
 * attempt count are persisted; a network drop truncates/continues from that offset after the
 * connection supervisor reconnects. A file that keeps failing is isolated as FAILED while the rest
 * of the queue continues.
 */
class TransferManager(
    private val context: Context,
    private val db: AppDatabase,
    private val connection: ConnectionManager,
    private val scheduler: PtpScheduler,
    private val settings: SettingsStore,
    private val log: DiagnosticLog,
    private val thumbCache: ThumbCache,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val workerLock = Any()
    private var workerJob: Job? = null
    private val scanMutex = Mutex()
    private val lockCheckJobs = ConcurrentHashMap<Int, Job>()
    private val busyDeleteRounds = ConcurrentHashMap<Long, Int>()
    private val deleteDrainLock = Any()
    private var deleteDrainJob: Job? = null

    private val _runtime = MutableStateFlow(TransferRuntimeState())
    val runtime: StateFlow<TransferRuntimeState> = _runtime.asStateFlow()

    private val _lockedState = MutableStateFlow(LockedScanState())
    val lockedState: StateFlow<LockedScanState> = _lockedState.asStateFlow()

    /** Set by AppGraph so any automatic enqueue (live/locked) promotes the app to a foreground service. */
    var requestForegroundService: (() -> Unit)? = null

    private val partsDir: File by lazy {
        File(context.getExternalFilesDir(null) ?: context.filesDir, "transfer_parts").apply { mkdirs() }
    }

    private val lockedIncludeVideos: Boolean
        get() = BuildConfig.STAGE == 25 || BuildConfig.STAGE == 3

    @Volatile
    private var lockedPageVisible: Boolean = false
    private var lockedRotateCursor: Int = 0
    private data class WatchTarget(val cameraKey: String, val storageId: Long, val handle: Int)
    private val watchTargets = ConcurrentHashMap<WatchTarget, Long>()
    private var watchRotateCursor: Int = 0

    /** Newly introduced objects whose protection bit should be refreshed while connected. */
    fun watchNewHandle(cameraKey: String, storageId: Long, handle: Int) {
        if (cameraKey.isBlank()) return
        watchTargets[WatchTarget(cameraKey, storageId, handle)] = System.currentTimeMillis()
    }

    fun watchNewObject(obj: CameraObjectEntity) {
        watchNewHandle(obj.cameraKey, obj.storageId, obj.handle)
    }

    fun setLockedPageVisible(visible: Boolean) {
        val becameVisible = visible && !lockedPageVisible
        lockedPageVisible = visible
        if (becameVisible) {
            // Opening the page should not wait for the next poll tick: check new handles and the
            // newest cached rows immediately, because photos shot a moment ago are often locked
            // in-camera after they were first cached as unprotected.
            lockedRotateCursor = 0
            scope.launch {
                if (connection.state.value !is ConnectionState.Connected) return@launch
                if (_runtime.value.running || _lockedState.value.scanning) return@launch
                runCatching { scanMutex.withLock { pollLockedChanges() } }
            }
        }
    }

    init {
        scope.launch {
            connection.state.collect { st ->
                if (st is ConnectionState.Connected) {
                    val dao = db.transferDao()
                    val wasPaused = settings.current.queuePaused
                    if (!wasPaused) {
                        dao.resetInterruptedToQueued(System.currentTimeMillis())
                        if (dao.countPending() > 0) {
                            _runtime.update { it.copy(waitingForCamera = false, message = "相机已连接，准备继续队列") }
                            ensureWorker()
                        }
                    } else {
                        _runtime.update { it.copy(paused = true, running = false, waitingForCamera = false, message = "队列已暂停（已落盘进度保留）") }
                    }
                    scope.launch { drainPendingCameraDeletes() }
                    // Reconnect fallback: event delivery can be missed while the link is down, so if the
                    // user had locked-watch enabled, re-scan once after the link stabilises.
                    if (settings.current.lockedWatchEnabled) {
                        scope.launch {
                            delay(1200)
                            if (connection.state.value is ConnectionState.Connected &&
                                settings.current.lockedWatchEnabled &&
                                !_lockedState.value.scanning
                            ) {
                                startLockedScan(forceFullScan = true)
                            }
                        }
                    }
                }
            }
        }
        scope.launch {
            connection.events.collect { ev ->
                if (ev.code == Ptp.EVENT_OBJECT_INFO_CHANGED) {
                    val handle = ev.params.firstOrNull()?.toInt() ?: return@collect
                    scheduleLockedHandleCheck(handle)
                }
            }
        }
        // Background refresh for the Locked page: cameras often do not push 0x4007 reliably, and
        // newly shot handles do not exist in the local index until we notice them. Poll cheaply
        // while the page is visible (or locked watch is on), checking only new handles plus a small
        // rotating slice of existing rows, so the page updates without a full scan.
        scope.launch {
            while (isActive) {
                delay(if (lockedPageVisible || watchTargets.isNotEmpty()) 1_500L else 3_500L)
                if (!lockedPageVisible && !settings.current.lockedWatchEnabled && watchTargets.isEmpty()) continue
                if (connection.state.value !is ConnectionState.Connected) continue
                if (_runtime.value.running || _lockedState.value.scanning) continue
                runCatching { scanMutex.withLock { pollLockedChanges() } }
            }
        }
    }

    fun summaryFlow() = combine(_runtime, db.transferDao().observeRecent()) { rt, tasks ->
        TransferSummary(
            runtime = rt,
            pending = tasks.count { it.status in TaskStatus.IN_PROGRESS },
            failed = tasks.count { it.status == TaskStatus.FAILED },
            completed = tasks.count { it.status == TaskStatus.COMPLETED },
        )
    }

    fun requestServiceIfNeeded() {
        runCatching { requestForegroundService?.invoke() }
        log.i(TAG, "前台传输服务已请求")
    }

    fun resumePending() {
        scope.launch {
            val dao = db.transferDao()
            dao.resetInterruptedToQueued(System.currentTimeMillis())
            val pending = dao.countPending()
            if (pending == 0) return@launch
            if (connection.currentClient() != null) {
                ensureWorker()
            } else {
                _runtime.update { it.copy(waitingForCamera = true, running = false, message = "有 $pending 项待续传，等待相机连接") }
            }
            log.i(TAG, "发现 $pending 项待续传任务，已恢复队列")
        }
    }

    fun setQueuePaused(paused: Boolean) {
        settings.setQueuePaused(paused)
        if (paused) {
            _runtime.update {
                it.copy(
                    paused = true,
                    speedBytesPerSec = 0L,
                    etaSeconds = -1L,
                    message = "队列已暂停（已落盘进度保留）",
                )
            }
            log.i(TAG, "用户暂停传输队列")
        } else {
            _runtime.update {
                it.copy(paused = false, waitingForCamera = false, message = "继续传输队列")
            }
            log.i(TAG, "用户继续传输队列")
            scope.launch {
                val pending = db.transferDao().countPending()
                if (pending > 0) {
                    if (connection.currentClient() != null) ensureWorker()
                    else _runtime.update { it.copy(waitingForCamera = true, running = false, message = "有 $pending 项待续传，等待相机连接") }
                }
            }
        }
    }

    fun ensureWorker() {
        if (settings.current.queuePaused) {
            _runtime.update { it.copy(running = false, paused = true, message = "队列已暂停（已落盘进度保留）") }
            return
        }
        synchronized(workerLock) {
            if (workerJob?.isActive == true) return
            workerJob = scope.launch { runWorker() }
        }
    }

    suspend fun enqueue(objects: List<CameraObjectEntity>, mode: String): EnqueueResult {
        if (objects.isEmpty()) return EnqueueResult(0, 0, "没有可传输的对象")
        val st = connection.state.value as? ConnectionState.Connected
        val cameraKey = st?.cameraKey ?: objects.firstOrNull()?.cameraKey
        if (cameraKey.isNullOrBlank()) return EnqueueResult(0, 0, "没有相机信息，请先连接相机")
        val dao = db.transferDao()
        val ledger = db.ledgerDao().fingerprints(cameraKey).toMutableSet()
        val activeFps = dao.activeOrDoneFingerprints(cameraKey).toMutableSet()
        val now = System.currentTimeMillis()
        var added = 0
        var skipped = 0
        for (obj in objects) {
            if (!obj.infoLoaded || obj.size <= 0 || obj.fingerprint.isBlank()) {
                skipped++
                continue
            }
            if (obj.fingerprint in ledger || obj.fingerprint in activeFps) {
                skipped++
                continue
            }
            val isVideo = obj.isVideo
            val initialChunk = if (isVideo) 2 shl 20 else 1 shl 20
            val priority = when (mode) {
                ObjectKeys.MODE_LIVE -> 100
                ObjectKeys.MODE_LOCKED -> 30
                else -> 20
            }
            val deleteArmed = when (mode) {
                ObjectKeys.MODE_LIVE -> settings.current.deleteAfterLive
                ObjectKeys.MODE_LOCKED -> settings.current.deleteAfterLocked
                ObjectKeys.MODE_VIDEO -> settings.current.deleteAfterVideo
                else -> settings.current.deleteAfterBrowse
            }
            val task = TransferTaskEntity(
                cameraKey = cameraKey,
                storageId = obj.storageId,
                handle = obj.handle,
                filename = obj.filename,
                ext = obj.ext,
                kind = obj.kind,
                format = obj.format,
                totalBytes = obj.size,
                committedOffset = 0,
                chunkBytes = initialChunk,
                status = TaskStatus.QUEUED,
                attempts = 0,
                remoteFingerprint = obj.fingerprint,
                priority = priority,
                mode = mode,
                deleteAfterTransfer = deleteArmed,
                createdAt = now,
                updatedAt = now,
            )
            val rowId = dao.insert(task)
            if (rowId > 0) {
                added++
                activeFps += obj.fingerprint
                ledger += obj.fingerprint
            } else {
                skipped++
            }
        }
        val msg = when {
            added > 0 && skipped > 0 -> "已入队 $added 项，跳过 $skipped 项（已导入或已在队列中）"
            added > 0 -> "已入队 $added 项"
            skipped > 0 -> "跳过 $skipped 项（已导入或已在队列中）"
            else -> "没有可入队的对象"
        }
        log.i(TAG, "enqueue mode=$mode added=$added skipped=$skipped")
        if (added > 0) {
            _runtime.update { it.copy(message = "已排队 $added 项") }
            ensureWorker()
            requestServiceIfNeeded()
        }
        return EnqueueResult(added, skipped, msg)
    }

    suspend fun cancelAllPending(): Int {
        val runnable = db.transferDao().getRunnable()
        var count = 0
        for (t in runnable) {
            db.transferDao().cancel(t.id, System.currentTimeMillis())
            runCatching { partFileFor(t).delete() }
            count++
        }
        if (count > 0) log.i(TAG, "取消全部待传任务 $count 项")
        return count
    }

    fun cancelTask(id: Long) {
        scope.launch {
            val dao = db.transferDao()
            val t = dao.get(id) ?: return@launch
            if (t.status == TaskStatus.COMPLETED || t.status == TaskStatus.CANCELLED) return@launch
            dao.cancel(id, System.currentTimeMillis())
            runCatching { partFileFor(t).delete() }
            log.i(TAG, "取消任务 #$id ${t.filename}")
        }
    }

    fun retryTask(id: Long) {
        scope.launch {
            val dao = db.transferDao()
            val t = dao.get(id) ?: return@launch
            if (t.status != TaskStatus.FAILED) return@launch
            dao.requeue(id, System.currentTimeMillis())
            log.i(TAG, "重试任务 #$id ${t.filename}")
            requestServiceIfNeeded()
            ensureWorker()
        }
    }

    private fun partFileFor(task: TransferTaskEntity): File =
        File(partsDir, "${task.id}_${task.remoteFingerprint}.part")

    private suspend fun runWorker() {
        try {
            while (currentCoroutineContext().isActive) {
                if (settings.current.queuePaused) {
                    _runtime.value = TransferRuntimeState(
                        running = false, paused = true, message = "队列已暂停（已落盘进度保留）",
                    )
                    break
                }
                val runnable = db.transferDao().getRunnable()
                if (runnable.isEmpty()) {
                    _runtime.value = TransferRuntimeState(running = false)
                    break
                }
                if (connection.state.value !is ConnectionState.Connected) {
                    _runtime.value = TransferRuntimeState(
                        running = true,
                        waitingForCamera = true,
                        activeName = runnable.first().filename,
                        message = "等待相机重新连接，队列中还有 ${runnable.size} 项",
                    )
                    connection.state.filterIsInstance<ConnectionState.Connected>().first()
                    _runtime.update { it.copy(waitingForCamera = false, message = "相机已重连，继续传输队列") }
                    continue
                }
                val task = runnable.first()
                _runtime.value = TransferRuntimeState(
                    running = true,
                    activeTaskId = task.id,
                    activeName = task.filename,
                    activeProgress = task.progress,
                    activeMode = task.mode,
                    message = if (task.committedOffset > 0) "从中断处继续：${task.committedOffset / 1024}KB 已落盘" else "开始传输",
                    paused = false,
                    speedBytesPerSec = 0L,
                    etaSeconds = -1L,
                )
                performTask(task)
                _runtime.update {
                    it.copy(
                        activeTaskId = null, activeName = "", activeProgress = 0f,
                        speedBytesPerSec = 0L, etaSeconds = -1L,
                        message = if (settings.current.queuePaused) "队列已暂停（已落盘进度保留）" else "",
                    )
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            log.e(TAG, "传输工作线程异常", e)
        } finally {
            _runtime.update {
                it.copy(
                    running = false, activeTaskId = null, waitingForCamera = false,
                    paused = settings.current.queuePaused,
                    speedBytesPerSec = 0L, etaSeconds = -1L,
                )
            }
            synchronized(workerLock) { workerJob = null }
            // Close the enqueue-vs-exit race: if work arrived while the worker was winding down, restart.
            scope.launch {
                delay(80)
                if (!settings.current.queuePaused && db.transferDao().countPending() > 0 && connection.currentClient() != null) ensureWorker()
            }
        }
    }

    private suspend fun performTask(task: TransferTaskEntity) {
        val dao = db.transferDao()
        val current = dao.get(task.id) ?: return
        if (current.status == TaskStatus.COMPLETED || current.status == TaskStatus.CANCELLED) return
        val id = current.id
        val total = current.totalBytes
        val partFile = partFileFor(current)
        partsDir.mkdirs()

        var committed = current.committedOffset.coerceIn(0L, total)
        if (!partFile.exists()) {
            committed = 0L
        } else {
            val len = partFile.length()
            if (len > total) {
                partFile.delete()
                committed = 0L
            } else {
                committed = minOf(committed, len)
                if (len > committed) {
                    // Drop any uncommitted tail after a process kill; never resume past the durable offset log.
                    runCatching { RandomAccessFile(partFile, "rw").use { it.setLength(committed) } }
                }
            }
        }
        if (committed != current.committedOffset) {
            log.i(TAG, "任务 #$id 对齐落盘偏移：db=${current.committedOffset} -> $committed")
            dao.updateStatusWithOffset(id, if (committed > 0) TaskStatus.PARTIAL else TaskStatus.QUEUED, committed, null, System.currentTimeMillis())
        }

        val isVideo = current.kind == ObjectKind.VIDEO.name || MediaKinds.isVideo(current.ext)
        val startChunk = when {
            current.chunkBytes in (64 shl 10)..(4 shl 20) -> current.chunkBytes
            isVideo -> 2 shl 20
            else -> 1 shl 20
        }
        val policy = ChunkPolicy(initialBytes = startChunk, maxBytes = 4 shl 20, minBytes = 64 shl 10)
        var attempts = current.attempts
        var smoothedSpeed = 0.0
        var lastSampleAt = System.currentTimeMillis()
        var lastSampleBytes = committed

        while (true) {
            if (currentCoroutineContext().let { !it.isActive }) return
            if (settings.current.queuePaused) {
                // Pause at a chunk boundary: all bytes up to committed are already fsync'd to the .part file,
                // so resuming (even after process death) continues exactly from this offset.
                if (committed < total) {
                    dao.updateProgress(
                        id, if (committed > 0) TaskStatus.PARTIAL else TaskStatus.QUEUED,
                        committed, policy.currentBytes, attempts, null, System.currentTimeMillis(),
                    )
                }
                _runtime.update {
                    it.copy(
                        paused = true, activeTaskId = id, activeName = current.filename,
                        activeProgress = if (total > 0) committed.toFloat() / total else 0f,
                        speedBytesPerSec = 0L, etaSeconds = -1L,
                        message = "已暂停 ${current.filename}（${committed / 1024}KB 已落盘）",
                    )
                }
                return
            }
            val fresh = dao.get(id)
            if (fresh == null || fresh.status == TaskStatus.CANCELLED) {
                runCatching { partFile.delete() }
                return
            }
            if (committed >= total) break

            val remaining = total - committed
            val free = runCatching { StatFs(partsDir.absolutePath).availableBytes }.getOrDefault(Long.MAX_VALUE)
            if (free < remaining + 32L * 1024 * 1024) {
                val msg = "手机存储空间不足：还需 ${remaining / 1024 / 1024}MB，可用 ${free / 1024 / 1024}MB"
                dao.updateProgress(id, TaskStatus.FAILED, committed, policy.currentBytes, attempts, msg, System.currentTimeMillis())
                log.e(TAG, msg)
                return
            }
            val want = minOf(policy.currentBytes.toLong(), remaining).toInt()
            try {
                val out = BufferedOutputStream(FileOutputStream(partFile, true), 128 * 1024)
                var n: Long
                try {
                    var received = 0L
                    val counter = object : OutputStream() {
                        override fun write(b: Int) {
                            out.write(b)
                            received++
                        }

                        override fun write(b: ByteArray, off: Int, len: Int) {
                            out.write(b, off, len)
                            received += len
                        }
                    }
                    n = scheduler.submit(PtpScheduler.PRIORITY_TRANSFER) { client ->
                        client.getPartialObject(current.handle, committed, want, counter)
                    }.await()
                } finally {
                    runCatching { out.close() }
                }
                if (n <= 0L) throw IOException("相机返回 0 字节（offset=$committed）")
                committed = (committed + n).coerceAtMost(total)
                runCatching { RandomAccessFile(partFile, "rw").use { it.fd.sync() } }
                policy.onChunkSuccess()
                val nowMs = System.currentTimeMillis()
                val dtMs = nowMs - lastSampleAt
                if (dtMs >= 350) {
                    val inst = (committed - lastSampleBytes) * 1000.0 / dtMs.toDouble()
                    smoothedSpeed = if (smoothedSpeed <= 0.0) inst else smoothedSpeed * 0.65 + inst * 0.35
                    lastSampleAt = nowMs
                    lastSampleBytes = committed
                }
                val etaSec = if (smoothedSpeed > 1024.0 && committed < total) {
                    ((total - committed) / smoothedSpeed).toLong().coerceAtLeast(1L)
                } else -1L
                val nextStatus = if (committed >= total) TaskStatus.VERIFYING else TaskStatus.PARTIAL
                dao.updateProgress(id, nextStatus, committed, policy.currentBytes, attempts, null, System.currentTimeMillis())
                _runtime.update {
                    it.copy(
                        activeTaskId = id,
                        activeName = current.filename,
                        activeProgress = if (total > 0) committed.toFloat() / total.toFloat() else 1f,
                        message = "正在传输 ${current.filename}",
                        paused = false,
                        speedBytesPerSec = smoothedSpeed.toLong(),
                        etaSeconds = etaSec,
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                val fileLen = if (partFile.exists()) partFile.length() else committed
                committed = minOf(total, maxOf(committed, fileLen))
                val errMsg = "${e.javaClass.simpleName}: ${e.message ?: "网络错误"}"
                attempts += 1
                policy.onNetworkFailure()
                log.w(TAG, "${current.filename} 传输中断（$attempts/${RetryPolicy.MAX_ATTEMPTS}）：$errMsg，已落盘 $committed/$total")
                if (attempts >= RetryPolicy.MAX_ATTEMPTS) {
                    dao.updateProgress(
                        id, TaskStatus.FAILED, committed, policy.currentBytes, attempts,
                        "重试 $attempts 次仍失败：$errMsg", System.currentTimeMillis(),
                    )
                    _runtime.update { it.copy(message = "传输失败（已隔离，不影响其他任务）：${current.filename}") }
                    log.e(TAG, "任务 #$id 已隔离为 FAILED：$current.filename")
                    return
                }
                dao.updateProgress(id, TaskStatus.WAITING_RETRY, committed, policy.currentBytes, attempts, errMsg, System.currentTimeMillis())
                _runtime.update {
                    it.copy(
                        activeTaskId = id,
                        activeName = current.filename,
                        activeProgress = if (total > 0) committed.toFloat() / total.toFloat() else 0f,
                        message = "传输中断，准备第 ${attempts + 1} 次尝试：${current.filename}",
                    )
                }
                if (e !is PtpException) {
                    // The command socket is suspect even if the event socket has not fired yet.
                    if (connection.currentClient() != null) connection.recoverFromCommandFailure(errMsg)
                }
                if (connection.currentClient() == null) {
                    // Wait (without consuming extra attempts) until the supervisor reconnects.
                    _runtime.update { it.copy(waitingForCamera = true, message = "连接中断，等待相机重连后从 ${committed / 1024}KB 继续：${current.filename}") }
                    connection.state.filterIsInstance<ConnectionState.Connected>().first()
                    _runtime.update { it.copy(waitingForCamera = false) }
                    if (settings.current.queuePaused) continue
                    delay(300)
                } else {
                    delay(RetryPolicy.backoffMs(attempts))
                }
                continue
            }
        }

        // Verification: exact PTP size + container signature (+ JPEG EOI) then streaming SHA-256.
        dao.updateStatusWithOffset(id, TaskStatus.VERIFYING, committed, null, System.currentTimeMillis())
        val validated = withContext(Dispatchers.IO) { MediaValidator.validate(partFile, current.ext, total) }
        if (!validated.ok) {
            val headerBad = validated.exists && validated.sizeOk && !validated.headerOk
            attempts += 1
            log.e(TAG, "校验失败 ${current.filename}：${validated.detail}（第 $attempts 次）")
            if (attempts >= RetryPolicy.MAX_ATTEMPTS) {
                dao.updateStatusWithOffset(id, TaskStatus.FAILED, if (headerBad) 0L else committed, "文件校验失败：${validated.detail}", System.currentTimeMillis())
                return
            }
            if (headerBad) runCatching { partFile.delete() }
            val newOffset = if (headerBad) 0L else minOf(committed, total)
            dao.updateProgress(id, TaskStatus.QUEUED, newOffset, policy.currentBytes, attempts, "校验失败，准备重新传输：${validated.detail}", System.currentTimeMillis())
            delay(300)
            return
        }
        val sha = withContext(Dispatchers.IO) { Sha256.ofFile(partFile) }
        var uri: String? = null
        var lastErr: Throwable? = null
        for (attempt in 1..2) {
            try {
                uri = withContext(Dispatchers.IO) { MediaPublisher.publish(context, partFile, current.filename, current.ext) }
                lastErr = null
                break
            } catch (e: Throwable) {
                lastErr = e
                delay(300)
            }
        }
        if (uri == null) {
            val msg = "写入系统媒体库失败：${lastErr?.message}"
            dao.updateStatusWithOffset(id, TaskStatus.FAILED, committed, msg, System.currentTimeMillis())
            log.e(TAG, msg, lastErr)
            _runtime.update { it.copy(message = "保存失败：${current.filename}") }
            return
        }
        val now = System.currentTimeMillis()
        db.withTransaction {
            dao.markCompleted(id, uri, now)
            db.ledgerDao().insert(
                ImportLedgerEntity(
                    cameraKey = current.cameraKey,
                    fingerprint = current.remoteFingerprint,
                    sha256 = sha,
                    filename = current.filename,
                    size = total,
                    mediaUri = uri,
                    importedAt = now,
                ),
            )
            db.objectDao().markImported(current.cameraKey, current.remoteFingerprint, sha, now)
        }
        // For RAW (NEF/NRW/DNG), cache the embedded JPEG preview as the large thumbnail so preview stays
        // sharp and fully offline after import without another PTP round-trip.
        if (MediaKinds.isRaw(current.ext)) {
            runCatching {
                val jpeg = withContext(Dispatchers.IO) { NefEmbeddedJpeg.extract(partFile) } ?: return@runCatching
                val key = thumbCache.keyFor(current.cameraKey, current.storageId, current.remoteFingerprint)
                thumbCache.put(key, true, jpeg)
                log.i(TAG, "已缓存 RAW 内嵌预览 ${jpeg.size / 1024}KB：${current.filename}")
            }.onFailure { log.w(TAG, "RAW 内嵌预览提取失败 ${current.filename}：${it.message}") }
        }
        runCatching { partFile.delete() }
        log.i(TAG, "传输完成 ${current.filename} size=$total attempts=$attempts sha=$sha uri=$uri")
        if (current.deleteAfterTransfer) {
            // Only after bytes were verified, published to MediaStore and recorded in the ledger.
            val latest = dao.get(id) ?: current
            deleteCameraOriginal(latest)
        }
    }

    private fun scheduleDeleteDrain(delayMs: Long) {
        synchronized(deleteDrainLock) {
            if (deleteDrainJob?.isActive == true) return
            deleteDrainJob = scope.launch {
                delay(delayMs)
                drainPendingCameraDeletes()
            }
        }
    }

    private suspend fun drainPendingCameraDeletes() {
        val dao = db.transferDao()
        for (task in dao.getPendingCameraDeletes()) {
            if (connection.currentClient() == null) return
            deleteCameraOriginal(task)
        }
    }

    /**
     * PTP object handles are session-scoped: after reconnecting (or process restart / camera sleep) the stored
     * handle may be stale or even reassigned. Verify it still points at the same filename+size, and if not,
     * re-enumerate the card to find the object. Returns null only when the object truly is no longer on the card.
     */
    private suspend fun resolveDeleteHandle(task: TransferTaskEntity): Int? {
        fun matches(info: com.z50iiconnect.ptp.PtpObjectInfo): Boolean =
            info.filename.equals(task.filename, ignoreCase = true) &&
                (task.totalBytes <= 0 || info.compressedSize == task.totalBytes)

        try {
            val info = scheduler.submit(PtpScheduler.PRIORITY_TRANSFER) { c -> c.getObjectInfo(task.handle) }.await()
            if (matches(info)) return task.handle
        } catch (e: PtpException) {
            if (e.code != Ptp.RESP_INVALID_OBJECT_HANDLE) throw e
        }
        val handles = scheduler.submit(PtpScheduler.PRIORITY_TRANSFER) { c -> c.getObjectHandles(task.storageId, 0, 0) }.await()
        for (h in handles) {
            if (h == task.handle) continue
            try {
                val info = scheduler.submit(PtpScheduler.PRIORITY_TRANSFER) { c -> c.getObjectInfo(h) }.await()
                if (matches(info)) return h
            } catch (e: PtpException) {
                if (e.code != Ptp.RESP_INVALID_OBJECT_HANDLE) throw e
            }
        }
        return null
    }

    private suspend fun deleteCameraOriginal(task: TransferTaskEntity) {
        val dao = db.transferDao()
        try {
            val handle = resolveDeleteHandle(task)
            if (handle == null) {
                db.objectDao().deleteHandles(task.cameraKey, task.storageId, listOf(task.handle))
                dao.updateDeleteResult(task.id, true, null, System.currentTimeMillis())
                log.i(TAG, "相机原片已不存在（已按文件名与大小核对），视为已删除：${task.filename}")
                return
            }
            var busyAttempt = 0
            while (true) {
                try {
                    scheduler.submit(PtpScheduler.PRIORITY_TRANSFER) { c -> c.deleteObject(handle) }.await()
                    break
                } catch (e: PtpException) {
                    // Right after a live shot the camera is still flushing the file to the card and answers
                    // DeviceBusy to DeleteObject; retry briefly before deferring to the background drain.
                    if (e.code == Ptp.RESP_DEVICE_BUSY && busyAttempt < 2) {
                        busyAttempt++
                        delay(500L * busyAttempt)
                        continue
                    }
                    throw e
                }
            }
            busyDeleteRounds.remove(task.id)
            db.objectDao().deleteHandles(task.cameraKey, task.storageId, listOf(task.handle, handle))
            dao.updateDeleteResult(task.id, true, null, System.currentTimeMillis())
            log.i(TAG, "已删除相机原片 ${task.filename}（任务 #${task.id}，句柄 $handle）")
        } catch (e: CancellationException) {
            throw e
        } catch (e: PtpException) {
            if (e.code == Ptp.RESP_DEVICE_BUSY) {
                val round = (busyDeleteRounds[task.id] ?: 0) + 1
                if (round <= MAX_BUSY_DELETE_ROUNDS) {
                    busyDeleteRounds[task.id] = round
                    // Treat Busy as transient: keep deleteError null so the scheduled drain picks it up again.
                    dao.updateDeleteResult(task.id, false, null, System.currentTimeMillis())
                    log.w(TAG, "相机正忙，第 $round 轮稍后自动重试删除：${task.filename}")
                    scheduleDeleteDrain(3000L * round)
                } else {
                    busyDeleteRounds.remove(task.id)
                    val msg = "Ptp DeviceBusy（已重试 $round 轮仍忙）"
                    dao.updateDeleteResult(task.id, false, msg, System.currentTimeMillis())
                    log.w(TAG, "删除相机原片失败 ${task.filename}：$msg")
                }
                return
            }
            val msg = "Ptp ${Ptp.responseName(e.code)}"
            dao.updateDeleteResult(task.id, false, msg, System.currentTimeMillis())
            log.w(TAG, "删除相机原片失败 ${task.filename}：$msg")
        } catch (e: Throwable) {
            // Link-level failure: keep deleteDone=false with deleteError=null so the next reconnect retries.
            val msg = "${e.javaClass.simpleName}: ${e.message ?: "网络错误"}"
            log.w(TAG, "删除相机原片中断（重连后会重试）${task.filename}：$msg")
            if (connection.currentClient() != null) connection.recoverFromCommandFailure(msg)
        }
    }

    // region Locked-content mode

    fun startLockedScan(forceFullScan: Boolean = false) {
        if (_lockedState.value.scanning) return
        scope.launch { scanMutex.withLock { scanLocked(forceFullScan) } }
    }

    /** Manually re-read every object's protection bit; updates cache only, does not enqueue downloads. */
    fun refreshLockedStatus() {
        if (_lockedState.value.scanning) return
        scope.launch { scanMutex.withLock { refreshAllProtectionStatus() } }
    }

    private suspend fun refreshAllProtectionStatus() {
        val st = connection.state.value as? ConnectionState.Connected
        if (st == null) {
            _lockedState.value = LockedScanState(error = "请先连接相机，再刷新锁定状态。")
            return
        }
        val cameraKey = st.cameraKey
        try {
            _lockedState.value = LockedScanState(scanning = true, phase = "正在读取存储卡…")
            val refs = ArrayList<Pair<Long, Int>>()
            for (card in st.cardIds) {
                val handles = try {
                    scheduler.submit(PtpScheduler.PRIORITY_PROTECTION) { c -> c.getObjectHandles(card, 0, 0) }.await()
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Throwable) {
                    _lockedState.value = LockedScanState(error = "刷新锁定状态失败：${e.message}")
                    return
                }
                handles.forEach { refs += card to it }
            }
            val total = refs.size
            _lockedState.value = LockedScanState(scanning = true, total = total, phase = "正在刷新锁定 0/$total")
            var scanned = 0
            for ((card, handle) in refs) {
                try {
                    refreshObjectInfoLocked(cameraKey, card, handle)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Throwable) {
                    log.w(TAG, "刷新锁定状态中断：${e.message}")
                    if (e !is PtpException && connection.currentClient() != null) {
                        connection.recoverFromCommandFailure(e.message ?: "刷新锁定中断")
                    }
                    _lockedState.value = LockedScanState(
                        scanning = false, scanned = scanned, total = total,
                        error = "刷新锁定被连接中断打断（$scanned/$total）。重连后再试一次。",
                    )
                    return
                }
                scanned++
                if (scanned % 8 == 0 || scanned == total) {
                    _lockedState.value = LockedScanState(scanning = true, scanned = scanned, total = total, phase = "正在刷新锁定 $scanned/$total")
                }
            }
            val protectedCount = db.objectDao().getProtected(cameraKey).size
            _lockedState.value = LockedScanState(
                scanning = false, scanned = scanned, total = total, phase = "完成",
                lastResult = "锁定状态已刷新：核对 $scanned 项，锁定 $protectedCount 项。", error = null,
            )
            log.i(TAG, "手动刷新锁定状态完成 scanned=$scanned protected=$protectedCount")
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            log.e(TAG, "刷新锁定状态失败", e)
            _lockedState.value = LockedScanState(scanning = false, error = "刷新锁定状态失败：${e.message}")
        }
    }

    private data class LockedEnqueueSummary(
        val protectedTotal: Int,
        val added: Int,
        val skippedQueue: Int,
        val skippedBaseline: Int,
        val skippedImported: Int,
        val skippedFormat: Int,
        val baselineRecorded: Int,
    )

    private suspend fun planAndEnqueueLocked(
        st: ConnectionState.Connected,
        cameraKey: String,
        protectedRows: List<CameraObjectEntity>,
    ): LockedEnqueueSummary {
        val imported = db.ledgerDao().fingerprints(cameraKey).toSet()
        val queued = db.transferDao().activeOrDoneFingerprints(cameraKey).toMutableSet()
        val settingsNow = settings.current
        val now = System.currentTimeMillis()
        val rowByKey = protectedRows.associateBy { it.storageId to it.handle }
        val toEnqueue = ArrayList<CameraObjectEntity>()
        var protectedTotal = 0
        var skippedBaseline = 0
        var skippedImported = 0
        var skippedFormat = 0
        var baselineRecorded = 0
        for (card in st.cardIds) {
            val cardKey = card.toString()
            val cardProtected = protectedRows.filter { it.storageId == card }
            protectedTotal += cardProtected.size
            val stateRow = db.lockedDao().getState(cameraKey, cardKey)
            val baseline = db.lockedDao().getBaseline(cameraKey, cardKey).toSet()
            val plan: LockedPlan = LockedPlanner.plan(
                protectedObjects = cardProtected.map { it.toMeta() },
                existingBaseline = baseline,
                baselineInitialized = stateRow?.initialized == true,
                importPreviouslyLocked = settingsNow.importPreviouslyLocked,
                importedFingerprints = imported,
                format = settingsNow.transferFormat,
                includeVideos = lockedIncludeVideos,
                alreadyQueuedFingerprints = queued,
            )
            if (plan.baselineToRecord.isNotEmpty()) {
                db.lockedDao().insertBaseline(plan.baselineToRecord.map { LockedBaselineEntity(cameraKey, cardKey, it, now) })
                db.lockedDao().putState(LockedCardStateEntity(cameraKey, cardKey, true, now))
                baselineRecorded += plan.baselineToRecord.size
            }
            skippedBaseline += plan.skippedByBaseline
            skippedImported += plan.skippedImported
            skippedFormat += plan.skippedByFormat
            for (meta in plan.toTransfer) {
                val row = rowByKey[meta.storageId to meta.handle]
                if (row != null && queued.add(meta.fingerprint)) toEnqueue += row
            }
        }
        var added = 0
        var skippedQueue = 0
        if (toEnqueue.isNotEmpty()) {
            val r = enqueue(toEnqueue, ObjectKeys.MODE_LOCKED)
            added = r.added
            skippedQueue = r.skipped
        }
        return LockedEnqueueSummary(
            protectedTotal = protectedTotal,
            added = added,
            skippedQueue = skippedQueue,
            skippedBaseline = skippedBaseline,
            skippedImported = skippedImported,
            skippedFormat = skippedFormat,
            baselineRecorded = baselineRecorded,
        )
    }

    fun resetLockedBaseline() {
        scope.launch {
            val cameraKey = connection.cameraKey.value ?: return@launch
            db.lockedDao().clearBaseline(cameraKey)
            db.lockedDao().clearStates(cameraKey)
            _lockedState.update {
                it.copy(lastResult = "已重置锁定基线。下次“重新核对相机”会把当时所有锁定项记为基线，不导入它们。", error = null)
            }
            log.i(TAG, "用户重置锁定基线 camera=$cameraKey")
        }
    }

    private suspend fun scanLocked(forceFullScan: Boolean) {
        val st = connection.state.value as? ConnectionState.Connected
        if (st == null) {
            _lockedState.value = LockedScanState(error = "请先连接相机，再下载锁定内容。")
            return
        }
        val cameraKey = st.cameraKey
        val dao = db.objectDao()
        try {
            val states = db.lockedDao().getStates(cameraKey).associateBy { it.cardKey }
            val settingsNow = settings.current
            // With "import previously locked" ON the baseline is irrelevant; otherwise every card
            // needs its baseline initialized before the cached index can be trusted as ready.
            val baselineReady = st.cardIds.isNotEmpty() && (
                settingsNow.importPreviouslyLocked ||
                    st.cardIds.all { states[it.toString()]?.initialized == true }
                )
            val cacheReady = baselineReady && dao.countLoaded(cameraKey) > 0

            // Fast path: baseline already initialized and the local index is loaded. Enqueue protected
            // rows straight from Room without another full GetObjectHandles/GetObjectInfo pass.
            if (!forceFullScan && cacheReady) {
                _lockedState.value = LockedScanState(scanning = true, phase = "正在核对最近锁定…")
                // The cache may still say "unprotected" for photos that were just shot and then
                // locked in-camera. Re-check a bounded slice of the newest unprotected rows so
                // those locks are picked up without going back to a full card scan.
                refreshRecentProtection(cameraKey, enqueueNew = false)
                val r = planAndEnqueueLocked(st, cameraKey, dao.getProtected(cameraKey))
                val text = when {
                    r.baselineRecorded > 0 && r.added == 0 -> "已记录锁定基线，本次不导入旧锁定内容。"
                    r.added > 0 -> "已加入队列 ${r.added} 项"
                    r.protectedTotal == 0 -> "相机里没有锁定内容"
                    else -> "没有新的待下载锁定内容"
                }
                _lockedState.value = LockedScanState(scanning = false, phase = "完成", lastResult = text, error = null)
                log.i(TAG, "锁定快速入队 protected=${r.protectedTotal} enqueued=${r.added} (未全盘扫描)")
                return
            }

            _lockedState.value = LockedScanState(scanning = true, phase = "正在读取存储卡句柄…")
            val refs = ArrayList<Pair<Long, Int>>()
            for (card in st.cardIds) {
                val handles = scheduler.submit(PtpScheduler.PRIORITY_PROTECTION) { c -> c.getObjectHandles(card, 0, 0) }.await()
                handles.forEach { refs += card to it }
            }
            val total = refs.size
            _lockedState.value = LockedScanState(scanning = true, total = total, phase = "正在核对锁定状态 0/$total")
            var scanned = 0
            var invalid = 0
            for ((card, handle) in refs) {
                try {
                    val info = scheduler.submit(PtpScheduler.PRIORITY_PROTECTION) { c -> c.getObjectInfo(handle) }.await()
                    val ext = MediaKinds.extensionOf(info.filename, info.format)
                    val kind = MediaKinds.kindOf(ext, info.format)
                    val fp = LogicalFingerprint.of(info.filename, info.compressedSize)
                    dao.updateInfo(
                        cameraKey, card, handle, info.filename, ext, info.format, kind.name,
                        info.compressedSize, info.imagePixWidth.toInt(), info.imagePixHeight.toInt(),
                        info.protectionStatus, PtpDatasets.parseCaptureTimeMs(info.captureDate),
                        info.captureDate, info.thumbCompressedSize, fp, System.currentTimeMillis(),
                    )
                } catch (e: CancellationException) {
                    throw e
                } catch (e: PtpException) {
                    invalid++
                    if (e.code == Ptp.RESP_INVALID_OBJECT_HANDLE) {
                        runCatching { dao.deleteHandles(cameraKey, card, listOf(handle)) }
                    }
                } catch (e: Throwable) {
                    log.w(TAG, "锁定扫描中断：${e.message}")
                    if (e !is PtpException && connection.currentClient() != null) connection.recoverFromCommandFailure(e.message ?: "扫描中断")
                    _lockedState.value = LockedScanState(
                        scanning = false, scanned = scanned, total = total,
                        error = "扫描被连接中断打断（$scanned/$total）。相机重连后请再次点击“扫描并传输锁定内容”。",
                    )
                    return
                }
                scanned++
                if (scanned % 8 == 0 || scanned == total) {
                    _lockedState.value = LockedScanState(scanning = true, scanned = scanned, total = total, phase = "正在核对锁定状态 $scanned/$total")
                }
            }
            val r = planAndEnqueueLocked(st, cameraKey, dao.getProtected(cameraKey))
            settings.setLockedWatchEnabled(true)
            val text = if (r.baselineRecorded > 0 && r.added == 0) {
                "本次核对 $scanned 项，其中锁定 ${r.protectedTotal} 项。已把当前锁定内容记为基线，本次不导入旧锁定内容。之后新锁定且未导入的内容会自动入队。"
            } else {
                "锁定扫描完成：核对 $scanned 项，锁定 ${r.protectedTotal} 项，新入队 ${r.added} 项" +
                    (if (r.skippedBaseline > 0) "，基线内 ${r.skippedBaseline}" else "") +
                    (if (r.skippedImported > 0) "，已导入/队列 ${r.skippedImported}" else "") +
                    (if (r.skippedFormat > 0) "，格式不符 ${r.skippedFormat}" else "") +
                    (if (r.skippedQueue > 0) "，入队跳过 ${r.skippedQueue}" else "") + "。"
            }
            _lockedState.value = LockedScanState(scanning = false, scanned = scanned, total = total, phase = "完成", lastResult = text, error = null)
            log.i(TAG, "锁定扫描完成 scanned=$scanned protected=${r.protectedTotal} enqueued=${r.added} baselineRecorded=${r.baselineRecorded} invalid=$invalid")
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            log.e(TAG, "锁定扫描失败", e)
            _lockedState.value = LockedScanState(scanning = false, error = "锁定扫描失败：${e.message}")
        }
    }

    private fun scheduleLockedHandleCheck(handle: Int) {
        lockCheckJobs.remove(handle)?.cancel()
        lockCheckJobs[handle] = scope.launch {
            try {
                delay(350)
                checkLockedHandle(handle)
            } finally {
                lockCheckJobs.remove(handle)
            }
        }
    }

    /** Re-check the protection bit of newly added objects while they are still fresh. */
    private suspend fun refreshWatchedTargets(cameraKey: String) {
        val now = System.currentTimeMillis()
        val entries = watchTargets.entries.filter { it.key.cameraKey == cameraKey }
        if (entries.isEmpty()) return
        val live = ArrayList<WatchTarget>()
        for ((target, addedAt) in entries) {
            if (now - addedAt > WATCH_TTL_MS) {
                watchTargets.remove(target)
            } else {
                live += target
            }
        }
        if (live.isEmpty()) return
        val batch = minOf(WATCH_BATCH, live.size)
        if (watchRotateCursor >= live.size) watchRotateCursor = 0
        for (i in 0 until batch) {
            val target = live[(watchRotateCursor + i) % live.size]
            val row = db.objectDao().find(target.cameraKey, target.storageId, target.handle)
            if (row == null) {
                watchTargets.remove(target)
                continue
            }
            val wasProtected = row.isProtected
            val updated = try {
                refreshObjectInfoLocked(cameraKey, target.storageId, target.handle)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                log.w(TAG, "刷新新对象锁定状态中断：${e.message}")
                break
            } ?: continue
            if (updated.isProtected && !wasProtected && settings.current.lockedWatchEnabled) {
                processProtectedLocked(cameraKey, updated)
            }
        }
        watchRotateCursor = (watchRotateCursor + batch) % live.size
    }

    private suspend fun refreshObjectInfoLocked(cameraKey: String, storageHint: Long?, handle: Int): CameraObjectEntity? {
        val dao = db.objectDao()
        val info = try {
            scheduler.submit(PtpScheduler.PRIORITY_PROTECTION) { c -> c.getObjectInfo(handle) }.await()
        } catch (e: PtpException) {
            if (e.code == Ptp.RESP_INVALID_OBJECT_HANDLE && storageHint != null) {
                runCatching { dao.deleteHandles(cameraKey, storageHint, listOf(handle)) }
            }
            return null
        }
        val storageId = info.storageId.takeIf { it != 0L } ?: storageHint ?: return null
        val ext = MediaKinds.extensionOf(info.filename, info.format)
        val kind = MediaKinds.kindOf(ext, info.format)
        val fp = LogicalFingerprint.of(info.filename, info.compressedSize)
        val now = System.currentTimeMillis()
        dao.insertSkeletons(listOf(makeSkeleton(cameraKey, storageId, handle, now)))
        dao.updateInfo(
            cameraKey, storageId, handle, info.filename, ext, info.format, kind.name,
            info.compressedSize, info.imagePixWidth.toInt(), info.imagePixHeight.toInt(),
            info.protectionStatus, PtpDatasets.parseCaptureTimeMs(info.captureDate),
            info.captureDate, info.thumbCompressedSize, fp, now,
        )
        return dao.find(cameraKey, storageId, handle)
    }

    /**
     * Refresh protection for the newest cached rows that are still marked unprotected.
     * Bounded by [limit] so tapping "下载" stays fast while still catching freshly shot + locked items.
     */
    private suspend fun refreshRecentProtection(cameraKey: String, enqueueNew: Boolean, limit: Int = RECENT_RECHECK_LIMIT): Int {
        val dao = db.objectDao()
        val candidates = dao.getAll(cameraKey)
            .asSequence()
            .filter { !it.isProtected }
            .take(limit)
            .toList()
        var changed = 0
        for (row in candidates) {
            val updated = try {
                refreshObjectInfoLocked(cameraKey, row.storageId, row.handle)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                log.w(TAG, "核对最近锁定状态中断：${e.message}")
                break
            } ?: continue
            if (updated.isProtected && !row.isProtected) {
                changed++
                if (enqueueNew) processProtectedLocked(cameraKey, updated)
            }
        }
        return changed
    }

    private suspend fun processProtectedLocked(cameraKey: String, updated: CameraObjectEntity) {
        if (!updated.isProtected) return
        val cardKey = updated.storageId.toString()
        val stateRow = db.lockedDao().getState(cameraKey, cardKey)
        val importOld = settings.current.importPreviouslyLocked
        if (!importOld && stateRow?.initialized != true) {
            // No baseline yet: never record a single object as the whole baseline.
            log.i(TAG, "锁定监听发现保护对象但尚未建立基线，等待完整核对：${updated.filename}")
            return
        }
        val baseline = db.lockedDao().getBaseline(cameraKey, cardKey).toSet()
        val imported = db.ledgerDao().fingerprints(cameraKey).toSet()
        val queued = db.transferDao().activeOrDoneFingerprints(cameraKey).toSet()
        val plan = LockedPlanner.plan(
            protectedObjects = listOf(updated.toMeta()),
            existingBaseline = baseline,
            baselineInitialized = stateRow?.initialized == true,
            importPreviouslyLocked = importOld,
            importedFingerprints = imported,
            format = settings.current.transferFormat,
            includeVideos = lockedIncludeVideos,
            alreadyQueuedFingerprints = queued,
        )
        if (plan.baselineToRecord.isNotEmpty()) {
            val now = System.currentTimeMillis()
            db.lockedDao().insertBaseline(plan.baselineToRecord.map { LockedBaselineEntity(cameraKey, cardKey, it, now) })
            db.lockedDao().putState(LockedCardStateEntity(cameraKey, cardKey, true, now))
        }
        if (plan.toTransfer.isNotEmpty()) {
            val r = enqueue(listOf(updated), ObjectKeys.MODE_LOCKED)
            if (r.added > 0) {
                log.i(TAG, "锁定事件：${updated.filename} 新增锁定，已入队")
                _lockedState.update { it.copy(lastResult = "发现新锁定内容：${updated.filename}，已加入传输队列。") }
            }
        }
    }

    /** Cheap incremental refresh used while the Locked page is open / watch is on. */
    private suspend fun pollLockedChanges() {
        val st = connection.state.value as? ConnectionState.Connected ?: return
        val cameraKey = st.cameraKey
        val dao = db.objectDao()

        // 1) New / removed handles on each card (cheap: one GetObjectHandles per card).
        if (lockedPageVisible || settings.current.lockedWatchEnabled) {
            for (card in st.cardIds) {
                val handles = try {
                    scheduler.submit(PtpScheduler.PRIORITY_PROTECTION) { c -> c.getObjectHandles(card, 0, 0) }.await()
                } catch (e: PtpException) {
                    continue
                }
                val known = dao.getHandles(cameraKey, card).toHashSet()
                val present = handles.toHashSet()
                val removed = known.filter { it !in present }
                if (removed.isNotEmpty()) {
                    removed.chunked(500).forEach { dao.deleteHandles(cameraKey, card, it) }
                }
                val fresh = present.filter { it !in known }.sorted()
                for (handle in fresh) {
                    val updated = refreshObjectInfoLocked(cameraKey, card, handle) ?: continue
                    watchNewObject(updated)
                    if (updated.isProtected && settings.current.lockedWatchEnabled) {
                        processProtectedLocked(cameraKey, updated)
                    }
                }
            }
        }

        // 2) Newly introduced objects: only these are refreshed automatically, regardless of page.
        refreshWatchedTargets(cameraKey)

        // 3) While the page is visible, also re-check a small rotating slice of existing rows so
        // locking an older photo in camera playback is picked up without a full scan.
        if (!lockedPageVisible) return
        val all = dao.getAll(cameraKey)
        if (all.isEmpty()) return
        val batch = minOf(12, all.size)
        for (i in 0 until batch) {
            val idx = (lockedRotateCursor + i) % all.size
            val row = all[idx]
            val wasProtected = row.isProtected
            val updated = try {
                refreshObjectInfoLocked(cameraKey, row.storageId, row.handle)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                // Link-level failure: next loop will retry after recovery.
                return
            } ?: continue
            if (updated.isProtected && !wasProtected && settings.current.lockedWatchEnabled) {
                processProtectedLocked(cameraKey, updated)
            }
        }
        lockedRotateCursor = (lockedRotateCursor + batch) % all.size
    }

    private suspend fun checkLockedHandle(handle: Int) {
        scanMutex.withLock {
            val st = connection.state.value as? ConnectionState.Connected ?: return
            val cameraKey = st.cameraKey
            val dao = db.objectDao()
            val rows = dao.findByHandle(cameraKey, handle)
            val hint = rows.firstOrNull()?.storageId ?: st.cardIds.firstOrNull()
            val wasProtected = rows.any { it.isProtected }
            val updated = try {
                refreshObjectInfoLocked(cameraKey, hint, handle)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (connection.currentClient() != null) connection.recoverFromCommandFailure(e.message ?: "读取锁定状态失败")
                return
            } ?: return
            if (!updated.isProtected) return
            if (!settings.current.lockedWatchEnabled) return
            val cardKey = updated.storageId.toString()
            val stateRow = db.lockedDao().getState(cameraKey, cardKey)
            val importOld = settings.current.importPreviouslyLocked
            if (!importOld && stateRow?.initialized != true) {
                // Switch OFF but no baseline yet: baseline must cover every currently protected item,
                // so trigger a full verification scan instead of recording just one fingerprint.
                log.i(TAG, "锁定监听收到保护事件但尚未建立基线，转为完整锁定扫描")
                startLockedScan(forceFullScan = true)
                return
            }
            if (!wasProtected || rows.isEmpty()) processProtectedLocked(cameraKey, updated)
        }
    }

    // endregion

    companion object {
        private const val TAG = "Transfer"
        private const val MAX_BUSY_DELETE_ROUNDS = 5
        private const val RECENT_RECHECK_LIMIT = 32
        private const val WATCH_BATCH = 16
        private const val WATCH_TTL_MS = 10 * 60 * 1000L
    }
}