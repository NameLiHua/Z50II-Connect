package com.z50iiconnect.app.data

import android.content.Context
import android.util.LruCache
import com.z50iiconnect.ptp.logic.Sha256
import java.io.File

/**
 * Durable on-disk thumbnail cache keyed by camera + card + logical fingerprint (filename+size),
 * never by PTP handle, so reconnects, card rewrites and handle reuse keep cache hits valid.
 * A small in-memory LRU of resolved File references avoids repeated disk stat calls while
 * scrolling; decoded bitmaps are additionally memory-cached by Coil.
 */
class ThumbCache(context: Context) {
    private val dir = File(context.applicationContext.cacheDir, "thumbs_v2").apply { mkdirs() }
    private val cacheLock = Any()
    private val memory = LruCache<String, File>(512)

    private fun memKey(key: String, large: Boolean) = (if (large) "l:" else "s:") + key

    fun keyFor(cameraKey: String, storageId: Long, fingerprint: String): String =
        Sha256.hex("$cameraKey|$storageId|$fingerprint").take(32)

    fun file(key: String, large: Boolean): File = File(dir, key + if (large) "_l.jpg" else "_s.jpg")

    fun get(key: String, large: Boolean): File? {
        val mk = memKey(key, large)
        memory.get(mk)?.let { f -> if (f.exists() && f.length() > 0L) return f else memory.remove(mk) }
        val f = file(key, large)
        if (!f.exists() || f.length() <= 0L) return null
        // Touch for LRU ordering; cheap metadata op.
        f.setLastModified(System.currentTimeMillis())
        memory.put(mk, f)
        return f
    }

    fun put(key: String, large: Boolean, bytes: ByteArray): File {
        val target = file(key, large)
        synchronized(cacheLock) {
            val tmp = File(dir, target.name + ".tmp")
            tmp.writeBytes(bytes)
            if (target.exists()) target.delete()
            if (!tmp.renameTo(target)) {
                target.writeBytes(bytes)
                tmp.delete()
            }
        }
        memory.put(memKey(key, large), target)
        maybePrune()
        return target
    }

    fun totalBytes(): Long = synchronized(cacheLock) {
        dir.listFiles()?.sumOf { it.length() } ?: 0L
    }

    fun clear() {
        memory.evictAll()
        synchronized(cacheLock) {
            dir.listFiles()?.forEach { runCatching { it.delete() } }
        }
    }

    private fun maybePrune() {
        synchronized(cacheLock) {
            val files = dir.listFiles()?.filter { it.isFile } ?: return
            val total = files.sumOf { it.length() }
            if (total <= MAX_BYTES) return
            var current = total
            val target = (MAX_BYTES * 0.8).toLong()
            files.sortedBy { it.lastModified() }.forEach { f ->
                if (current > target) {
                    val len = f.length()
                    if (f.delete()) current -= len
                }
            }
        }
    }

    companion object {
        const val MAX_BYTES: Long = 450L * 1024 * 1024
    }
}