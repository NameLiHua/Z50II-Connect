package com.z50iiconnect.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.z50iiconnect.app.data.CameraObjectEntity
import com.z50iiconnect.app.data.ObjectKeys
import com.z50iiconnect.app.data.TaskStatus
import com.z50iiconnect.app.ptp.ConnectionState
import com.z50iiconnect.app.ui.theme.AccentGradientEnd
import com.z50iiconnect.app.ui.theme.AccentGradientStart
import com.z50iiconnect.app.ui.theme.Amber
import com.z50iiconnect.app.ui.theme.Ink
import com.z50iiconnect.app.ui.theme.OkGreen
import com.z50iiconnect.app.ui.theme.Surface2
import com.z50iiconnect.app.ui.theme.TextMuted
import com.z50iiconnect.app.ui.theme.WarnRed
import java.io.File

@Composable
fun LockedScreen(vm: MainViewModel, modifier: Modifier = Modifier) {
    val settings by vm.settings.collectAsStateWithLifecycle()
    val conn by vm.connectionState.collectAsStateWithLifecycle()
    val locked by vm.lockedState.collectAsStateWithLifecycle()
    val protectedObjects by vm.protectedObjects.collectAsStateWithLifecycle()
    val runtime by vm.runtime.collectAsStateWithLifecycle()
    val summary by vm.summary.collectAsStateWithLifecycle()
    val tasks by vm.tasks.collectAsStateWithLifecycle()
    val connected = conn is ConnectionState.Connected
    val importedCount = protectedObjects.count { it.imported }
    val pendingCount = protectedObjects.count { !it.imported }
    val photoCount = protectedObjects.count { !it.isVideo }
    val videoCount = protectedObjects.count { it.isVideo }
    val failedLocked = tasks.filter { it.mode == ObjectKeys.MODE_LOCKED && it.status == TaskStatus.FAILED }
    var previewKey by remember { mutableStateOf<String?>(null) }
    var confirmReset by remember { mutableStateOf(false) }
    var showSettings by remember { mutableStateOf(false) }

    // Let the transfer layer run its cheap incremental refresh only while this page is visible.
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> vm.setLockedPageVisible(true)
                Lifecycle.Event.ON_PAUSE -> vm.setLockedPageVisible(false)
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        if (lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
            vm.setLockedPageVisible(true)
        }
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            vm.setLockedPageVisible(false)
        }
    }
    val sortedProtected = remember(protectedObjects) {
        protectedObjects.sortedWith(
            compareByDescending<CameraObjectEntity> { it.captureTimeMs ?: 0L }.thenByDescending { it.handle },
        )
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp, 12.dp, 16.dp, 110.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        item {
            Text("锁定内容", fontSize = 22.sp, fontWeight = FontWeight.Bold)
        }

        // Compact summary + primary action; detailed knobs live in the collapsible settings card.
        item {
            ZCard(padding = PaddingValues(0.dp)) {
                Box(Modifier.fillMaxWidth()) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .size(170.dp)
                            .background(
                                Brush.radialGradient(
                                    listOf(AccentGradientEnd.copy(alpha = 0.12f), Color.Transparent),
                                ),
                                CircleShape,
                            ),
                    )
                    Column(Modifier.fillMaxWidth().padding(16.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
                                Box(Modifier.size(48.dp).border(1.dp, Amber.copy(alpha = 0.18f), CircleShape))
                                Box(
                                    modifier = Modifier
                                        .size(38.dp)
                                        .clip(CircleShape)
                                        .background(
                                            Brush.verticalGradient(
                                                listOf(
                                                    AccentGradientStart.copy(alpha = 0.5f),
                                                    AccentGradientEnd.copy(alpha = 0.22f),
                                                ),
                                            ),
                                        ),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(AppIcons.Lock, null, tint = Amber, modifier = Modifier.size(20.dp))
                                }
                            }
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text("锁定 ${protectedObjects.size} 项", fontWeight = FontWeight.Bold, fontSize = 17.sp)
                                Spacer(Modifier.height(2.dp))
                                Text(
                                    "照片 $photoCount · 视频 $videoCount · 待处理 $pendingCount · 已导入 $importedCount",
                                    color = TextMuted,
                                    fontSize = 11.sp,
                                    lineHeight = 16.sp,
                                )
                            }
                            InfoButton(
                                title = "下载",
                                text = "下载相机里所有锁定的照片和视频。\n\n首次使用会先完整核对一次相机并建立基线；之后直接读取本地缓存快速入队。",
                            )
                        }
                        if (summary.pending > 0 || runtime.running || runtime.waitingForCamera || runtime.paused) {
                            Spacer(Modifier.height(8.dp))
                            Text(
                                when {
                                    runtime.paused -> "队列已暂停（队列剩 ${summary.pending} 项）"
                                    runtime.waitingForCamera -> "队列剩 ${summary.pending} 项，等待相机重连后续传"
                                    runtime.running -> "正在传输：${runtime.activeName.ifBlank { "…" }} ${(runtime.activeProgress * 100).toInt()}%（剩 ${summary.pending} 项）"
                                    else -> "队列剩 ${summary.pending} 项"
                                },
                                color = Amber,
                                fontSize = 11.sp,
                            )
                        }
                        Spacer(Modifier.height(14.dp))
                        PrimaryGradientButton(
                            text = if (locked.scanning) "处理中" else "下载锁定内容",
                            icon = if (locked.scanning) null else AppIcons.Download,
                            onClick = { vm.startLockedScan() },
                            enabled = connected && !locked.scanning,
                            modifier = Modifier.fillMaxWidth(),
                            height = 54.dp,
                        )
                        Spacer(Modifier.height(8.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            OutlinedButton(
                                onClick = { vm.refreshLockedStatus() },
                                enabled = connected && !locked.scanning,
                                shape = RoundedCornerShape(50),
                                contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
                            ) { Text(if (locked.scanning) "处理中" else "刷新锁定", fontSize = 12.sp) }
                            InfoButton(
                                title = "刷新锁定",
                                text = "重新读取相机里所有照片和视频的锁定状态，只更新状态，不会自动下载。\n\n用于 App 未运行时，你在相机上补锁或取消了旧照片的锁定。",
                            )
                            Spacer(Modifier.weight(1f))
                            if (failedLocked.isNotEmpty()) {
                                OutlinedButton(
                                    onClick = { failedLocked.forEach { vm.retryTask(it.id) } },
                                    shape = RoundedCornerShape(50),
                                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
                                ) { Text("重试 (${failedLocked.size})", fontSize = 12.sp, color = WarnRed) }
                            }
                        }
                        if (locked.scanning) {
                            Spacer(Modifier.height(10.dp))
                            val p = if (locked.total > 0) (locked.scanned.toFloat() / locked.total).coerceIn(0f, 1f) else 0f
                            if (p > 0f) {
                                LinearProgressIndicator(progress = { p }, modifier = Modifier.fillMaxWidth().height(4.dp), color = Amber, trackColor = Surface2)
                            } else {
                                LinearProgressIndicator(modifier = Modifier.fillMaxWidth().height(4.dp), color = Amber, trackColor = Surface2)
                            }
                            Spacer(Modifier.height(6.dp))
                            Text(
                                buildString {
                                    append(locked.phase.ifBlank { "正在检查相机锁定标记…" })
                                    if (locked.total > 0) append("（${locked.scanned}/${locked.total}）")
                                },
                                color = Amber,
                                fontSize = 12.sp,
                            )
                        }
                        if (locked.lastResult.isNotBlank()) {
                            Spacer(Modifier.height(8.dp))
                            Text(locked.lastResult, color = OkGreen, fontSize = 12.sp, lineHeight = 17.sp)
                        }
                        if (locked.error?.isNotBlank() == true) {
                            Spacer(Modifier.height(8.dp))
                            Text(locked.error ?: "", color = WarnRed, fontSize = 12.sp, lineHeight = 17.sp)
                        }
                    }
                }
            }
        }

        // Collapsible settings: baseline, watch, delete-after-transfer.
        item {
            ZCard(padding = PaddingValues(14.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth().clickable { showSettings = !showSettings },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("锁定设置", fontWeight = FontWeight.SemiBold, fontSize = 15.sp, modifier = Modifier.weight(1f))
                    if (!showSettings) {
                        Text(
                            "监听${if (settings.lockedWatchEnabled) "开" else "关"} · 传完删除${if (settings.deleteAfterLocked) "开" else "关"}",
                            color = TextMuted,
                            fontSize = 11.sp,
                        )
                        Spacer(Modifier.width(6.dp))
                    }
                    Icon(if (showSettings) AppIcons.ExpandLess else AppIcons.ExpandMore, null, tint = TextMuted)
                }
                if (showSettings) {
                    Spacer(Modifier.height(10.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("导入旧锁定", fontWeight = FontWeight.Medium, fontSize = 13.sp, modifier = Modifier.weight(1f))
                        InfoButton(
                            title = "导入旧锁定",
                            text = "开启：之前已经锁定的照片和视频也会下载。\n关闭：只传之后新锁定的内容，开启时相机里已有的锁定内容记为不导入。",
                        )
                        Switch(
                            checked = settings.importPreviouslyLocked,
                            onCheckedChange = { vm.setImportPreviouslyLocked(it) },
                            colors = SwitchDefaults.colors(checkedThumbColor = Ink, checkedTrackColor = Amber),
                        )
                    }
                    Spacer(Modifier.height(6.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("增量监听", fontWeight = FontWeight.Medium, fontSize = 13.sp, modifier = Modifier.weight(1f))
                        InfoButton(
                            title = "增量监听",
                            text = "保持连接时自动发现新锁定的照片和视频并入队；重连后自动补扫。",
                        )
                        Switch(
                            checked = settings.lockedWatchEnabled,
                            onCheckedChange = { vm.setLockedWatchEnabled(it) },
                            colors = SwitchDefaults.colors(checkedThumbColor = Ink, checkedTrackColor = Amber),
                        )
                    }
                    Spacer(Modifier.height(6.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        DeleteAfterTransferChip(
                            checked = settings.deleteAfterLocked,
                            label = "传完删原片",
                            onCheckedChange = { vm.setDeleteAfterLocked(it) },
                        )
                        InfoButton(
                            title = "传完删原片",
                            text = "开启后，锁定内容里的照片和视频传输并校验成功后会从相机存储卡中删除。\n\n删除后无法恢复，只影响之后新加入队列的任务。",
                        )
                    }
                    Spacer(Modifier.height(4.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.End,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        OutlinedButton(
                            onClick = { confirmReset = true },
                            enabled = !locked.scanning,
                            contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                        ) { Text("重置基线", fontSize = 12.sp) }
                        InfoButton(
                            title = "重置基线",
                            text = "把当前锁定内容记为不导入，不下载也不删除；之后只有新锁定的内容会自动传输。\n\n已导入记录会保留。软件关闭期间在相机上新锁定的旧照片不受影响，可用“刷新锁定”查看。",
                        )
                    }
                }
            }
        }

        if (protectedObjects.isEmpty()) {
            item {
                EmptyState(
                    icon = AppIcons.Lock,
                    title = "还没有发现锁定内容",
                    body = "连接相机后点“下载”。",
                )
            }
        } else {
            items(sortedProtected, key = { it.key }) { obj ->
                ProtectedRow(obj = obj, vm = vm, connected = connected, onPreview = { previewKey = obj.key })
            }
        }
    }

    if (confirmReset) {
        AlertDialog(
            onDismissRequest = { confirmReset = false },
            title = { Text("重置基线？") },
            text = {
                Text(
                    "重置不会立刻下载或删除任何内容，已导入记录会保留。\n\n" +
                        "重置后，下次扫描会把相机里当前锁定的内容重新记为“不导入”；之后只有新锁定的内容才会自动传输。\n\n" +
                        "如果你想把以前锁定的旧照片或视频也传回来，不要重置，请打开“导入旧锁定”，再点“刷新锁定”查看状态并下载。",
                )
            },
            confirmButton = {
                TextButton(onClick = { confirmReset = false; vm.resetLockedBaseline() }) {
                    Text("确认重置", color = WarnRed, fontWeight = FontWeight.Bold)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmReset = false }) { Text("取消") }
            },
        )
    }

    val pk = previewKey
    if (pk != null && sortedProtected.isNotEmpty()) {
        PhotoPreviewOverlay(
            objects = sortedProtected,
            startKey = pk,
            vm = vm,
            deleteAfter = settings.deleteAfterLocked,
            lockedMode = true,
            onClose = { previewKey = null },
        )
    }
}

@Composable
private fun ProtectedRow(obj: CameraObjectEntity, vm: MainViewModel, connected: Boolean, onPreview: () -> Unit) {
    val conn by vm.connectionState.collectAsStateWithLifecycle()
    val isConnected = conn is ConnectionState.Connected
    val context = LocalContext.current
    val tasks by vm.tasks.collectAsStateWithLifecycle()
    val activeTask = tasks.firstOrNull { it.cameraKey == obj.cameraKey && it.storageId == obj.storageId && it.handle == obj.handle && it.totalBytes == obj.size }
    var file by remember(obj.key) { mutableStateOf<File?>(vm.smallCached(obj)) }
    LaunchedEffect(obj.key, isConnected) {
        if (file == null && isConnected) file = vm.loadSmall(obj)
    }
    var mediaUri by remember(obj.key) { mutableStateOf<String?>(null) }
    LaunchedEffect(obj.key, obj.imported, activeTask?.status) {
        if (obj.isVideo && (obj.imported || activeTask?.status == "COMPLETED")) {
            mediaUri = vm.mediaUriFor(obj) ?: activeTask?.mediaUri
        }
    }
    var durationMs by remember(obj.key) { mutableStateOf(-1L) }
    LaunchedEffect(mediaUri) {
        val uri = mediaUri
        if (uri != null) durationMs = readVideoMeta(context, uri)?.durationMs ?: -1L
    }
    ZCard(padding = PaddingValues(10.dp), onClick = onPreview) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(56.dp).clip(RoundedCornerShape(8.dp)).background(com.z50iiconnect.app.ui.theme.Surface2)) {
                ThumbImage(file = file, contentDescription = obj.filename, modifier = Modifier.fillMaxSize())
                if (obj.isVideo) {
                    Box(Modifier.align(Alignment.BottomStart).padding(3.dp)) {
                        SmallTag("视频", Color(0xFF7FD1FF))
                    }
                }
            }
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    obj.filename.ifBlank { if (obj.isVideo) "视频 #${obj.handle}" else "照片 #${obj.handle}" },
                    fontWeight = FontWeight.Medium,
                    fontSize = 13.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(2.dp))
                Text(
                    listOfNotNull(
                        obj.ext.uppercase(),
                        formatBytes(obj.size),
                        formatDuration(durationMs).takeIf { it.isNotBlank() },
                        formatDate(obj.captureTimeMs),
                    ).joinToString(" · "),
                    color = TextMuted,
                    fontSize = 11.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(4.dp))
                when {
                    obj.imported -> Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(AppIcons.CheckCircle, null, tint = OkGreen, modifier = Modifier.size(13.dp))
                        Spacer(Modifier.width(3.dp))
                        val deleteNote = when {
                            activeTask?.deleteDone == true -> "已导入并删除相机原片"
                            activeTask?.deleteError != null -> "已导入；删除相机原片失败：${activeTask.deleteError}"
                            activeTask?.deleteAfterTransfer == true -> "已导入；等待删除相机原片"
                            else -> "已导入"
                        }
                        Text(deleteNote, color = if (activeTask?.deleteError != null) WarnRed else OkGreen, fontSize = 11.sp)
                    }
                    activeTask != null && activeTask.isFinished && activeTask.status == "COMPLETED" -> Text("已完成", color = OkGreen, fontSize = 11.sp)
                    activeTask != null -> {
                        Text(
                            "${statusLabel(activeTask.status)} · ${(activeTask.progress * 100).toInt()}%",
                            color = if (activeTask.status == "FAILED") WarnRed else Amber,
                            fontSize = 11.sp,
                        )
                    }
                    else -> Text("未导入", color = TextMuted, fontSize = 11.sp)
                }
            }
            Spacer(Modifier.width(6.dp))
            when {
                obj.isVideo && (obj.imported || activeTask?.status == "COMPLETED") -> OutlinedButton(
                    onClick = { mediaUri?.let { playVideo(context, it) } },
                    enabled = mediaUri != null,
                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                ) {
                    Icon(AppIcons.PlayArrow, null, modifier = Modifier.size(15.dp))
                    Text("播放", fontSize = 12.sp)
                }
                obj.imported -> Unit
                activeTask?.status == "FAILED" -> OutlinedButton(
                    onClick = { vm.retryTask(activeTask.id) },
                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                ) { Text("重试", fontSize = 12.sp) }
                activeTask != null -> Unit
                else -> Button(
                    onClick = { vm.enqueueLocked(listOf(obj)) },
                    enabled = connected && obj.infoLoaded,
                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                ) {
                    Icon(AppIcons.Download, null, modifier = Modifier.size(14.dp))
                    Spacer(Modifier.width(3.dp))
                    Text("下载", fontSize = 12.sp)
                }
            }
        }
    }
}