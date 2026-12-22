package com.z50iiconnect.app.transfer

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import com.z50iiconnect.ptp.logic.MediaCollection
import com.z50iiconnect.ptp.logic.MediaKinds
import java.io.File
import java.io.IOException

/**
 * Publishes a verified .part file into the shared media library with the IS_PENDING protocol:
 * other apps never see a half-written photo/video, and a failure removes the pending row.
 */
object MediaPublisher {
    fun publish(context: Context, partFile: File, filename: String, ext: String): String {
        val resolver = context.contentResolver
        val mime = MediaKinds.mimeType(ext)
        val relativeDir = MediaKinds.relativeDir(ext)
        val collection = when (MediaKinds.mediaStoreCollection(ext)) {
            MediaCollection.IMAGES -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            MediaCollection.VIDEO -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            MediaCollection.DOWNLOADS -> MediaStore.Downloads.EXTERNAL_CONTENT_URI
        }
        val safeName = filename.ifBlank { "Z50II_${System.currentTimeMillis()}.${ext.lowercase()}" }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativeDir)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, values) ?: throw IOException("无法在系统媒体库创建条目（$relativeDir/$safeName）")
        try {
            val out = resolver.openOutputStream(uri) ?: throw IOException("无法打开媒体库输出流")
            out.use { os ->
                partFile.inputStream().use { input ->
                    val buf = ByteArray(256 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        os.write(buf, 0, n)
                    }
                    os.flush()
                }
            }
            val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            resolver.update(uri, done, null, null)
            return uri.toString()
        } catch (e: Throwable) {
            runCatching { resolver.delete(uri, null, null) }
            if (e is IOException) throw e
            throw IOException("写入系统媒体库失败：${e.javaClass.simpleName}: ${e.message}", e)
        }
    }

    fun displayPath(ext: String, filename: String): String {
        val base = Environment.DIRECTORY_PICTURES
        val top = when (MediaKinds.mediaStoreCollection(ext)) {
            MediaCollection.IMAGES -> base
            MediaCollection.VIDEO -> Environment.DIRECTORY_MOVIES
            MediaCollection.DOWNLOADS -> Environment.DIRECTORY_DOWNLOADS
        }
        val sub = MediaKinds.relativeDir(ext).substringAfter('/')
        return "$top/$sub/$filename"
    }
}