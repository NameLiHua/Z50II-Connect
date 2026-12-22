package com.z50iiconnect.app.ui

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.PhotoLibrary
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.VideoLibrary
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.z50iiconnect.app.BuildConfig
import com.z50iiconnect.app.data.TaskStatus
import com.z50iiconnect.app.data.TransferTaskEntity
import com.z50iiconnect.app.ptp.ConnectionState
import com.z50iiconnect.app.ptp.SmartPairingState
import com.z50iiconnect.app.ui.theme.Amber
import com.z50iiconnect.app.ui.theme.Ink
import com.z50iiconnect.app.ui.theme.OkGreen
import com.z50iiconnect.app.ui.theme.Surface1
import com.z50iiconnect.app.ui.theme.Surface2
import com.z50iiconnect.app.ui.theme.TextMuted
import com.z50iiconnect.app.ui.theme.TrackColor
import com.z50iiconnect.app.ui.theme.WarnRed
import com.z50iiconnect.app.ui.theme.Z50Theme

enum class AppTab(val label: String, val icon: ImageVector) {
    BROWSE("浏览", Icons.Rounded.PhotoLibrary),
    LOCKED("锁定", Icons.Rounded.Lock),
    LIVE("即拍", Icons.Rounded.Bolt),
    VIDEO("视频", Icons.Rounded.VideoLibrary),
    SETTINGS("设置", Icons.Rounded.Settings),
}

fun tabsForStage(stage: Int): List<AppTab> = when {
    stage >= 3 -> listOf(AppTab.BROWSE, AppTab.LOCKED, AppTab.LIVE, AppTab.VIDEO, AppTab.SETTINGS)
    stage >= 25 -> listOf(AppTab.BROWSE, AppTab.LOCKED, AppTab.VIDEO, AppTab.SETTINGS)
    stage >= 2 -> listOf(AppTab.BROWSE, AppTab.LOCKED, AppTab.SETTINGS)
    else -> listOf(AppTab.BROWSE, AppTab.SETTINGS)
}

@Composable
fun AppRoot(vm: MainViewModel) {
    val context = LocalContext.current
    val state by vm.connectionState.collectAsStateWithLifecycle()
    val runtime by vm.runtime.collectAsStateWithLifecycle()
    val summary by vm.summary.collectAsStateWithLifecycle()
    val settings by vm.settings.collectAsStateWithLifecycle()
    val live by vm.liveState.collectAsStateWithLifecycle()
    val pairing by vm.pairing.collectAsStateWithLifecycle()

    var tabName by rememberSaveable { mutableStateOf(AppTab.BROWSE.name) }
    var showQueue by remember { mutableStateOf(false) }
    val tabs = remember { tabsForStage(BuildConfig.STAGE) }
    val selectedTab = tabs.firstOrNull { it.name == tabName } ?: AppTab.BROWSE

    // Foreground resume hook (keeps queue/live engine consistent after returning from background).
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val obs = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_START) vm.onAppForeground()
        }
        lifecycleOwner.lifecycle.addObserver(obs)
        onDispose { lifecycleOwner.lifecycle.removeObserver(obs) }
    }

    // Toast for user-facing operation results emitted by the ViewModel.
    LaunchedEffect(Unit) {
        vm.messages.collect { msg ->
            Toast.makeText(context, msg, Toast.LENGTH_SHORT).show()
        }
    }

    // Ask for notification permission once (Android 13+) so transfer / live progress is visible.
    // Also silently try the last successful hotspot camera once per launch when auto-reconnect is on.
    var autoTried by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (!autoTried) {
            autoTried = true
            if (state is ConnectionState.Disconnected && settings.autoReconnect && settings.lastHost.isNotBlank()) {
                vm.tryAutoConnect()
            }
        }
    }
    val notifLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        vm.refreshDoctor()
        if (!granted) {
            Toast.makeText(context, "未允许通知：前台传输仍会继续，但通知栏不显示进度；可在系统设置中开启。", Toast.LENGTH_LONG).show()
        }
    }
    LaunchedEffect(Unit) {
        if (Build.VERSION.SDK_INT >= 33) {
            val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
            if (!granted) notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    val showConnect = state is ConnectionState.Disconnected || state is ConnectionState.Failed || state is ConnectionState.Preparing

    if (showConnect) {
        // The connect screen sits outside the Scaffold, so it must carry its own opaque theme background
        // and content color; otherwise the Activity window background shows through and default text
        // (black in the light theme) can land on a dark window.
        Surface(
            modifier = Modifier.fillMaxSize(),
            color = MaterialTheme.colorScheme.background,
            contentColor = MaterialTheme.colorScheme.onBackground,
        ) {
            Box(
                modifier = Modifier.fillMaxSize().safeDrawingPadding(),
                contentAlignment = Alignment.TopCenter,
            ) {
                ConnectScreen(vm = vm)
            }
        }
        return
    }

    Scaffold(
        modifier = Modifier.fillMaxSize(),
        containerColor = MaterialTheme.colorScheme.background,
        contentWindowInsets = WindowInsets.safeDrawing,
        bottomBar = {
            Column {
                if (runtime.running || runtime.waitingForCamera || runtime.paused || summary.pending > 0) {
                    MiniTransferBar(runtime = runtime, pending = summary.pending, failed = summary.failed, onClick = { showQueue = true })
                }
                NavigationBar(containerColor = Surface1, tonalElevation = 0.dp) {
                    for (tab in tabs) {
                        val sel = tab == selectedTab
                        NavigationBarItem(
                            selected = sel,
                            onClick = { tabName = tab.name },
                            icon = { Icon(tab.icon, null, modifier = Modifier.size(21.dp)) },
                            label = { Text(tab.label, fontSize = 10.sp, fontWeight = if (sel) FontWeight.Bold else FontWeight.Normal) },
                            colors = NavigationBarItemDefaults.colors(
                                selectedIconColor = Ink,
                                selectedTextColor = Amber,
                                indicatorColor = Amber,
                                unselectedIconColor = TextMuted,
                                unselectedTextColor = TextMuted,
                            ),
                        )
                    }
                }
            }
        },
    ) { inner ->
        Column(Modifier.fillMaxSize().padding(inner)) {
            if (state is ConnectionState.Reconnecting) {
                ReconnectBanner(state as ConnectionState.Reconnecting, onCancel = { vm.disconnect() })
            }
            if (pairing.running || pairing.done || pairing.error) {
                PairingBanner(
                    pairing = pairing,
                    onRetry = { vm.pairCamera() },
                    onDismiss = { vm.clearPairingState() },
                )
            }
            Box(Modifier.fillMaxSize()) {
                when (selectedTab) {
                    AppTab.BROWSE -> LibraryScreen(vm)
                    AppTab.LOCKED -> LockedScreen(vm)
                    AppTab.LIVE -> LiveScreen(vm)
                    AppTab.VIDEO -> VideoScreen(vm)
                    AppTab.SETTINGS -> SettingsScreen(vm)
                }
            }
        }
    }

    if (showQueue) {
        QueueSheet(vm = vm, onClose = { showQueue = false })
    }
}

@Composable
private fun PairingBanner(pairing: SmartPairingState, onRetry: () -> Unit, onDismiss: () -> Unit) {
    val accent = when {
        pairing.error -> WarnRed
        pairing.done -> OkGreen
        else -> Amber
    }
    val background = accent.copy(alpha = 0.14f)
    Surface(color = background, contentColor = accent, modifier = Modifier.fillMaxWidth()) {
        Row(
            Modifier.padding(start = 12.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (pairing.running) {
                CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 2.dp, color = Amber)
                Spacer(Modifier.width(8.dp))
            }
            Column(Modifier.weight(1f)) {
                Text(
                    when {
                        pairing.running -> "正在完成相机配对（解决停在连接向导）"
                        pairing.done -> "相机配对完成"
                        else -> "相机配对未完成"
                    },
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                )
                if (pairing.message.isNotBlank()) {
                    Text(pairing.message, color = TextMuted, fontSize = 10.sp, lineHeight = 14.sp)
                }
            }
            if (pairing.error) {
                TextButton(onClick = onRetry, contentPadding = PaddingValues(horizontal = 8.dp)) {
                    Text("重试", color = Amber, fontSize = 11.sp)
                }
            }
            if (!pairing.running) {
                TextButton(onClick = onDismiss, contentPadding = PaddingValues(horizontal = 8.dp)) {
                    Text("关闭", color = TextMuted, fontSize = 11.sp)
                }
            }
        }
    }
}

@Composable
private fun ReconnectBanner(state: ConnectionState.Reconnecting, onCancel: () -> Unit) {
    Surface(color = Amber.copy(alpha = 0.14f), contentColor = Amber, modifier = Modifier.fillMaxWidth()) {
        Row(Modifier.padding(start = 12.dp, end = 4.dp, top = 6.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 2.dp, color = Amber)
            Spacer(Modifier.width(8.dp))
            Column(Modifier.weight(1f)) {
                Text("连接中断 · 正在自动重连（第 ${state.attempt} 次）", fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                Text("队列与即拍监听已保留，重连后从断点继续；现在可浏览本地已缓存索引。", color = TextMuted, fontSize = 10.sp, lineHeight = 14.sp)
            }
            TextButton(onClick = onCancel, contentPadding = PaddingValues(horizontal = 8.dp)) {
                Text("断开", color = Amber, fontSize = 11.sp)
            }
        }
    }
}

@Composable
private fun MiniTransferBar(runtime: com.z50iiconnect.app.transfer.TransferRuntimeState, pending: Int, failed: Int, onClick: () -> Unit) {
    Surface(color = Surface2, modifier = Modifier.fillMaxWidth().clickable(onClick = onClick)) {
        Column(Modifier.fillMaxWidth()) {
            Row(Modifier.padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                if (runtime.running) {
                    CircularProgressIndicator(Modifier.size(13.dp), strokeWidth = 2.dp, color = Amber)
                    Spacer(Modifier.width(8.dp))
                    Text(
                        "正在传输 ${runtime.activeName.ifBlank { "…" }} ${(runtime.activeProgress * 100).toInt()}%" +
                            " · ${formatSpeed(runtime.speedBytesPerSec)} · 剩 ${formatEta(runtime.etaSeconds)}",
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                } else if (runtime.paused) {
                    Text("传输已暂停 · $pending 项待传", fontSize = 12.sp, color = Amber, modifier = Modifier.weight(1f))
                } else if (runtime.waitingForCamera) {
                    CircularProgressIndicator(Modifier.size(13.dp), strokeWidth = 2.dp, color = Amber)
                    Spacer(Modifier.width(8.dp))
                    Text("等待相机重连 · $pending 项待传，队列已保留", fontSize = 12.sp, color = Amber, modifier = Modifier.weight(1f))
                } else {
                    Text("传输队列 · $pending 项待传" + if (failed > 0) " · $failed 项失败" else "", fontSize = 12.sp, modifier = Modifier.weight(1f))
                }
                Text("查看 ↑", color = Amber, fontSize = 11.sp, fontWeight = FontWeight.Medium)
            }
            if (runtime.running) {
                LinearProgressIndicator(
                    progress = { runtime.activeProgress.coerceIn(0f, 1f) },
                    modifier = Modifier.fillMaxWidth().height(2.dp),
                    color = Amber,
                    trackColor = TrackColor,
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun QueueSheet(vm: MainViewModel, onClose: () -> Unit) {
    val tasks by vm.tasks.collectAsStateWithLifecycle()
    val runtime by vm.runtime.collectAsStateWithLifecycle()
    val summary by vm.summary.collectAsStateWithLifecycle()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(
        onDismissRequest = onClose,
        sheetState = sheetState,
        containerColor = Surface1,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().heightIn(max = 640.dp).navigationBarsPadding().padding(horizontal = 16.dp).padding(bottom = 16.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("传输队列", fontWeight = FontWeight.Bold, fontSize = 18.sp)
                    Text(
                        when {
                            runtime.paused -> "已暂停 · 待传 ${summary.pending} 项，点继续从断点续传"
                            runtime.waitingForCamera -> "等待相机重新连接，连上后自动从断点续传"
                            runtime.running -> "正在传输 · ${runtime.activeName} ${(runtime.activeProgress * 100).toInt()}% · ${formatSpeed(runtime.speedBytesPerSec)} · 剩 ${formatEta(runtime.etaSeconds)}"
                            else -> "待传 ${summary.pending} · 失败 ${summary.failed} · 已完成 ${summary.completed}"
                        },
                        color = Amber,
                        fontSize = 12.sp,
                    )
                }
                if (summary.pending > 0 || runtime.paused) {
                    OutlinedButton(onClick = { vm.setQueuePaused(!vm.settings.value.queuePaused) }, contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp)) {
                        Text(if (runtime.paused) "继续" else "暂停", fontSize = 12.sp)
                    }
                    Spacer(Modifier.width(6.dp))
                }
                if (summary.pending > 0) {
                    OutlinedButton(onClick = { vm.cancelAllPending() }, contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp)) {
                        Text("全部取消", fontSize = 12.sp)
                    }
                    Spacer(Modifier.width(6.dp))
                }
                TextButton(onClick = onClose) { Text("关闭", color = Amber) }
            }
            Spacer(Modifier.height(8.dp))
            if (tasks.isEmpty()) {
                Text("还没有传输任务。在“浏览”页选择照片、在“锁定”页扫描锁定照片，或在“即拍”页开启即拍即传。", color = TextMuted, fontSize = 12.sp, lineHeight = 18.sp)
            } else {
                LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(bottom = 12.dp)) {
                    items(tasks, key = { it.id }) { task ->
                        QueueTaskRow(task, vm)
                    }
                }
            }
        }
    }
}

@Composable
private fun QueueTaskRow(task: TransferTaskEntity, vm: MainViewModel) {
    Surface(shape = RoundedCornerShape(10.dp), color = Surface2, modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.padding(horizontal = 10.dp, vertical = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(task.filename, fontWeight = FontWeight.Medium, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(
                        "${task.ext.uppercase()} · ${formatBytes(task.totalBytes)} · ${when (task.mode) { "LIVE" -> "即拍即传"; "LOCKED" -> "锁定"; "VIDEO" -> "视频下载"; else -> "浏览下载" }}",
                        color = TextMuted,
                        fontSize = 10.sp,
                    )
                }
                Pill(
                    statusLabel(task.status),
                    when (task.status) {
                        TaskStatus.COMPLETED -> OkGreen
                        TaskStatus.FAILED -> WarnRed
                        TaskStatus.CANCELLED -> TextMuted
                        else -> Amber
                    },
                )
            }
            if (task.status in TaskStatus.IN_PROGRESS) {
                Spacer(Modifier.height(5.dp))
                LinearProgressIndicator(
                    progress = { task.progress },
                    modifier = Modifier.fillMaxWidth().height(4.dp),
                    color = Amber,
                    trackColor = TrackColor,
                )
                Spacer(Modifier.height(3.dp))
                Text(
                    "${(task.progress * 100).toInt()}% · ${formatBytes(task.committedOffset)} / ${formatBytes(task.totalBytes)}" + if (task.attempts > 0) " · 重试 ${task.attempts}/5" else "",
                    color = TextMuted,
                    fontSize = 10.sp,
                )
                if (!task.error.isNullOrBlank()) {
                    Text("上次中断：${task.error}", color = TextMuted, fontSize = 10.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            } else if (task.status == TaskStatus.FAILED) {
                Spacer(Modifier.height(3.dp))
                Text(task.error ?: "未知错误", color = WarnRed, fontSize = 10.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            } else if (task.status == TaskStatus.COMPLETED && task.deleteAfterTransfer) {
                Spacer(Modifier.height(3.dp))
                Text(
                    when {
                        task.deleteDone -> "已保存 · 已删除相机原片"
                        task.deleteError != null -> "已保存手机；删除相机原片失败：${task.deleteError}"
                        else -> "已保存手机 · 等待删除相机原片"
                    },
                    color = if (task.deleteError != null) WarnRed else OkGreen,
                    fontSize = 10.sp,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                when (task.status) {
                    TaskStatus.FAILED -> TextButton(onClick = { vm.retryTask(task.id) }, contentPadding = PaddingValues(horizontal = 8.dp, vertical = 0.dp)) {
                        Text("重试", fontSize = 11.sp)
                    }
                    TaskStatus.QUEUED, TaskStatus.PARTIAL, TaskStatus.WAITING_RETRY, TaskStatus.VERIFYING -> TextButton(onClick = { vm.cancelTask(task.id) }, contentPadding = PaddingValues(horizontal = 8.dp, vertical = 0.dp)) {
                        Text("取消此任务", fontSize = 11.sp, color = TextMuted)
                    }
                    else -> Unit
                }
            }
        }
    }
}