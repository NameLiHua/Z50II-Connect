package com.z50iiconnect.app.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import com.z50iiconnect.app.R
import com.z50iiconnect.app.ui.MainActivity

object Notifications {
    const val CHANNEL_ONGOING = "z50ii_ongoing"
    const val CHANNEL_ALERTS = "z50ii_alerts"
    const val ID_ONGOING = 1001
    const val ID_RECOVERY = 1002

    fun createChannels(context: Context) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val ongoing = NotificationChannel(CHANNEL_ONGOING, "传输与即拍即传", NotificationManager.IMPORTANCE_LOW).apply {
            description = "显示前台传输进度与即拍即传监听状态"
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        val alerts = NotificationChannel(CHANNEL_ALERTS, "传输恢复提醒", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "进程被回收后提示有待续传任务"
        }
        nm.createNotificationChannel(ongoing)
        nm.createNotificationChannel(alerts)
    }

    private fun contentIntent(context: Context): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    fun ongoing(context: Context, title: String, text: String, progressPercent: Int?, indeterminate: Boolean): Notification {
        val builder = NotificationCompat.Builder(context, CHANNEL_ONGOING)
            .setSmallIcon(R.drawable.ic_stat_camera)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(contentIntent(context))
        if (indeterminate) {
            builder.setProgress(0, 0, true)
        } else if (progressPercent != null) {
            builder.setProgress(100, progressPercent.coerceIn(0, 100), false)
        }
        return builder.build()
    }

    fun recovery(context: Context, pending: Int, liveEnabled: Boolean) {
        val text = buildString {
            if (pending > 0) append("有 $pending 项传输任务等待从断点继续。")
            if (liveEnabled) append("即拍即传仍处于开启状态。")
            append("点按打开 Z50II Connect，连接相机后自动续传。")
        }
        val n = NotificationCompat.Builder(context, CHANNEL_ALERTS)
            .setSmallIcon(R.drawable.ic_stat_camera)
            .setContentTitle("Z50II Connect 有任务等待恢复")
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .setContentIntent(contentIntent(context))
            .build()
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        runCatching { nm.notify(ID_RECOVERY, n) }
    }
}