package com.z50iiconnect.app.ui

import android.content.Intent
import android.media.MediaMetadataRetriever
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.CloudDownload
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.z50iiconnect.app.data.CameraObjectEntity
import com.z50iiconnect.app.ptp.ConnectionState
import com.z50iiconnect.app.ui.theme.Amber
import com.z50iiconnect.app.ui.theme.InfoBlue
import com.z50iiconnect.app.ui.theme.Ink
import com.z50iiconnect.app.ui.theme.OkGreen
import com.z50iiconnect.app.ui.theme.Surface2
import com.z50iiconnect.app.ui.theme.TextMuted
import com.z50iiconnect.app.ui.theme.WarnRed
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.util.Locale

private enum class VideoFilter(val label: String) { ALL("全部视频"), PENDING("未导入"), DONE("已导入") }

@Composable
fun VideoScreen(vm: MainViewModel, modifier: Modifier = Modifier) {
    val conn by vm.connectionState.collectAsStateWithLifecycle()
    val objects by vm.allObjects.collectAsStateWithLifecycle()
    val settings by vm.settings.collectAsStateWithLifecycle()
    val connected = conn is ConnectionState.Connected
    var filter by remember { mutableStateOf(VideoFilter.ALL) }
    var selection by remember { mutableStateOf(setOf<String>()) }

    val videos = remember(objects) { objects.filter { it.isVideo && it.infoLoaded } }
    val visible = remember(videos, filter) {
        when (filter) {
            VideoFilter.ALL -> videos
            VideoFilter.PENDING -> videos.filter { !it.imported }
            VideoFilter.DONE -> videos.filter { it.imported }
        }
    }
    val selectedObjects = remember(selection, videos) { videos.filter { it.key in selection } }
    val selectedBytes = selectedObjects.sumOf { it.size }
    val totalBytes = videos.sumOf { it.size }

    Column(modifier = modifier.fillMaxSize()) {
        Column(Modifier.padding(horizontal = 16.dp).padding(top = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("相机视频", fontWeight = FontWeight.Bold, fontSize = 22.sp)
                    Text(
                        "共 ${videos.size} 个 · ${formatBytes(totalBytes)} · 已导入 ${videos.count { it.imported }}",
                        color = TextMuted,
                        fontSize = 12.sp,
                    )
                }
                IconButton(onClick = { vm.refreshIndex() }, enabled = connected) {
                    Icon(Icons.Rounded.Refresh, "刷新索引", tint = if (connected) Amber else TextMuted)
                }
            }
            Spacer(Modifier.height(8.dp))
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(VideoFilter.values().size, key = { VideoFilter.values()[it].name }) { idx ->
                    val f = VideoFilter.values()[idx]
                    val sel = f == filter
                    Surface(
                        shape = RoundedCornerShape(50),
                        color = if (sel) Amber else com.z50iiconnect.app.ui.theme.Surface1,
                        contentColor = if (sel) Ink else TextMuted,
                        modifier = Modifier.clickable { filter = f; selection = emptySet() },
                    ) {
                        Text(f.label, modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp), fontSize = 12.sp, fontWeight = if (sel) FontWeight.Bold else FontWeight.Normal)
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                DeleteAfterTransferChip(
                    checked = settings.deleteAfterVideo,
                    enabled = connected,
                    onCheckedChange = { vm.setDeleteAfterVideo(it) },
                )
                Spacer(Modifier.weight(1f))
                if (visible.any { !it.imported && it.key !in selection }) {
                    TextButton(
                        onClick = { selection = selection + visible.filter { !it.imported }.map { it.key } },
                        contentPadding = PaddingValues(horizontal = 6.dp, vertical = 0.dp),
                    ) {
                        Text("全选未导入", fontSize = 12.sp)
                    }
                }
            }
            Spacer(Modifier.height(4.dp))
        }

        Box(Modifier.weight(1f).fillMaxWidth()) {
            if (visible.isEmpty()) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    EmptyState(
                        icon = Icons.Rounded.Movie,
                        title = if (videos.isEmpty()) "还没有发现视频" else "当前筛选下没有视频",
                        body = if (videos.isEmpty()) "连接相机后点右上角刷新。" else "切换筛选条件试试。",
                    )
                }
            } else {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(16.dp, 6.dp, 16.dp, 16.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    items(visible, key = { it.key }) { obj ->
                        val checked = obj.key in selection
                        VideoRow(
                            obj = obj,
                            vm = vm,
                            connected = connected,
                            checked = checked,
                            onToggle = { selection = if (checked) selection - obj.key else selection + obj.key },
                        )
                    }
                }
            }
        }

        if (selection.isNotEmpty()) {
            Surface(color = com.z50iiconnect.app.ui.theme.Surface1, shadowElevation = 8.dp, modifier = Modifier.fillMaxWidth()) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text("已选 ${selection.size} 个 · ${formatBytes(selectedBytes)}", color = Amber, fontSize = 12.sp, modifier = Modifier.weight(1f))
                    TextButton(onClick = { selection = emptySet() }) { Text("清空", fontSize = 12.sp) }
                    Button(
                        onClick = {
                            vm.enqueueVideos(selectedObjects)
                            vm.ensureServiceForTransfer()
                            selection = emptySet()
                        },
                        enabled = connected,
                        contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
                    ) {
                        Icon(Icons.Rounded.CloudDownload, null, modifier = Modifier.size(15.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("下载 (${selection.size})", fontSize = 12.sp)
                    }
                }
            }
        }
    }
}

@Composable
private fun VideoRow(obj: CameraObjectEntity, vm: MainViewModel, connected: Boolean, checked: Boolean, onToggle: () -> Unit) {
    val conn by vm.connectionState.collectAsStateWithLifecycle()
    val isConnected = conn is ConnectionState.Connected
    val tasks by vm.tasks.collectAsStateWithLifecycle()
    val activeTask = tasks.firstOrNull { it.cameraKey == obj.cameraKey && it.storageId == obj.storageId && it.handle == obj.handle && it.totalBytes == obj.size }
    val ctx = LocalContext.current
    var file by remember(obj.key) { mutableStateOf<File?>(vm.smallCached(obj)) }
    LaunchedEffect(obj.key, isConnected) {
        if (file == null && isConnected) file = vm.loadSmall(obj)
    }
    var mediaUri by remember(obj.key) { mutableStateOf<String?>(null) }
    LaunchedEffect(obj.key, obj.imported, activeTask?.status) {
        if (obj.imported || activeTask?.status == "COMPLETED") {
            mediaUri = vm.mediaUriFor(obj) ?: activeTask?.mediaUri
        }
    }
    var durationMs by remember(obj.key) { mutableStateOf(-1L) }
    var metaWidth by remember(obj.key) { mutableStateOf(0) }
    var metaHeight by remember(obj.key) { mutableStateOf(0) }
    LaunchedEffect(mediaUri) {
        val uri = mediaUri ?: return@LaunchedEffect
        val meta = withContext(Dispatchers.IO) {
            runCatching {
                val r = MediaMetadataRetriever()
                try {
                    r.setDataSource(ctx, Uri.parse(uri))
                    val d = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: -1L
                    val w = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
                    val h = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
                    Triple(d, w, h)
                } finally {
                    runCatching { r.release() }
                }
            }.getOrNull()
        }
        if (meta != null) {
            durationMs = meta.first
            metaWidth = meta.second
            metaHeight = meta.third
        }
    }
    val shownW = if (obj.width > 0) obj.width else metaWidth
    val shownH = if (obj.height > 0) obj.height else metaHeight
    fun playVideo() {
        val uri = mediaUri ?: return
        runCatching {
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(Uri.parse(uri), "video/*")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            ctx.startActivity(intent)
        }
    }
    ZCard(padding = PaddingValues(10.dp), onClick = onToggle) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                modifier = Modifier.width(104.dp).aspectRatio(16f / 9f).clip(RoundedCornerShape(8.dp)).background(com.z50iiconnect.app.ui.theme.Surface2),
                contentAlignment = Alignment.Center,
            ) {
                val f = file
                if (f != null) {
                    ThumbImage(file = f, contentDescription = obj.filename, modifier = Modifier.fillMaxSize())
                } else {
                    Icon(Icons.Rounded.Movie, null, tint = TextMuted.copy(alpha = 0.6f), modifier = Modifier.size(28.dp))
                }
                Box(Modifier.align(Alignment.BottomStart).padding(4.dp)) {
                    SmallTag(obj.ext.uppercase(), Color(0xFF7FD1FF))
                }
                if (activeTask != null && activeTask.status in setOf("QUEUED", "PARTIAL", "WAITING_RETRY", "VERIFYING")) {
                    Box(
                        Modifier.align(Alignment.BottomStart).fillMaxWidth().height(3.dp).background(Surface2),
                    ) {
                        Box(Modifier.fillMaxWidth(activeTask.progress).height(3.dp).background(Amber))
                    }
                }
            }
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(obj.filename.ifBlank { "视频 #${obj.handle}" }, fontWeight = FontWeight.Medium, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Spacer(Modifier.height(3.dp))
                Text(
                    listOfNotNull(
                        formatBytes(obj.size),
                        "${shownW}×${shownH}".takeIf { shownW > 0 && shownH > 0 },
                        formatDuration(durationMs).takeIf { durationMs > 0 },
                        formatDate(obj.captureTimeMs).takeIf { it != "—" },
                    ).joinToString(" · "),
                    color = TextMuted,
                    fontSize = 11.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(5.dp))
                when {
                    activeTask != null && activeTask.status == "COMPLETED" -> Text(
                        when {
                            activeTask.deleteAfterTransfer && activeTask.deleteDone -> "已下载并删除相机原片"
                            activeTask.deleteAfterTransfer && activeTask.deleteError != null -> "已下载；删原片失败：${activeTask.deleteError}"
                            activeTask.deleteAfterTransfer -> "已下载；等待删原片"
                            else -> "已下载"
                        },
                        color = if (activeTask.deleteError != null) WarnRed else OkGreen,
                        fontSize = 10.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    activeTask != null && activeTask.status == "FAILED" -> Text("失败：${activeTask.error ?: "未知原因"}", color = WarnRed, fontSize = 10.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    activeTask != null -> Text(
                        "${statusLabel(activeTask.status)} ${(activeTask.progress * 100).toInt()}% · ${formatBytes(activeTask.committedOffset)}/${formatBytes(activeTask.totalBytes)}",
                        color = Amber,
                        fontSize = 10.sp,
                        lineHeight = 14.sp,
                    )
                    obj.imported -> Text("已导入", color = OkGreen, fontSize = 10.sp)
                    else -> Text("未下载", color = TextMuted, fontSize = 10.sp)
                }
            }
            Spacer(Modifier.width(8.dp))
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Box(
                    Modifier.size(22.dp).clip(CircleShape).background(if (checked) Amber else Color.Transparent)
                        .then(if (checked) Modifier else Modifier.background(Surface2, CircleShape)),
                    contentAlignment = Alignment.Center,
                ) {
                    if (checked) Icon(Icons.Rounded.CheckCircle, null, tint = Ink, modifier = Modifier.size(18.dp))
                }
                when {
                    activeTask?.status == "FAILED" -> OutlinedButton(
                        onClick = { vm.retryTask(activeTask.id) },
                        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp),
                    ) { Text("重试", fontSize = 11.sp) }
                    activeTask != null && activeTask.status != "COMPLETED" -> Unit
                    obj.imported || mediaUri != null -> OutlinedButton(
                        onClick = { playVideo() },
                        enabled = mediaUri != null,
                        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp),
                    ) {
                        Icon(Icons.Rounded.PlayArrow, null, modifier = Modifier.size(15.dp))
                        Text("播放", fontSize = 11.sp)
                    }
                    else -> Button(
                        onClick = { vm.enqueueVideos(listOf(obj)); vm.ensureServiceForTransfer() },
                        enabled = connected,
                        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp),
                    ) {
                        Icon(Icons.Rounded.Download, null, modifier = Modifier.size(13.dp))
                        Spacer(Modifier.width(2.dp))
                        Text("下载", fontSize = 11.sp)
                    }
                }
            }
        }
    }
}

private fun formatMb(bytes: Int): String = String.format(Locale.US, "%.1f MiB", bytes / 1024.0 / 1024.0)

private fun formatDuration(ms: Long): String {
    if (ms <= 0) return ""
    val totalSec = ms / 1000
    val h = totalSec / 3600
    val m = (totalSec % 3600) / 60
    val s = totalSec % 60
    return if (h > 0) String.format(Locale.US, "%d:%02d:%02d", h, m, s)
    else String.format(Locale.US, "%d:%02d", m, s)
}