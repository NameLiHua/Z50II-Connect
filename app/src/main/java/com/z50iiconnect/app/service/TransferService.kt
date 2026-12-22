package com.z50iiconnect.app.service

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.z50iiconnect.app.AppGraph
import com.z50iiconnect.app.data.SettingsStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch

/**
 * Foreground host for the durable transfer worker and live capture monitor.
 *
 * START_STICKY lets the system recreate the service after low-memory process death: on restart it
 * reloads pending tasks from Room, tries the remembered hotspot camera, resumes the LiveSeen
 * baseline if live mode was on, and the worker continues from each task's committedOffset.
 */
class TransferService : Service() {
    private lateinit var graph: AppGraph
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var collectJob: Job? = null
    private var idleJob: Job? = null

    override fun onCreate() {
        super.onCreate()
        graph = AppGraph.get(this)
        Notifications.createChannels(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = Notifications.ongoing(this, "Z50II Connect", "正在初始化传输服务…", null, true)
        ServiceCompat.startForeground(
            this,
            Notifications.ID_ONGOING,
            notification,
            ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
        )
        graph = AppGraph.get(this)
        graph.log.i("Service", "前台服务启动（sticky=START_STICKY）")
        graph.transfer.resumePending()
        if (graph.settings.current.liveModeEnabled) {
            graph.live.resumeIfEnabled()
        }
        ensureCollecting()
        scope.launch {
            delay(300)
            maybeAutoConnect()
        }
        return START_STICKY
    }

    private suspend fun maybeAutoConnect() {
        val s = graph.settings.current
        if (graph.connection.isConnected()) return
        if (!s.autoReconnect) return
        val pending = graph.db.transferDao().countPending()
        if (pending == 0 && !s.liveModeEnabled) return
        if (s.lastTopology == SettingsStore.TOPOLOGY_HOTSPOT && s.lastHost.isNotBlank()) {
            graph.connection.tryAutoConnect()
        }
    }

    private fun ensureCollecting() {
        if (collectJob?.isActive == true) return
        collectJob = scope.launch {
            combine(graph.transfer.summaryFlow(), graph.live.state) { summary, live -> summary to live }
                .collect { (summary, live) ->
                    val rt = summary.runtime
                    var title = "Z50II Connect"
                    var text = "传输服务运行中"
                    var percent: Int? = null
                    var indeterminate = false
                    when {
                        rt.running && rt.activeTaskId != null && rt.activeMode == "LIVE" -> {
                            title = if (live.active) "即拍即传 · 正在传输" else "Z50II Connect 正在传输"
                            val p = (rt.activeProgress * 100).toInt()
                            text = "${rt.activeName} $p% · 队列 ${summary.pending} 项 · 已发现新照片 ${live.detected} 张"
                            percent = p
                        }
                        live.active -> {
                            title = if (live.paused) "即拍即传 · 等待相机重连" else "即拍即传监听中"
                            text = "${live.lastMessage.ifBlank { "等待新照片" }} · 已发现 ${live.detected} 张"
                            indeterminate = live.paused
                        }
                        rt.running && rt.activeTaskId != null -> {
                            title = "Z50II Connect 正在传输"
                            val p = (rt.activeProgress * 100).toInt()
                            text = "${rt.activeName} $p% · 队列 ${summary.pending} 项" +
                                (if (summary.failed > 0) " · 失败 ${summary.failed} 项" else "")
                            percent = p
                        }
                        rt.waitingForCamera || summary.pending > 0 -> {
                            title = "等待相机连接后继续传输"
                            text = "${rt.message.ifBlank { "队列 ${summary.pending} 项已安全保存，重新连接相机后自动从断点续传" }}"
                        }
                        rt.running -> {
                            title = "Z50II Connect"
                            text = rt.message.ifBlank { "准备下一项传输…" }
                            indeterminate = true
                        }
                        summary.failed > 0 -> {
                            title = "有 ${summary.failed} 项传输失败"
                            text = "打开应用可在“浏览 / 设置”的传输队列里查看原因并重试，其余任务不受影响。"
                        }
                        else -> {
                            title = "Z50II Connect"
                            text = "传输完成"
                        }
                    }
                    val nm = getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
                    runCatching {
                        nm.notify(
                            Notifications.ID_ONGOING,
                            Notifications.ongoing(this@TransferService, title, text, percent, indeterminate),
                        )
                    }
                    val idle = !live.active && !rt.running && !rt.waitingForCamera && summary.pending == 0
                    if (idle) scheduleIdleStop() else {
                        idleJob?.cancel()
                        idleJob = null
                    }
                }
        }
    }

    private fun scheduleIdleStop() {
        if (idleJob?.isActive == true) return
        idleJob = scope.launch {
            delay(3_500)
            val live = graph.live.state.value
            val rt = graph.transfer.runtime.value
            val pending = runCatching { graph.db.transferDao().countPending() }.getOrDefault(0)
            if (!live.active && !rt.running && !rt.waitingForCamera && pending == 0) {
                graph.log.i("Service", "队列空闲，前台服务自行停止")
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        fun start(context: Context) {
            runCatching {
                ContextCompat.startForegroundService(context.applicationContext, Intent(context.applicationContext, TransferService::class.java))
            }
        }
    }
}