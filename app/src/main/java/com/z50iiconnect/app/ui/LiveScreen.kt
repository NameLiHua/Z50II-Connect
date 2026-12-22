package com.z50iiconnect.app.ui

import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.z50iiconnect.app.data.ObjectKeys
import com.z50iiconnect.app.ptp.ConnectionState
import com.z50iiconnect.app.ui.theme.Amber
import com.z50iiconnect.app.ui.theme.InfoBlue
import com.z50iiconnect.app.ui.theme.Ink
import com.z50iiconnect.app.ui.theme.OkGreen
import com.z50iiconnect.app.ui.theme.Surface2
import com.z50iiconnect.app.ui.theme.TextMuted
import com.z50iiconnect.app.ui.theme.WarnRed

@Composable
fun LiveScreen(vm: MainViewModel, modifier: Modifier = Modifier) {
    val live by vm.liveState.collectAsStateWithLifecycle()
    val conn by vm.connectionState.collectAsStateWithLifecycle()
    val runtime by vm.runtime.collectAsStateWithLifecycle()
    val summary by vm.summary.collectAsStateWithLifecycle()
    val settings by vm.settings.collectAsStateWithLifecycle()
    val tasks by vm.tasks.collectAsStateWithLifecycle()
    val connected = conn is ConnectionState.Connected
    val liveTasks = tasks.filter { it.mode == ObjectKeys.MODE_LIVE }
    var showAllLiveTasks by remember { mutableStateOf(false) }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp, 12.dp, 16.dp, 110.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text("即拍即传", fontSize = 22.sp, fontWeight = FontWeight.Bold)
                Text("保持连接，相机每拍一张就自动把原图传回手机。", color = TextMuted, fontSize = 12.sp, lineHeight = 18.sp)
            }
        }

        item {
            val statusColor = when {
                live.active && live.paused -> Amber
                live.active -> OkGreen
                else -> TextMuted
            }
            ZCard(color = if (live.active) OkGreen.copy(alpha = 0.10f) else com.z50iiconnect.app.ui.theme.Surface1) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Bolt, null, tint = statusColor, modifier = Modifier.size(26.dp))
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            when {
                                live.active && live.paused -> "已开启 · 等待相机连接"
                                live.active -> "正在监听 · 每拍一张自动传"
                                else -> "未开启"
                            },
                            color = statusColor,
                            fontWeight = FontWeight.Bold,
                            fontSize = 17.sp,
                        )
                        Text(
                            when {
                                live.active && live.paused -> "等待相机连接"
                                live.active -> "新拍的照片会自动传到手机"
                                else -> "开启后只传新拍的照片"
                            },
                            color = TextMuted,
                            fontSize = 12.sp,
                            lineHeight = 17.sp,
                        )
                    }
                }
                if (live.active) {
                    Spacer(Modifier.height(12.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        StatBox("基线旧照片", "${live.baselineCount}", Modifier.weight(1f))
                        StatBox("本次发现", "${live.detected}", Modifier.weight(1f))
                        StatBox("待传/队列", "${summary.pending}", Modifier.weight(1f))
                    }
                    if (live.lastDetectedName.isNotBlank()) {
                        Spacer(Modifier.height(8.dp))
                        Text("最近发现：${live.lastDetectedName}", color = Amber, fontSize = 12.sp)
                    }
                }
                if (live.lastMessage.isNotBlank()) {
                    Spacer(Modifier.height(8.dp))
                    Text(live.lastMessage, color = if (live.active) TextMuted else TextMuted, fontSize = 12.sp, lineHeight = 17.sp)
                }
                Spacer(Modifier.height(12.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (live.active) {
                        OutlinedButton(onClick = { vm.disableLive() }, modifier = Modifier.weight(1f)) {
                            Text("关闭即拍即传")
                        }
                    } else {
                        Button(onClick = { vm.enableLive() }, modifier = Modifier.weight(1f)) {
                            Icon(Icons.Rounded.Bolt, null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(4.dp))
                            Text(if (connected) "开启即拍即传" else "开启（连接相机后开始监听）")
                        }
                    }
                }
                Spacer(Modifier.height(10.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    DeleteAfterTransferChip(
                        checked = settings.deleteAfterLive,
                        onCheckedChange = { vm.setDeleteAfterLive(it) },
                    )
                    Spacer(Modifier.weight(1f))
                    Text(
                        if (settings.deleteAfterLive) "新拍照片传完后删相机原片" else "默认保留相机原片",
                        color = if (settings.deleteAfterLive) WarnRed else TextMuted,
                        fontSize = 11.sp,
                    )
                }
                if (!connected && live.active) {
                    Spacer(Modifier.height(8.dp))
                    Text("当前相机未连接：保持前台服务，连上相机后自动继续。", color = Amber, fontSize = 11.sp)
                }
                if (live.active) {
                    val activeTask = runtime.activeName
                    if (runtime.running && activeTask.isNotBlank()) {
                        Spacer(Modifier.height(10.dp))
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 2.dp, color = Amber)
                            Spacer(Modifier.width(8.dp))
                            Text("正在传：$activeTask ${(runtime.activeProgress * 100).toInt()}%", color = Amber, fontSize = 12.sp)
                        }
                    } else if (runtime.waitingForCamera) {
                        Spacer(Modifier.height(10.dp))
                        Text("有 ${summary.pending} 项等待传输，正在等相机重新连上后自动续传。", color = Amber, fontSize = 12.sp)
                    }
                }
            }
        }

        item {
            ZCard(padding = PaddingValues(horizontal = 14.dp, vertical = 10.dp)) {
                Text(
                    "仅自动传静态照片 · 格式：${when (settings.transferFormat) { com.z50iiconnect.ptp.logic.TransferFormat.JPEG -> "JPEG/HEIF"; com.z50iiconnect.ptp.logic.TransferFormat.RAW -> "RAW"; else -> "全部" }} · 视频请到“视频”页下载",
                    color = TextMuted,
                    fontSize = 12.sp,
                    lineHeight = 17.sp,
                )
            }
        }

        if (liveTasks.isNotEmpty()) {
            item {
                Text("即拍记录", color = TextMuted, fontSize = 12.sp, fontWeight = FontWeight.Medium)
            }
            val visibleLiveTasks = if (showAllLiveTasks) liveTasks else liveTasks.take(2)
            items(visibleLiveTasks, key = { "live-${it.id}" }) { task ->
                ZCard(padding = PaddingValues(12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(task.filename, fontWeight = FontWeight.Medium, fontSize = 13.sp, maxLines = 1)
                            Spacer(Modifier.height(2.dp))
                            Text(
                                "${formatBytes(task.totalBytes)} · ${formatDate(task.createdAt)}",
                                color = TextMuted,
                                fontSize = 11.sp,
                            )
                            Spacer(Modifier.height(3.dp))
                            when (task.status) {
                                "COMPLETED" -> Text(
                                    when {
                                        task.deleteAfterTransfer && task.deleteDone -> "已导入并删除相机原片"
                                        task.deleteAfterTransfer && task.deleteError != null -> "已导入；删除相机原片失败：${task.deleteError}"
                                        task.deleteAfterTransfer -> "已导入；等待删除相机原片"
                                        else -> "已导入"
                                    },
                                    color = if (task.deleteError != null) WarnRed else OkGreen,
                                    fontSize = 11.sp,
                                )
                                "FAILED" -> Text("失败：${task.error ?: "未知原因"}", color = WarnRed, fontSize = 11.sp)
                                else -> Text(
                                    "${statusLabel(task.status)} ${(task.progress * 100).toInt()}% · ${formatBytes(task.committedOffset)} / ${formatBytes(task.totalBytes)}",
                                    color = Amber,
                                    fontSize = 11.sp,
                                )
                            }
                        }
                        when (task.status) {
                            "COMPLETED" -> Icon(Icons.Rounded.CheckCircle, null, tint = OkGreen, modifier = Modifier.size(20.dp))
                            "FAILED" -> OutlinedButton(
                                onClick = { vm.retryTask(task.id) },
                                contentPadding = PaddingValues(horizontal = 10.dp, vertical = 2.dp),
                            ) { Text("重试", fontSize = 12.sp) }
                            else -> CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp, color = Amber)
                        }
                    }
                }
            }
            if (liveTasks.size > 2) {
                item {
                    TextButton(
                        onClick = { showAllLiveTasks = !showAllLiveTasks },
                        contentPadding = PaddingValues(horizontal = 2.dp, vertical = 4.dp),
                    ) {
                        Text(if (showAllLiveTasks) "收起" else "显示全部 ${liveTasks.size} 条", fontSize = 12.sp)
                    }
                }
            }
        }
    }
}


@Composable
private fun StatBox(label: String, value: String, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier.padding(0.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(value, fontWeight = FontWeight.Bold, fontSize = 20.sp, color = MaterialTheme.colorScheme.onSurface)
        Text(label, color = TextMuted, fontSize = 10.sp)
    }
}