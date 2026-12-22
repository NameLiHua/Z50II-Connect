package com.z50iiconnect.app.ptp

import com.z50iiconnect.app.data.CameraObjectEntity
import com.z50iiconnect.app.data.DiagnosticLog
import com.z50iiconnect.app.data.ThumbCache
import com.z50iiconnect.ptp.PtpException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap

/**
 * Loads two thumbnail levels through the priority scheduler and stores them on disk.
 * - Grid/small: PTP GetThumb first, Nikon 0x90C4 large JPEG as fallback.
 * - Preview/large: Nikon 0x90C4 first, GetThumb as fallback.
 * Requests for the same object are single-flighted; after two consecutive failures on the same
 * connection the object is skipped for the rest of that session to keep the grid responsive.
 */
class ThumbRepository(
    private val connection: ConnectionManager,
    private val scheduler: PtpScheduler,
    private val cache: ThumbCache,
    private val log: DiagnosticLog,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val inFlight = ConcurrentHashMap<String, Deferred<File?>>()
    private val failures = ConcurrentHashMap<String, Int>()

    init {
        scope.launch {
            connection.state.collectLatest { st ->
                if (st is ConnectionState.Connected) failures.clear()
            }
        }
    }

    fun keyOf(obj: CameraObjectEntity): String? {
        if (!obj.infoLoaded || obj.fingerprint.isEmpty()) return null
        return cache.keyFor(obj.cameraKey, obj.storageId, obj.fingerprint)
    }

    fun cachedSmall(obj: CameraObjectEntity): File? = keyOf(obj)?.let { cache.get(it, false) }
    fun cachedLarge(obj: CameraObjectEntity): File? = keyOf(obj)?.let { cache.get(it, true) }

    suspend fun smallFile(obj: CameraObjectEntity): File? {
        if (!obj.infoLoaded) return null
        val key = keyOf(obj) ?: return null
        cache.get(key, false)?.let { return it }
        if ((failures[key] ?: 0) >= 2) return null
        return singleFlight("s:$key") { loadSmall(obj, key) }
    }

    suspend fun largeFile(obj: CameraObjectEntity): File? {
        if (!obj.infoLoaded) return null
        val key = keyOf(obj) ?: return null
        cache.get(key, true)?.let { return it }
        if ((failures[key] ?: 0) >= 2) return null
        return singleFlight("l:$key") { loadLarge(obj, key) }
    }

    private suspend fun singleFlight(key: String, block: suspend () -> File?): File? {
        while (true) {
            val gate = CompletableDeferred<File?>()
            val prev = inFlight.putIfAbsent(key, gate)
            if (prev != null) return prev.await()
            try {
                gate.complete(block())
            } catch (e: CancellationException) {
                gate.complete(null)
                throw e
            } catch (e: Throwable) {
                gate.complete(null)
            } finally {
                inFlight.remove(key, gate)
            }
            return gate.await()
        }
    }

    private suspend fun loadSmall(obj: CameraObjectEntity, key: String): File? {
        if (connection.currentClient() == null) return null
        var bytes: ByteArray? = null
        var firstError: Throwable? = null
        try {
            bytes = scheduler.submit(PtpScheduler.PRIORITY_VISIBLE_THUMB) { client -> client.getThumb(obj.handle) }.awaitOrCancel()
            if (bytes.isEmpty()) bytes = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            firstError = e
        }
        if (bytes == null) {
            try {
                bytes = scheduler.submit(PtpScheduler.PRIORITY_VISIBLE_THUMB) { client -> client.getLargeThumbnail(obj.handle) }.awaitOrCancel()
                if (bytes.isEmpty()) bytes = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                firstError = firstError ?: e
            }
        }
        if (bytes == null || bytes.isEmpty()) {
            failures.merge(key, 1, Int::plus)
            if (firstError !is IOException || firstError !is PtpException) {
                log.w(TAG, "缩略图获取失败 handle=${obj.handle} ${obj.filename}: ${firstError?.message}")
            }
            return null
        }
        return cache.put(key, false, bytes)
    }

    private suspend fun loadLarge(obj: CameraObjectEntity, key: String): File? {
        if (connection.currentClient() == null) return null
        var bytes: ByteArray? = null
        var firstError: Throwable? = null
        try {
            bytes = scheduler.submit(PtpScheduler.PRIORITY_PREVIEW) { client -> client.getLargeThumbnail(obj.handle) }.awaitOrCancel()
            if (bytes.isEmpty()) bytes = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            firstError = e
        }
        if (bytes == null) {
            try {
                bytes = scheduler.submit(PtpScheduler.PRIORITY_PREVIEW) { client -> client.getThumb(obj.handle) }.awaitOrCancel()
                if (bytes.isEmpty()) bytes = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                firstError = firstError ?: e
            }
        }
        if (bytes == null || bytes.isEmpty()) {
            failures.merge(key, 1, Int::plus)
            log.w(TAG, "预览图获取失败 handle=${obj.handle} ${obj.filename}: ${firstError?.message}")
            return null
        }
        return cache.put(key, true, bytes)
    }

    /**
     * Cancelling the waiting coroutine cancels the queued scheduler job too, so fast grid flings
     * and rapid preview swipes do not leave off-screen thumbnail requests clogging the PTP channel.
     */
    private suspend fun <T> Deferred<T>.awaitOrCancel(): T = try {
        await()
    } catch (e: CancellationException) {
        cancel()
        throw e
    }

    companion object {
        private const val TAG = "Thumbs"
    }
}