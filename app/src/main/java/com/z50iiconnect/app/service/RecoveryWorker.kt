package com.z50iiconnect.app.service

import android.content.Context
import androidx.core.app.NotificationManagerCompat
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.z50iiconnect.app.AppGraph
import java.util.concurrent.TimeUnit

/**
 * System-hosted periodic watchdog. Android force-stops background launches after a process kill, so
 * this worker cannot silently reconnect the camera; what it can and does is check Room for pending
 * work and post a recovery reminder. Tapping it opens the app, which resumes every task from its
 * persisted committedOffset. If the process was only reclaimed (not force-stopped) the sticky
 * TransferService restarts by itself and resumes without user action.
 */
class RecoveryWorker(appContext: Context, params: WorkerParameters) : CoroutineWorker(appContext, params) {
    override suspend fun doWork(): Result {
        return try {
            val graph = AppGraph.get(applicationContext)
            val pending = graph.db.transferDao().countPending()
            val failed = graph.db.transferDao().countFailed()
            val live = graph.settings.current.liveModeEnabled
            if ((pending > 0 || live) && !graph.connection.isConnected()) {
                if (NotificationManagerCompat.from(applicationContext).areNotificationsEnabled()) {
                    Notifications.recovery(applicationContext, pending, live)
                }
                graph.log.i("Recovery", "系统看门狗：pending=$pending failed=$failed live=$live，已提醒用户恢复")
            }
            Result.success()
        } catch (_: Throwable) {
            Result.success()
        }
    }

    companion object {
        private const val UNIQUE_NAME = "z50ii_recovery_watchdog"

        fun schedule(context: Context) {
            runCatching {
                val request = PeriodicWorkRequestBuilder<RecoveryWorker>(15, TimeUnit.MINUTES).build()
                WorkManager.getInstance(context.applicationContext)
                    .enqueueUniquePeriodicWork(UNIQUE_NAME, ExistingPeriodicWorkPolicy.KEEP, request)
            }
        }
    }
}