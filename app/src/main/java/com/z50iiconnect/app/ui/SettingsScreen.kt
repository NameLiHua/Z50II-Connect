package com.z50iiconnect.app.ui

import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowBack
import androidx.compose.material.icons.rounded.BugReport
import androidx.compose.material.icons.rounded.Cached
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.DarkMode
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.LightMode
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.z50iiconnect.app.BuildConfig
import com.z50iiconnect.app.data.TaskStatus
import com.z50iiconnect.app.data.TransferTaskEntity
import com.z50iiconnect.app.ptp.ConnectionState
import com.z50iiconnect.app.ui.theme.Amber
import com.z50iiconnect.app.ui.theme.InfoBlue
import com.z50iiconnect.app.ui.theme.Ink
import com.z50iiconnect.app.ui.theme.OkGreen
import com.z50iiconnect.app.ui.theme.Surface1
import com.z50iiconnect.app.ui.theme.Surface2
import com.z50iiconnect.app.ui.theme.TextMuted
import com.z50iiconnect.app.ui.theme.TrackColor
import com.z50iiconnect.app.ui.theme.WarnRed
import com.z50iiconnect.ptp.logic.TransferFormat

private fun savedLocation(ext: String): String = when (ext.lowercase()) {
    "nef", "nrw", "dng" -> "Download/Z50II Connect/RAW"
    "mov", "mp4" -> "Movies/Z50II Connect"
    else -> "Pictures/Z50II Connect"
}

@Composable
fun SettingsScreen(vm: MainViewModel, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val settings by vm.settings.collectAsStateWithLifecycle()
    val runtime by vm.runtime.collectAsStateWithLifecycle()
    val summary by vm.summary.collectAsStateWithLifecycle()
    val tasks by vm.tasks.collectAsStateWithLifecycle()
    val failedTasks by vm.failedTasks.collectAsStateWithLifecycle()
    val logTail by vm.logTail.collectAsStateWithLifecycle()
    val cacheBytes by vm.thumbCacheBytes.collectAsStateWithLifecycle()
    val conn by vm.connectionState.collectAsStateWithLifecycle()
    val pairing by vm.pairing.collectAsStateWithLifecycle()
    var showDoctor by remember { mutableStateOf(false) }
    var showLog by remember { mutableStateOf(false) }
    var showQueueFull by remember { mutableStateOf(false) }

    if (showQueueFull) {
        QueueFullPage(vm, onBack = { showQueueFull = false })
        return
    }

    Column(
        modifier = modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 12.dp, bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text("设置", fontSize = 22.sp, fontWeight = FontWeight.Bold)

        SectionLabel("外观")

        // region theme
        ZCard {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    if (settings.darkTheme) Icons.Rounded.DarkMode else Icons.Rounded.LightMode,
                    null,
                    tint = Amber,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(Modifier.width(6.dp))
                Text("主题", fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                Spacer(Modifier.weight(1f))
                Text(if (settings.darkTheme) "深色" else "白色", color = Amber, fontSize = 12.sp)
            }
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (!settings.darkTheme) {
                    Button(onClick = { vm.setDarkTheme(false) }, modifier = Modifier.weight(1f)) {
                        Icon(Icons.Rounded.LightMode, null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(5.dp))
                        Text("白色（默认）", fontSize = 13.sp)
                    }
                } else {
                    OutlinedButton(onClick = { vm.setDarkTheme(false) }, modifier = Modifier.weight(1f)) {
                        Icon(Icons.Rounded.LightMode, null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(5.dp))
                        Text("白色（默认）", fontSize = 13.sp)
                    }
                }
                if (settings.darkTheme) {
                    Button(onClick = { vm.setDarkTheme(true) }, modifier = Modifier.weight(1f)) {
                        Icon(Icons.Rounded.DarkMode, null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(5.dp))
                        Text("深色", fontSize = 13.sp)
                    }
                } else {
                    OutlinedButton(onClick = { vm.setDarkTheme(true) }, modifier = Modifier.weight(1f)) {
                        Icon(Icons.Rounded.DarkMode, null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(5.dp))
                        Text("深色", fontSize = 13.sp)
                    }
                }
            }
        }

        SectionLabel("传输")
        // region queue
        ZCard {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("传输队列", fontWeight = FontWeight.SemiBold, fontSize = 16.sp, modifier = Modifier.weight(1f))
                Pill(
                    when {
                        runtime.paused -> "已暂停"
                        runtime.waitingForCamera -> "等待相机"
                        runtime.running -> "传输中"
                        summary.pending > 0 -> "排队 ${summary.pending}"
                        else -> "空闲"
                    },
                    when {
                        runtime.paused -> Amber
                        runtime.waitingForCamera -> Amber
                        runtime.running -> OkGreen
                        summary.pending > 0 -> Amber
                        else -> TextMuted
                    },
                )
            }
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                MiniStat("待传", "${summary.pending}", Amber, Modifier.weight(1f))
                MiniStat("失败", "${summary.failed}", if (summary.failed > 0) WarnRed else TextMuted, Modifier.weight(1f))
                MiniStat("已完成", "${summary.completed}", OkGreen, Modifier.weight(1f))
            }
            if (runtime.running) {
                Spacer(Modifier.height(10.dp))
                Text("正在传输：${runtime.activeName.ifBlank { "…" }}", fontSize = 13.sp, fontWeight = FontWeight.Medium)
                Spacer(Modifier.height(5.dp))
                LinearProgressIndicator(
                    progress = { runtime.activeProgress.coerceIn(0f, 1f) },
                    modifier = Modifier.fillMaxWidth().height(5.dp),
                    color = Amber,
                    trackColor = Surface2,
                )
                Spacer(Modifier.height(4.dp))
                Text(
                    "${(runtime.activeProgress * 100).toInt()}% · ${formatSpeed(runtime.speedBytesPerSec)} · 剩余 ${formatEta(runtime.etaSeconds)} · ${runtime.message}",
                    color = TextMuted,
                    fontSize = 11.sp,
                )
            } else {
                Spacer(Modifier.height(6.dp))
                Text(
                    runtime.message.ifBlank {
                        when {
                            runtime.waitingForCamera -> "有任务在等相机重新连接，连上后自动续传。"
                            summary.pending == 0 && tasks.isNotEmpty() -> "队列是空的。"
                            else -> "还没有传输任务。"
                        }
                    },
                    color = if (runtime.waitingForCamera) Amber else TextMuted,
                    fontSize = 12.sp,
                    lineHeight = 17.sp,
                )
            }
            if (summary.pending > 0 || runtime.running || runtime.paused) {
                Spacer(Modifier.height(8.dp))
                Button(
                    onClick = { vm.setQueuePaused(!settings.queuePaused) },
                    modifier = Modifier.fillMaxWidth(),
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 8.dp),
                ) {
                    Text(
                        when {
                            settings.queuePaused -> "继续传输（从断点续传）"
                            runtime.running -> "暂停队列（保留断点）"
                            else -> "暂停队列"
                        },
                        fontSize = 13.sp,
                    )
                }
            }
            if (summary.pending > 0 || failedTasks.isNotEmpty()) {
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (failedTasks.isNotEmpty()) {
                        Button(
                            onClick = { failedTasks.forEach { vm.retryTask(it.id) } },
                            modifier = Modifier.weight(1f),
                            contentPadding = PaddingValues(horizontal = 10.dp, vertical = 8.dp),
                        ) { Text("重试全部失败 (${failedTasks.size})", fontSize = 12.sp) }
                    }
                    if (summary.pending > 0) {
                        OutlinedButton(
                            onClick = { vm.cancelAllPending() },
                            modifier = Modifier.weight(1f),
                            contentPadding = PaddingValues(horizontal = 10.dp, vertical = 8.dp),
                        ) { Text("取消全部待传", fontSize = 12.sp) }
                    }
                }
            }
            if (tasks.isNotEmpty()) {
                Spacer(Modifier.height(10.dp))
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (task in tasks.take(2)) {
                        TaskRow(task = task, vm = vm)
                    }
                }
                if (tasks.size > 2) {
                    TextButton(onClick = { showQueueFull = true }, contentPadding = PaddingValues(0.dp)) {
                        Text("查看全部任务（${tasks.size} 条）→", fontSize = 12.sp)
                    }
                } else {
                    TextButton(onClick = { showQueueFull = true }, contentPadding = PaddingValues(0.dp)) {
                        Text("查看完整队列 →", fontSize = 12.sp)
                    }
                }
            }
        }

        // region preferences
        ZCard {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Tune, null, tint = Amber, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text("传输偏好", fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
            }
            Spacer(Modifier.height(6.dp))
            Text("自动传输的格式（手动下载不受限）", color = TextMuted, fontSize = 12.sp)
            Spacer(Modifier.height(2.dp))
            for (fmt in listOf(TransferFormat.ALL, TransferFormat.JPEG, TransferFormat.RAW)) {
                val selected = settings.transferFormat == fmt
                OptionRow(
                    title = when (fmt) {
                        TransferFormat.ALL -> "全部：JPEG/HEIF + RAW"
                        TransferFormat.JPEG -> "仅 JPEG / HEIF"
                        TransferFormat.RAW -> "仅 RAW（NEF）"
                    },
                    subtitle = when (fmt) {
                        TransferFormat.ALL -> "两种都传"
                        TransferFormat.JPEG -> "跳过 RAW"
                        TransferFormat.RAW -> "跳过 JPEG/HEIF"
                    },
                    selected = selected,
                    trailing = { if (selected) Icon(Icons.Rounded.CheckCircle, "已选择", tint = Amber, modifier = Modifier.size(18.dp)) },
                    onClick = { vm.setTransferFormat(fmt) },
                )
            }
            Spacer(Modifier.height(4.dp))
            ToggleLine(
                title = "导入之前锁定的图片",
                subtitle = if (settings.importPreviouslyLocked) "开启：传所有未导入的锁定照片（含旧照片）" else "关闭：现有锁定照片不传，只传之后新锁定的",
                checked = settings.importPreviouslyLocked,
                onCheckedChange = { vm.setImportPreviouslyLocked(it) },
            )
            ToggleLine(
                title = "自动重连相机",
                subtitle = "断线或相机休眠时自动重连，重连后继续队列。",
                checked = settings.autoReconnect,
                onCheckedChange = { vm.setAutoReconnect(it) },
            )
        }

        // region cache
        ZCard {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Cached, null, tint = InfoBlue, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text("缓存与存储", fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
            }
            Spacer(Modifier.height(8.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("缩略图缓存", fontWeight = FontWeight.Medium, fontSize = 14.sp)
                    Text("${formatBytes(cacheBytes)} / 约 450 MB", color = TextMuted, fontSize = 12.sp)
                }
                Spacer(Modifier.width(8.dp))
                OutlinedButton(onClick = { vm.clearThumbCache() }) { Text("清理", fontSize = 12.sp) }
            }
            Spacer(Modifier.height(6.dp))
            Text("JPEG/HEIF → Pictures/Z50II Connect；NEF → Download/Z50II Connect/RAW；视频 → Movies/Z50II Connect。", color = TextMuted, fontSize = 11.sp, lineHeight = 15.sp)
        }

        SectionLabel("连接")

        // region connection
        ZCard(color = Surface2, padding = PaddingValues(14.dp)) {
            Text("相机配对", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            Spacer(Modifier.height(4.dp))
            Text(
                "相机停在「连接向导」或退出就断连时，在这里完成配对；配对后相机会记住本机。",
                color = TextMuted,
                fontSize = 12.sp,
                lineHeight = 17.sp,
            )
            if (settings.smartPairedCameraKey.isNotBlank()) {
                Spacer(Modifier.height(4.dp))
                Text("本机已完成配对（重置相机网络设置或换相机后需重新配对）", color = OkGreen, fontSize = 11.sp)
            }
            if (pairing.message.isNotBlank()) {
                Spacer(Modifier.height(6.dp))
                Text(
                    pairing.message,
                    color = when {
                        pairing.error -> WarnRed
                        pairing.done -> OkGreen
                        else -> Amber
                    },
                    fontSize = 12.sp,
                    lineHeight = 17.sp,
                )
            }
            Spacer(Modifier.height(4.dp))
            ToggleLine(
                title = "连接后自动完成配对",
                subtitle = "首次连接时自动注册本机，已配对后跳过。",
                checked = settings.autoPairSmartDevice,
                onCheckedChange = { vm.setAutoPairSmartDevice(it) },
            )
            Spacer(Modifier.height(6.dp))
            Button(
                onClick = { vm.pairCamera() },
                enabled = conn is ConnectionState.Connected && !pairing.running,
                modifier = Modifier.fillMaxWidth(),
                contentPadding = PaddingValues(horizontal = 10.dp, vertical = 8.dp),
            ) {
                Text(
                    when {
                        pairing.running -> "正在配对…若相机弹出确认请按 OK / J"
                        settings.smartPairedCameraKey.isNotBlank() -> "重新配对相机"
                        else -> "配对相机"
                    },
                    fontSize = 12.sp,
                )
            }
            if (conn !is ConnectionState.Connected) {
                Spacer(Modifier.height(4.dp))
                Text("需要先连上相机才能配对。", color = TextMuted, fontSize = 11.sp)
            }
        }

        ZCard(color = Surface2, padding = PaddingValues(14.dp)) {
            Text("连接与设备", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            Spacer(Modifier.height(4.dp))
            Text(
                when (val c = conn) {
                    is ConnectionState.Connected -> "已连接 ${c.cameraName} · ${c.host}:${c.port} · ${if (c.topology == "AP") "手机连相机 Wi-Fi" else "相机连手机热点"}"
                    is ConnectionState.Reconnecting -> "正在重连（第 ${c.attempt} 次尝试）"
                    is ConnectionState.Preparing -> "正在连接…"
                    is ConnectionState.Failed -> "连接失败：${c.message}"
                    else -> "未连接"
                },
                color = if (conn is ConnectionState.Connected) OkGreen else TextMuted,
                fontSize = 12.sp,
                lineHeight = 17.sp,
            )
            if (settings.lastHost.isNotBlank() || settings.lastSsid.isNotBlank()) {
                Spacer(Modifier.height(4.dp))
                Text(
                    "上次成功：${settings.lastTopology.ifBlank { "—" }} ${settings.lastHost.ifBlank { settings.lastSsid }}（${settings.lastPort}）",
                    color = TextMuted,
                    fontSize = 11.sp,
                )
            }
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { vm.disconnect() }, enabled = conn !is ConnectionState.Disconnected, modifier = Modifier.weight(1f)) {
                    Text("断开相机", fontSize = 12.sp)
                }
                OutlinedButton(onClick = { vm.forgetConnection() }, enabled = settings.lastHost.isNotBlank() || settings.lastSsid.isNotBlank(), modifier = Modifier.weight(1f)) {
                    Text("忘记上次连接", fontSize = 12.sp)
                }
            }
        }

        SectionLabel("诊断")

        // region diagnostics
        ZCard {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.BugReport, null, tint = Amber, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text("诊断与连接医生", fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
            }
            ToggleLine(
                title = "记录诊断日志",
                subtitle = "只记录连接与错误事件，不记录 Wi-Fi 密码。",
                checked = settings.diagnosticsEnabled,
                onCheckedChange = { vm.setDiagnosticsEnabled(it) },
            )
            Spacer(Modifier.height(4.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { vm.refreshDoctor(); showDoctor = true }, modifier = Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 8.dp, vertical = 8.dp)) {
                    Text("连接医生", fontSize = 12.sp)
                }
                OutlinedButton(
                    onClick = {
                        vm.refreshDiagnostics()
                        clipboard.setText(AnnotatedString(vm.doctorSummary()))
                        Toast.makeText(context, "诊断摘要已复制到剪贴板", Toast.LENGTH_SHORT).show()
                    },
                    modifier = Modifier.weight(1f),
                    contentPadding = PaddingValues(horizontal = 8.dp, vertical = 8.dp),
                ) {
                    Icon(Icons.Rounded.ContentCopy, null, modifier = Modifier.size(14.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("复制诊断摘要", fontSize = 12.sp)
                }
            }
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { vm.refreshDiagnostics(); showLog = !showLog }, modifier = Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp)) {
                    Text(if (showLog) "收起日志" else "查看日志", fontSize = 12.sp)
                }
                OutlinedButton(onClick = { vm.clearDiagnosticsLog() }, modifier = Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp)) {
                    Text("清空日志", fontSize = 12.sp)
                }
            }
            if (showLog) {
                Spacer(Modifier.height(8.dp))
                Surface(shape = RoundedCornerShape(10.dp), color = Surface1, modifier = Modifier.fillMaxWidth().heightIn(max = 260.dp)) {
                    Box(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(10.dp)) {
                        Text(
                            logTail.ifBlank { "暂无日志。" },
                            color = TextMuted,
                            fontSize = 10.sp,
                            lineHeight = 14.sp,
                            fontFamily = FontFamily.Monospace,
                        )
                    }
                }
            }
        }

        SectionLabel("关于")

        ZCard(color = Surface2, padding = PaddingValues(14.dp)) {
            Text("关于 Z50II Connect", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            Spacer(Modifier.height(4.dp))
            Text("版本 ${BuildConfig.VERSION_NAME}（${BuildConfig.STAGE_LABEL}）", color = Amber, fontSize = 12.sp)
            Spacer(Modifier.height(4.dp))
            Text("所有处理都在手机本机完成，照片不上传云端。", color = TextMuted, fontSize = 12.sp)
        }
    }

    if (showDoctor) DoctorDialog(vm, onClose = { showDoctor = false })
}

@Composable
private fun QueueFullPage(vm: MainViewModel, onBack: () -> Unit) {
    val tasks by vm.tasks.collectAsStateWithLifecycle()
    val runtime by vm.runtime.collectAsStateWithLifecycle()
    val summary by vm.summary.collectAsStateWithLifecycle()
    val failedTasks by vm.failedTasks.collectAsStateWithLifecycle()
    val settings by vm.settings.collectAsStateWithLifecycle()
    Column(Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(start = 4.dp, end = 12.dp, top = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.Rounded.ArrowBack, "返回设置", tint = Amber)
            }
            Column(Modifier.weight(1f)) {
                Text("全部传输任务", fontSize = 20.sp, fontWeight = FontWeight.Bold)
                Text(
                    when {
                        runtime.paused -> "已暂停 · 待传 ${summary.pending} · 失败 ${summary.failed} · 已完成 ${summary.completed}"
                        runtime.running -> "正在传输 · ${runtime.activeName} ${(runtime.activeProgress * 100).toInt()}% · ${formatSpeed(runtime.speedBytesPerSec)} · 剩 ${formatEta(runtime.etaSeconds)}"
                        else -> "待传 ${summary.pending} · 失败 ${summary.failed} · 已完成 ${summary.completed}"
                    },
                    color = TextMuted,
                    fontSize = 12.sp,
                )
            }
        }
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (summary.pending > 0 || runtime.running || runtime.paused) {
                Button(
                    onClick = { vm.setQueuePaused(!settings.queuePaused) },
                    modifier = Modifier.weight(1f),
                    contentPadding = PaddingValues(horizontal = 8.dp, vertical = 8.dp),
                ) { Text(if (settings.queuePaused) "继续传输" else "暂停队列", fontSize = 12.sp) }
            }
            if (failedTasks.isNotEmpty()) {
                OutlinedButton(
                    onClick = { failedTasks.forEach { vm.retryTask(it.id) } },
                    modifier = Modifier.weight(1f),
                    contentPadding = PaddingValues(horizontal = 8.dp, vertical = 8.dp),
                ) { Text("重试全部失败 (${failedTasks.size})", fontSize = 12.sp) }
            }
            if (summary.pending > 0) {
                OutlinedButton(
                    onClick = { vm.cancelAllPending() },
                    modifier = Modifier.weight(1f),
                    contentPadding = PaddingValues(horizontal = 8.dp, vertical = 8.dp),
                ) { Text("取消全部待传", fontSize = 12.sp) }
            }
        }
        if (tasks.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("还没有传输任务。", color = TextMuted, fontSize = 13.sp)
            }
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(16.dp, 4.dp, 16.dp, 24.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(tasks, key = { it.id }) { task -> TaskRow(task = task, vm = vm) }
            }
        }
    }
}

@Composable
private fun SectionLabel(text: String) {
    Text(text, color = Amber, fontSize = 12.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 4.dp, start = 2.dp))
}

@Composable
private fun MiniStat(label: String, value: String, color: Color, modifier: Modifier = Modifier) {
    Surface(shape = RoundedCornerShape(10.dp), color = Surface2, modifier = modifier) {
        Column(Modifier.padding(vertical = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(value, color = color, fontWeight = FontWeight.Bold, fontSize = 18.sp)
            Text(label, color = TextMuted, fontSize = 11.sp)
        }
    }
}

@Composable
private fun ToggleLine(title: String, subtitle: String, checked: Boolean, onCheckedChange: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
        Column(Modifier.weight(1f)) {
            Text(title, fontWeight = FontWeight.Medium, fontSize = 14.sp)
            Spacer(Modifier.height(2.dp))
            Text(subtitle, color = TextMuted, fontSize = 11.sp, lineHeight = 15.sp)
        }
        Spacer(Modifier.width(10.dp))
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            colors = SwitchDefaults.colors(checkedThumbColor = Ink, checkedTrackColor = Amber),
        )
    }
}

@Composable
private fun TaskRow(task: TransferTaskEntity, vm: MainViewModel) {
    Surface(shape = RoundedCornerShape(10.dp), color = Surface2, modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.padding(horizontal = 10.dp, vertical = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(task.filename, fontWeight = FontWeight.Medium, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Spacer(Modifier.height(2.dp))
                    Text(
                        "${modeLabel(task.mode)} · ${task.ext.uppercase()} · ${formatBytes(task.totalBytes)}",
                        color = TextMuted,
                        fontSize = 10.sp,
                    )
                }
                Pill(
                    text = statusLabel(task.status),
                    color = when (task.status) {
                        TaskStatus.COMPLETED -> OkGreen
                        TaskStatus.FAILED -> WarnRed
                        TaskStatus.CANCELLED -> TextMuted
                        else -> Amber
                    },
                )
            }
            if (task.status in TaskStatus.IN_PROGRESS) {
                Spacer(Modifier.height(6.dp))
                LinearProgressIndicator(
                    progress = { task.progress },
                    modifier = Modifier.fillMaxWidth().height(4.dp),
                    color = Amber,
                    trackColor = TrackColor,
                )
                Spacer(Modifier.height(4.dp))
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
            } else if (task.status == TaskStatus.COMPLETED) {
                Spacer(Modifier.height(3.dp))
                Text(
                    when {
                        task.deleteAfterTransfer && task.deleteDone -> "已保存 · 已删除相机原片"
                        task.deleteAfterTransfer && task.deleteError != null -> "已保存 · 删除原片失败：${task.deleteError}"
                        task.deleteAfterTransfer -> "已保存 · 等待删除相机原片"
                        else -> "已保存"
                    },
                    color = if (task.deleteError != null) WarnRed else OkGreen,
                    fontSize = 10.sp,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) {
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

private fun modeLabel(mode: String): String = when (mode) {
    com.z50iiconnect.app.data.ObjectKeys.MODE_LOCKED -> "锁定模式"
    com.z50iiconnect.app.data.ObjectKeys.MODE_LIVE -> "即拍即传"
    com.z50iiconnect.app.data.ObjectKeys.MODE_VIDEO -> "视频下载"
    else -> "查看并传输"
}