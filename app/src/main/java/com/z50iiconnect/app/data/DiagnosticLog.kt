package com.z50iiconnect.app.data

import android.content.Context
import android.util.Log
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Rolling on-device diagnostic log. Redacted by construction: callers only pass event summaries,
 * errors and addresses, never credentials or photo contents.
 */
class DiagnosticLog(context: Context, private val enabled: () -> Boolean) {
    private val file = File(context.applicationContext.filesDir, "diagnostics.log")
    private val lock = Any()
    private val timeFormat = SimpleDateFormat("MM-dd HH:mm:ss.SSS", Locale.US)

    fun i(tag: String, message: String) {
        Log.i("Z50II/$tag", message)
        write("I", tag, message)
    }

    fun w(tag: String, message: String) {
        Log.w("Z50II/$tag", message)
        write("W", tag, message)
    }

    fun e(tag: String, message: String, error: Throwable? = null) {
        val detail = if (error == null) message else "$message | ${error.javaClass.simpleName}: ${error.message}"
        Log.e("Z50II/$tag", detail)
        write("E", tag, detail)
    }

    private fun write(level: String, tag: String, message: String) {
        if (!enabled()) return
        synchronized(lock) {
            try {
                val line = "${timeFormat.format(Date())} $level/$tag $message\n"
                file.appendText(line)
                if (file.length() > 300_000L) {
                    val kept = file.readLines().takeLast(1500)
                    file.writeText(kept.joinToString("\n", postfix = "\n"))
                }
            } catch (_: Throwable) {
            }
        }
    }

    fun readTail(maxLines: Int = 300): String = synchronized(lock) {
        try {
            if (!file.exists()) return "暂无诊断日志"
            val lines = file.readLines()
            lines.takeLast(maxLines).joinToString("\n").ifBlank { "暂无诊断日志" }
        } catch (e: Throwable) {
            "读取日志失败：${e.message}"
        }
    }

    fun clear() {
        synchronized(lock) { runCatching { file.writeText("") } }
    }

    fun sizeBytes(): Long = synchronized(lock) { if (file.exists()) file.length() else 0L }
}