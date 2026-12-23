package com.z50iiconnect.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.z50iiconnect.app.data.ObjectKeys
import com.z50iiconnect.app.ptp.ConnectionState
import com.z50iiconnect.app.ui.theme.AccentGradientEnd
import com.z50iiconnect.app.ui.theme.AccentGradientStart
import com.z50iiconnect.app.ui.theme.Amber
import com.z50iiconnect.app.ui.theme.OkGreen
import com.z50iiconnect.app.ui.theme.Surface1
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
    val statusColor = when {
        live.active && live.paused -> Amber
        live.active -> OkGreen
        else -> TextMuted
    }
    val iconColor = if (live.active) OkGreen else Amber
    val statusTitle = when {
        live.active && live.paused -> "等待相机连接"
        live.active -> "监听中"
        else -> "未开启"
    }
    val shortStatus = when {
        live.active && live.paused -> "等待连接"
        live.active -> "监听中"
        else -> "未开启"
    }
    val formatText = when (settings.transferFormat) {
        com.z50iiconnect.ptp.logic.TransferFormat.JPEG -> "JPEG"
        com.z50iiconnect.ptp.logic.TransferFormat.RAW -> "RAW"
        else -> "全部"
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp, 12.dp, 16.dp, 110.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("即拍即传", fontSize = 22.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                StatusDotLabel(text = shortStatus, color = statusColor)
            }
        }

        item {
            ZCard(color = Surface1, padding = PaddingValues(0.dp)) {
                Box(Modifier.fillMaxWidth()) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .size(190.dp)
                            .background(
                                Brush.radialGradient(
                                    listOf(AccentGradientEnd.copy(alpha = 0.14f), Color.Transparent),
                                ),
                                CircleShape,
                            ),
                    )
                    Column(
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 20.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Box(Modifier.size(84.dp), contentAlignment = Alignment.Center) {
                            Box(Modifier.size(84.dp).border(1.dp, iconColor.copy(alpha = 0.16f), CircleShape))
                            Box(Modifier.size(64.dp).border(1.dp, iconColor.copy(alpha = 0.28f), CircleShape))
                            Box(
                                modifier = Modifier
                                    .size(46.dp)
                                    .clip(CircleShape)
                                    .background(
                                        Brush.verticalGradient(
                                            listOf(
                                                AccentGradientStart.copy(alpha = 0.55f),
                                                AccentGradientEnd.copy(alpha = 0.24f),
                                            ),
                                        ),
                                    ),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(AppIcons.Bolt, null, tint = iconColor, modifier = Modifier.size(24.dp))
                            }
                        }
                        Spacer(Modifier.height(12.dp))
                        Text(statusTitle, color = iconColor, fontWeight = FontWeight.Bold, fontSize = 18.sp)
                        Spacer(Modifier.height(3.dp))
                        Text(
                            if (live.active) "新拍照片和视频自动传" else "开启后自动传新拍照片和视频",
                            color = TextMuted,
                            fontSize = 12.sp,
                            lineHeight = 17.sp,
                        )
                        Spacer(Modifier.height(16.dp))
                        if (live.active) {
                            OutlinedButton(
                                onClick = { vm.disableLive() },
                                modifier = Modifier.fillMaxWidth().height(52.dp),
                                shape = RoundedCornerShape(16.dp),
                                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 10.dp),
                            ) {
                                Text("关闭即拍即传", fontSize = 15.sp, fontWeight = FontWeight.Medium)
                            }
                        } else {
                            PrimaryGradientButton(
                                text = "开启即拍即传",
                                icon = AppIcons.Bolt,
                                onClick = { vm.enableLive() },
                                modifier = Modifier.fillMaxWidth(),
                                height = 54.dp,
                            )
                        }
                        Spacer(Modifier.height(10.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            DeleteAfterTransferChip(
                                checked = settings.deleteAfterLive,
                                label = "传完删原片",
                                onCheckedChange = { vm.setDeleteAfterLive(it) },
                            )
                            InfoButton(
                                title = "传完删原片",
                                text = "开启后，新拍的照片和视频传输并校验成功后会从相机存储卡中删除。\n\n删除前会逐个校验文件完整性，删除后无法恢复。",
                            )
                            Spacer(Modifier.weight(1f))
                            Text("照片 $formatText · 视频", color = TextMuted, fontSize = 11.sp)
                        }

                        if (live.active) {
                            Spacer(Modifier.height(14.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                StatBox("基线", "${live.baselineCount}", Modifier.weight(1f))
                                StatBox("发现", "${live.detected}", Modifier.weight(1f))
                                StatBox("待传", "${summary.pending}", Modifier.weight(1f))
                            }
                            if (live.lastDetectedName.isNotBlank()) {
                                Spacer(Modifier.height(10.dp))
                                Text("最近发现：${live.lastDetectedName}", color = Amber, fontSize = 12.sp)
                            }
                        }
                        if (live.lastMessage.isNotBlank()) {
                            Spacer(Modifier.height(10.dp))
                            Text(
                                live.lastMessage,
                                color = TextMuted,
                                fontSize = 12.sp,
                                lineHeight = 17.sp,
                                textAlign = TextAlign.Center,
                                modifier = Modifier.fillMaxWidth(),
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
                            "COMPLETED" -> Icon(AppIcons.CheckCircle, null, tint = OkGreen, modifier = Modifier.size(20.dp))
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
                        Text(if (showAllLiveTasks) "收起" else "全部 ${liveTasks.size}", fontSize = 12.sp)
                    }
                }
            }
        }
    }
}

@Composable
private fun StatBox(label: String, value: String, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(14.dp))
            .background(Surface2)
            .padding(vertical = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(value, fontWeight = FontWeight.Bold, fontSize = 20.sp, color = MaterialTheme.colorScheme.onSurface)
        Text(label, color = TextMuted, fontSize = 10.sp)
    }
}