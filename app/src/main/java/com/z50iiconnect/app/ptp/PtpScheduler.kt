package com.z50iiconnect.app.ptp

import com.z50iiconnect.ptp.PtpIpClient
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Deferred
import java.io.IOException
import java.util.PriorityQueue
import java.util.concurrent.atomic.AtomicLong

/**
 * Single-worker priority scheduler in front of the camera's single PTP command channel.
 *
 * Transfers submit one chunk per job, so visible thumbnails (priority 1/2) can slip in between
 * chunks instead of waiting for a whole 40 MiB NEF to finish. Background indexing runs at the
 * lowest priority and only executes when no user-visible request is waiting.
 */
class PtpScheduler(private val clientProvider: () -> PtpIpClient?) {
    private data class Job<T>(
        val priority: Int,
        val seq: Long,
        val action: (PtpIpClient) -> T,
        val result: CompletableDeferred<T>,
    )

    private val lock = Object()
    private val queue = PriorityQueue<Job<*>>(compareBy<Job<*>> { it.priority }.thenBy { it.seq })
    private val seq = AtomicLong(0)
    private var worker: Thread? = null

    fun <T> submit(priority: Int, action: (PtpIpClient) -> T): Deferred<T> {
        val deferred = CompletableDeferred<T>()
        synchronized(lock) {
            queue.add(Job(priority, seq.incrementAndGet(), action, deferred))
            if (worker == null || worker?.isAlive != true) {
                worker = Thread({ loop() }, "ptp-scheduler").apply {
                    isDaemon = true
                    start()
                }
            }
            lock.notifyAll()
        }
        return deferred
    }

    @Suppress("UNCHECKED_CAST")
    private fun loop() {
        while (true) {
            val job: Job<Any?> = synchronized(lock) {
                while (queue.isEmpty()) {
                    try {
                        lock.wait()
                    } catch (_: InterruptedException) {
                    }
                }
                queue.poll() as Job<Any?>
            }
            if (job.result.isCancelled) continue
            val client = clientProvider()
            if (client == null || client.isClosed) {
                job.result.completeExceptionally(IOException("相机未连接"))
                continue
            }
            try {
                job.result.complete(job.action(client))
            } catch (t: Throwable) {
                if (!job.result.isCancelled) job.result.completeExceptionally(t)
            }
        }
    }

    companion object {
        const val PRIORITY_TRANSFER = 0
        const val PRIORITY_VISIBLE_THUMB = 1
        const val PRIORITY_PREVIEW = 2
        const val PRIORITY_INDEX = 3
        const val PRIORITY_PROTECTION = 4
        const val PRIORITY_LIVE_POLL = 2
    }
}