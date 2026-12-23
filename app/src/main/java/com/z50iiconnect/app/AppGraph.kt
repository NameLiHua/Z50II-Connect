package com.z50iiconnect.app

import android.content.Context
import com.z50iiconnect.app.data.AppDatabase
import com.z50iiconnect.app.data.DiagnosticLog
import com.z50iiconnect.app.data.SettingsStore
import com.z50iiconnect.app.data.ThumbCache
import com.z50iiconnect.app.ptp.ConnectionManager
import com.z50iiconnect.app.ptp.IndexRepository
import com.z50iiconnect.app.ptp.PtpScheduler
import com.z50iiconnect.app.ptp.ThumbRepository
import com.z50iiconnect.app.ptp.WifiBinder
import com.z50iiconnect.app.service.TransferService
import com.z50iiconnect.app.transfer.LiveCaptureEngine
import com.z50iiconnect.app.transfer.TransferManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Process-wide dependency graph. Deliberately lightweight: one Room DB and plain singletons. */
class AppGraph private constructor(context: Context) {
    val appContext: Context = context.applicationContext
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    val db: AppDatabase = AppDatabase.get(appContext)
    val settings = SettingsStore(appContext)
    val log = DiagnosticLog(appContext) { settings.current.diagnosticsEnabled }
    val thumbCache = ThumbCache(appContext)
    val wifiBinder = WifiBinder(appContext)
    val connection = ConnectionManager(appContext, db, settings, log, wifiBinder)
    val scheduler = PtpScheduler { connection.currentClient() }
    val thumbs = ThumbRepository(connection, scheduler, thumbCache, log)
    val transfer = TransferManager(appContext, db, connection, scheduler, settings, log, thumbCache)
    val index = IndexRepository(db, connection, scheduler, log) { cameraKey, storageId, handle ->
        transfer.watchNewHandle(cameraKey, storageId, handle)
    }
    val live = LiveCaptureEngine(db, connection, scheduler, transfer, settings, log)

    init {
        transfer.requestForegroundService = { TransferService.start(appContext) }
        connection.onConnected = { connected ->
            log.i("App", "相机已就绪：${connected.cameraName} @ ${connected.host}")
            transfer.resumePending()
            if (settings.current.liveModeEnabled) live.resumeIfEnabled()
            if (db.transferDao().countPending() > 0) TransferService.start(appContext)
        }
        connection.onDisconnected = {
            log.i("App", "连接已断开，传输队列保留在本地等待续传")
        }
    }

    fun onAppForeground() {
        transfer.resumePending()
        if (settings.current.liveModeEnabled) {
            live.resumeIfEnabled()
            TransferService.start(appContext)
        }
        scope.launch {
            delay(350)
            if (db.transferDao().countPending() > 0) TransferService.start(appContext)
        }
    }

    companion object {
        @Volatile
        private var instance: AppGraph? = null

        fun get(context: Context): AppGraph = instance ?: synchronized(this) {
            instance ?: AppGraph(context.applicationContext).also { instance = it }
        }
    }
}