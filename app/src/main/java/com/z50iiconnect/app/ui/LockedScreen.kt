package com.z50iiconnect.app.ui

import androidx.compose.foundation.background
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Lock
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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.z50iiconnect.app.data.CameraObjectEntity
import com.z50iiconnect.app.data.ObjectKeys
import com.z50iiconnect.app.data.TaskStatus
import com.z50iiconnect.app.ptp.ConnectionState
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
    val baselineCount by vm.baselineCount.collectAsStateWithLifecycle()
    val runtime by vm.runtime.collectAsStateWithLifecycle()
    val summary by vm.summary.collectAsStateWithLifecycle()
    val tasks by vm.tasks.collectAsStateWithLifecycle()
    val connected = conn is ConnectionState.Connected
    val importedCount = protectedObjects.count { it.imported }
    val pendingCount = protectedObjects.count { !it.imported }
    val failedLocked = tasks.filter { it.mode == ObjectKeys.MODE_LOCKED && it.status == TaskStatus.FAILED }
    var previewKey by remember { mutableStateOf<String?>(null) }
    var confirmReset by remember { mutableStateOf(false) }
    var showSettings by remember { mutableStateOf(false) }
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
            Text("锁定照片", fontSize = 22.sp, fontWeight = FontWeight.Bold)
        }

        // Compact summary + primary action; detailed knobs live in the collapsible settings card.
        item {
            ZCard {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            "锁定 ${protectedObjects.size} · 待处理 $pendingCount · 已导入 $importedCount",
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 14.sp,
                        )
                        if (summary.pending > 0 || runtime.running || runtime.waitingForCamera || runtime.paused) {
                            Spacer(Modifier.height(3.dp))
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
                    }
                }
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Button(
                        onClick = { vm.startLockedScan() },
                        enabled = connected && !locked.scanning,
                        modifier = Modifier.weight(1f),
                    ) {
                        if (locked.scanning) {
                            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.onPrimary)
                            Spacer(Modifier.width(6.dp))
                        } else {
                            Icon(Icons.Rounded.Lock, null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(6.dp))
                        }
                        Text(if (locked.scanning) "扫描中…" else "扫描并传输锁定照片", fontSize = 13.sp)
                    }
                }
                if (failedLocked.isNotEmpty()) {
                    Spacer(Modifier.height(8.dp))
                    OutlinedButton(
                        onClick = { failedLocked.forEach { vm.retryTask(it.id) } },
                        modifier = Modifier.fillMaxWidth(),
                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 6.dp),
                    ) { Text("重试全部失败 (${failedLocked.size})", fontSize = 12.sp, color = WarnRed) }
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
                    Icon(if (showSettings) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null, tint = TextMuted)
                }
                if (showSettings) {
                    Spacer(Modifier.height(10.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("导入之前锁定的图片", fontWeight = FontWeight.Medium, fontSize = 13.sp)
                            Text(
                                if (settings.importPreviouslyLocked) "开启：所有未导入的锁定照片都会传"
                                else "关闭：只传之后新锁定的照片",
                                color = if (settings.importPreviouslyLocked) Amber else TextMuted,
                                fontSize = 11.sp,
                            )
                        }
                        Switch(
                            checked = settings.importPreviouslyLocked,
                            onCheckedChange = { vm.setImportPreviouslyLocked(it) },
                            colors = SwitchDefaults.colors(checkedThumbColor = Ink, checkedTrackColor = Amber),
                        )
                    }
                    if (baselineCount > 0) {
                        Text("已记录 $baselineCount 张当前锁定照片为不导入", color = TextMuted, fontSize = 11.sp)
                    }
                    Spacer(Modifier.height(6.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("锁定增量监听", fontWeight = FontWeight.Medium, fontSize = 13.sp)
                            Text("新锁定照片自动入队，重连后自动补扫", color = TextMuted, fontSize = 11.sp, lineHeight = 15.sp)
                        }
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
                            onCheckedChange = { vm.setDeleteAfterLocked(it) },
                        )
                        Spacer(Modifier.weight(1f))
                        OutlinedButton(
                            onClick = { confirmReset = true },
                            enabled = !locked.scanning,
                            contentPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp),
                        ) { Text("重置基线", fontSize = 12.sp) }
                    }
                    Spacer(Modifier.height(4.dp))
                    Text("重置基线：之后扫描把当前锁定照片记为不导入，已导入记录保留。", color = TextMuted, fontSize = 11.sp, lineHeight = 15.sp)
                }
            }
        }

        if (protectedObjects.isEmpty()) {
            item {
                EmptyState(
                    icon = Icons.Rounded.Lock,
                    title = "还没有发现锁定照片",
                    body = "连接相机后点“扫描并传输锁定照片”。",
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
                    "重置不会立刻下载或删除任何照片，已导入记录会保留。\n\n" +
                        "重置后，下次扫描会把相机里当前锁定的照片重新记为“不导入”；之后只有新锁定的照片才会自动传输。\n\n" +
                        "如果你想把以前锁定的旧照片也传回来，不要重置，请打开“导入之前锁定的图片”再扫描。",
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
    val tasks by vm.tasks.collectAsStateWithLifecycle()
    val activeTask = tasks.firstOrNull { it.cameraKey == obj.cameraKey && it.storageId == obj.storageId && it.handle == obj.handle && it.totalBytes == obj.size }
    var file by remember(obj.key) { mutableStateOf<File?>(vm.smallCached(obj)) }
    LaunchedEffect(obj.key, isConnected) {
        if (file == null && isConnected) file = vm.loadSmall(obj)
    }
    ZCard(padding = PaddingValues(10.dp), onClick = onPreview) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(56.dp).clip(RoundedCornerShape(8.dp)).background(com.z50iiconnect.app.ui.theme.Surface2)) {
                ThumbImage(file = file, contentDescription = obj.filename, modifier = Modifier.fillMaxSize())
            }
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    obj.filename.ifBlank { "照片 #${obj.handle}" },
                    fontWeight = FontWeight.Medium,
                    fontSize = 13.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(2.dp))
                Text(
                    "${obj.ext.uppercase()} · ${formatBytes(obj.size)} · ${formatDate(obj.captureTimeMs)}",
                    color = TextMuted,
                    fontSize = 11.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(4.dp))
                when {
                    obj.imported -> Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.CheckCircle, null, tint = OkGreen, modifier = Modifier.size(13.dp))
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
                    Icon(Icons.Rounded.Download, null, modifier = Modifier.size(14.dp))
                    Spacer(Modifier.width(3.dp))
                    Text("下载", fontSize = 12.sp)
                }
            }
        }
    }
}