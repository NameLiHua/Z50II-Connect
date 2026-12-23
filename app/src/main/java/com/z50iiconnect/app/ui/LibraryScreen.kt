package com.z50iiconnect.app.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.z50iiconnect.app.data.CameraObjectEntity
import com.z50iiconnect.app.data.IndexCounts
import com.z50iiconnect.app.data.TaskStatus
import com.z50iiconnect.app.ptp.ConnectionState
import com.z50iiconnect.app.ptp.IndexSyncState
import com.z50iiconnect.ptp.logic.MediaKinds
import com.z50iiconnect.app.ui.theme.Amber
import com.z50iiconnect.app.ui.theme.BorderColor
import com.z50iiconnect.app.ui.theme.InfoBlue
import com.z50iiconnect.app.ui.theme.Ink
import com.z50iiconnect.app.ui.theme.OkGreen
import com.z50iiconnect.app.ui.theme.PhotoTagBackground
import com.z50iiconnect.app.ui.theme.Surface1
import com.z50iiconnect.app.ui.theme.Surface2
import com.z50iiconnect.app.ui.theme.TextMuted
import com.z50iiconnect.app.ui.theme.TrackColor
import com.z50iiconnect.app.ui.theme.WarnRed
import com.z50iiconnect.app.ui.theme.Z50Theme
import kotlinx.coroutines.launch
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

private enum class BrowseFilter(val label: String) {
    ALL("全部"),
    RAW("RAW"),
    JPEG("JPEG"),
    VIDEO("视频"),
    IMPORTED("已导入"),
    UNIMPORTED("未导入"),
    LOCKED("已锁定"),
    UNLOCKED("未锁定"),
}

@Composable
fun LibraryScreen(vm: MainViewModel, modifier: Modifier = Modifier) {
    val state by vm.connectionState.collectAsStateWithLifecycle()
    val index by vm.indexState.collectAsStateWithLifecycle()
    val counts by vm.counts.collectAsStateWithLifecycle()
    val objects by vm.allObjects.collectAsStateWithLifecycle()
    val settings by vm.settings.collectAsStateWithLifecycle()

    var filters by remember { mutableStateOf(setOf(BrowseFilter.ALL)) }
    var selection by remember { mutableStateOf(setOf<String>()) }
    var previewKey by remember { mutableStateOf<String?>(null) }
    var menu by remember { mutableStateOf(false) }

    val connected = state as? ConnectionState.Connected
    val visible = remember(objects, filters) {
        fun match(obj: CameraObjectEntity): Boolean {
            if (filters == setOf(BrowseFilter.ALL)) return obj.kindEnum.name != "OTHER"
            val raw = BrowseFilter.RAW in filters
            val jpeg = BrowseFilter.JPEG in filters
            val video = BrowseFilter.VIDEO in filters
            val typeRestricted = raw || jpeg || video
            val typeOk = !typeRestricted ||
                (raw && MediaKinds.isRaw(obj.ext)) ||
                (jpeg && (MediaKinds.isJpeg(obj.ext) || MediaKinds.isHeif(obj.ext) ||
                    obj.ext.equals("TIF", true) || obj.ext.equals("TIFF", true))) ||
                (video && obj.isVideo)
            val importOk = when {
                BrowseFilter.IMPORTED in filters && BrowseFilter.UNIMPORTED in filters -> true
                BrowseFilter.IMPORTED in filters -> obj.imported
                BrowseFilter.UNIMPORTED in filters -> !obj.imported
                else -> true
            }
            val lockOk = when {
                BrowseFilter.LOCKED in filters && BrowseFilter.UNLOCKED in filters -> true
                BrowseFilter.LOCKED in filters -> obj.isProtected
                BrowseFilter.UNLOCKED in filters -> !obj.isProtected
                else -> true
            }
            return typeOk && importOk && lockOk
        }
        objects.filter(::match)
            .sortedWith(
                compareByDescending<CameraObjectEntity> { it.captureTimeMs ?: 0L }.thenByDescending { it.handle },
            )
    }
    val photoCount = remember(objects) { objects.count { !it.isVideo && it.kindEnum.name != "OTHER" } }
    val videoCount = remember(objects) { objects.count { it.isVideo } }
    val groupedByDay = remember(visible) {
        visible.groupBy { dayLabel(it.captureTimeMs ?: 0L) }.toList()
    }
    val gridState = rememberLazyGridState()
    val scope = rememberCoroutineScope()
    LaunchedEffect(filters) { gridState.scrollToItem(0) }
    val selectionMode = selection.isNotEmpty()
    val selectedObjects = remember(selection, objects) { objects.filter { it.key in selection } }

    fun toggleFilter(f: BrowseFilter) {
        filters = if (f == BrowseFilter.ALL) {
            setOf(BrowseFilter.ALL)
        } else {
            val next = (filters - BrowseFilter.ALL).let { cur -> if (f in cur) cur - f else cur + f }
            next.ifEmpty { setOf(BrowseFilter.ALL) }
        }
        selection = emptySet()
        previewKey = null
    }

    Column(modifier = modifier.fillMaxSize()) {
        // Header
        Column(Modifier.padding(horizontal = 16.dp).padding(top = 8.dp, bottom = 4.dp)) {
            if (selectionMode) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = { selection = emptySet() }) { Icon(AppIcons.Close, "退出多选", tint = Amber) }
                    Text("已选 ${selection.size} 项", fontWeight = FontWeight.Bold, fontSize = 18.sp, modifier = Modifier.weight(1f))
                    TextButton(onClick = { selection = emptySet() }) { Text("取消") }
                }
            } else {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("相机相册", fontWeight = FontWeight.Bold, fontSize = 22.sp)
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.size(7.dp).clip(CircleShape).background(if (connected != null) OkGreen else Amber))
                            Spacer(Modifier.width(6.dp))
                            Text(
                                when {
                                    connected != null -> "${connected.cameraName} · ${connected.host} · ${if (connected.topology == "AP") "相机 Wi-Fi" else "手机热点"}"
                                    state is ConnectionState.Reconnecting -> "重连中…"
                                    else -> "未连接"
                                },
                                color = TextMuted,
                                fontSize = 11.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false),
                            )
                        }
                    }
                    IconButton(onClick = { vm.setDarkTheme(!settings.darkTheme) }) {
                        Icon(
                            if (settings.darkTheme) AppIcons.LightMode else AppIcons.DarkMode,
                            contentDescription = if (settings.darkTheme) "切换到白色主题" else "切换到深色主题",
                            tint = TextMuted,
                        )
                    }
                    IconButton(onClick = { vm.refreshIndex() }, enabled = connected != null) {
                        Icon(AppIcons.Refresh, "刷新索引", tint = if (connected != null) Amber else TextMuted)
                    }
                    IconButton(onClick = { vm.refreshCacheSize(); menu = true }) {
                        Icon(AppIcons.PhotoLibrary, "更多", tint = TextMuted)
                    }
                    DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                        DropdownMenuItem(text = { Text("刷新索引") }, onClick = { menu = false; vm.refreshIndex() })
                        DropdownMenuItem(
                            text = { Text("断开相机") },
                            enabled = connected != null,
                            onClick = { menu = false; vm.disconnect() },
                        )
                    }
                }
            }

            // Compact stats + sync strip
            Row(
                modifier = Modifier.fillMaxWidth().padding(top = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    "共 ${objects.size} 项（照片 $photoCount · 视频 $videoCount）· 已导入 ${counts.imported}",
                    color = TextMuted,
                    fontSize = 12.sp,
                    modifier = Modifier.weight(1f),
                )
                Text("当前 ${visible.size} 项", color = TextMuted, fontSize = 11.sp)
            }
            if (index.syncing) {
                Spacer(Modifier.height(8.dp))
                ZCard(padding = PaddingValues(10.dp), color = Surface2) {
                    val text = when {
                        index.cardsTotal > 0 && index.cardsDone < index.cardsTotal -> "正在读取存储卡列表…（${index.cardsDone}/${index.cardsTotal}）"
                        index.totalToLoad > 0 -> "正在读取照片信息 ${index.loadedCount}/${index.totalToLoad}，缩略图会边看边加载"
                        else -> index.lastMessage.ifBlank { "正在同步相机照片索引…" }
                    }
                    Text(text, color = Amber, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                    Spacer(Modifier.height(5.dp))
                    val p = when {
                        index.cardsTotal > 0 && index.cardsDone < index.cardsTotal -> index.cardsDone.toFloat() / index.cardsTotal
                        index.totalToLoad > 0 -> (index.loadedCount.toFloat() / index.totalToLoad).coerceIn(0f, 1f)
                        else -> 0f
                    }
                    if (p > 0f) LinearProgressIndicator(progress = { p }, modifier = Modifier.fillMaxWidth().height(3.dp), color = Amber, trackColor = TrackColor)
                    else LinearProgressIndicator(modifier = Modifier.fillMaxWidth().height(3.dp), color = Amber, trackColor = TrackColor)
                }
            } else if (counts.total > 0) {
                Spacer(Modifier.height(2.dp))
            }

            // Filter chips: one scrollable row, multi-select (OR within a group, AND across groups).
            androidx.compose.foundation.lazy.LazyRow(
                modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                items(BrowseFilter.entries.size, key = { "filter_${BrowseFilter.entries[it].name}" }) { idx ->
                    val f = BrowseFilter.entries[idx]
                    FilterChip(
                        label = f.label,
                        selected = f in filters,
                        onClick = { toggleFilter(f) },
                    )
                }
            }
            Row(
                modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                DeleteAfterTransferChip(
                    checked = settings.deleteAfterBrowse,
                    enabled = connected != null,
                    label = "传完删原片",
                    onCheckedChange = { vm.setDeleteAfterBrowse(it) },
                )
                InfoButton(
                    title = "传完删原片",
                    text = "开启后，每个传输成功的照片或视频会从相机存储卡中删除。\n\n只影响之后新加入队列的任务，删除前会逐个校验文件完整性，删除后无法恢复。",
                )
            }
        }

        Box(Modifier.weight(1f).fillMaxWidth()) {
            if (visible.isEmpty()) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    if (index.syncing) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            CircularProgressIndicator(color = Amber, strokeWidth = 3.dp, modifier = Modifier.size(28.dp))
                            Text("正在读取照片列表…", color = TextMuted, fontSize = 13.sp)
                        }
                    } else {
                        EmptyState(
                            icon = AppIcons.PhotoLibrary,
                            title = if (objects.isEmpty()) "还没有照片或视频" else "当前筛选下没有内容",
                            body = if (objects.isEmpty()) "确认相机存储卡有内容后点右上角刷新。" else "换一个筛选条件试试。",
                        )
                    }
                }
            } else {
                LazyVerticalGrid(
                    columns = GridCells.Adaptive(minSize = 104.dp),
                    state = gridState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = 3.dp, end = 3.dp, top = 6.dp, bottom = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    groupedByDay.forEach { (day, dayItems) ->
                        item(key = "day_$day", span = { GridItemSpan(maxLineSpan) }) {
                            Text(
                                "$day · ${dayItems.size}",
                                color = TextMuted,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium,
                                modifier = Modifier.fillMaxWidth().padding(start = 8.dp, top = 8.dp, bottom = 2.dp),
                            )
                        }
                        items(dayItems, key = { it.key }) { obj ->
                            val selected = obj.key in selection
                            ThumbCell(
                                obj = obj,
                                vm = vm,
                                selected = selected,
                                selectionMode = true,
                                onClick = {
                                    previewKey = obj.key
                                },
                                onToggleSelect = {
                                    selection = if (selected) selection - obj.key else selection + obj.key
                                },
                            )
                        }
                    }
                }
                if (gridState.firstVisibleItemIndex > 2) {
                    Surface(
                        shape = RoundedCornerShape(50),
                        color = Surface1,
                        contentColor = Amber,
                        border = BorderStroke(1.dp, BorderColor),
                        shadowElevation = 4.dp,
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .padding(14.dp)
                            .clickable { scope.launch { gridState.animateScrollToItem(0) } },
                    ) {
                        Text("↑ 最新", modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp), fontSize = 12.sp, fontWeight = FontWeight.Medium)
                    }
                }
            }
        }

        if (selectionMode) {
            Surface(color = Surface1, shadowElevation = 8.dp, modifier = Modifier.fillMaxWidth()) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    val allSelected = visible.isNotEmpty() && visible.all { it.key in selection }
                    TextButton(onClick = {
                        selection = if (allSelected) emptySet() else selection + visible.map { it.key }
                    }) {
                        Text(if (allSelected) "取消" else "全选", fontSize = 12.sp)
                    }
                    Spacer(Modifier.weight(1f))
                    Button(
                        onClick = {
                            if (selectedObjects.isNotEmpty()) {
                                vm.enqueueBrowse(selectedObjects)
                                selection = emptySet()
                            }
                        },
                        enabled = selectedObjects.isNotEmpty(),
                    ) {
                        Icon(AppIcons.Download, null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("下载 (${selectedObjects.size})", fontSize = 13.sp)
                    }
                }
            }
        }
    }

    val pk = previewKey
    if (pk != null && visible.isNotEmpty()) {
        PhotoPreviewOverlay(
            objects = visible,
            startKey = pk,
            vm = vm,
            deleteAfter = settings.deleteAfterBrowse,
            selectionKeys = selection,
            onToggleSelection = { obj ->
                selection = if (obj.key in selection) selection - obj.key else selection + obj.key
            },
            onClose = { previewKey = null },
        )
    }
}

@Composable
private fun FilterChip(label: String, selected: Boolean, onClick: () -> Unit) {
    Surface(
        shape = RoundedCornerShape(50),
        color = if (selected) Amber.copy(alpha = 0.14f) else Surface1,
        contentColor = if (selected) Amber else TextMuted,
        border = BorderStroke(1.dp, if (selected) Amber.copy(alpha = 0.55f) else BorderColor),
        modifier = Modifier.clickable(onClick = onClick),
    ) {
        Text(
            label,
            modifier = Modifier.padding(horizontal = 11.dp, vertical = 5.dp),
            fontSize = 12.sp,
            fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal,
        )
    }
}

private fun dayLabel(ms: Long): String {
    if (ms <= 0L) return "未知日期"
    val fmt = SimpleDateFormat("yyyy-MM-dd", Locale.getDefault())
    val day = fmt.format(Date(ms))
    val now = System.currentTimeMillis()
    return when (day) {
        fmt.format(Date(now)) -> "今天"
        fmt.format(Date(now - 24L * 60 * 60 * 1000)) -> "昨天"
        else -> day
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ThumbCell(
    obj: CameraObjectEntity,
    vm: MainViewModel,
    selected: Boolean,
    selectionMode: Boolean,
    onClick: () -> Unit,
    onToggleSelect: () -> Unit,
) {
    val conn by vm.connectionState.collectAsStateWithLifecycle()
    val connected = conn is ConnectionState.Connected
    val context = LocalContext.current
    var file by remember(obj.key) { mutableStateOf<File?>(vm.smallCached(obj)) }
    LaunchedEffect(obj.key, connected) {
        if (file == null && connected) {
            file = vm.loadSmall(obj)
        } else if (file == null && !connected) {
            vm.smallCached(obj)?.let { file = it }
        }
    }
    var durationMs by remember(obj.key) { mutableStateOf(-1L) }
    LaunchedEffect(obj.key, obj.imported) {
        if (obj.isVideo && obj.imported) {
            val uri = vm.mediaUriFor(obj)
            if (uri != null) durationMs = readVideoMeta(context, uri)?.durationMs ?: -1L
        }
    }
    val shape = RoundedCornerShape(6.dp)
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .aspectRatio(1f)
            .clip(shape)
            .background(com.z50iiconnect.app.ui.theme.Surface2)
            .then(if (selected) Modifier.border(2.dp, Amber, shape) else Modifier)
            .combinedClickable(onClick = onClick, onLongClick = onToggleSelect),
    ) {
        val f = file
        if (f != null) {
            ThumbImage(file = f, contentDescription = obj.filename.ifBlank { "照片 ${obj.handle}" }, modifier = Modifier.fillMaxSize())
        } else {
            Column(Modifier.fillMaxSize().padding(8.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                if (!obj.infoLoaded) {
                    CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 1.5.dp, color = TextMuted.copy(alpha = 0.5f))
                } else {
                    Text((obj.ext.ifBlank { "IMG" }).uppercase(), color = TextMuted.copy(alpha = 0.7f), fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.height(2.dp))
                    Text("#${obj.handle}", color = TextMuted.copy(alpha = 0.45f), fontSize = 10.sp)
                }
            }
        }
        // Top-left tag: only RAW / video are useful; ordinary JPEG/HEIF needs no badge.
        if (obj.infoLoaded) {
            val tag = when {
                obj.isVideo -> "视频"
                MediaKinds.isRaw(obj.ext) -> "RAW"
                else -> null
            }
            if (tag != null) {
                Row(Modifier.align(Alignment.TopStart).padding(5.dp)) {
                    SmallTag(tag, if (obj.isVideo) Color(0xFF7FD1FF) else Color(0xFFE7E9ED))
                }
            }
        }
        // Top-right: selection check or lock mark
        if (selectionMode) {
            Box(
                modifier = Modifier.align(Alignment.TopEnd).padding(2.dp).size(32.dp).clip(CircleShape).clickable(onClick = onToggleSelect),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier.size(21.dp).clip(CircleShape)
                        .background(if (selected) Amber else PhotoTagBackground.copy(alpha = 0.65f))
                        .border(1.dp, if (selected) Amber else Color.White.copy(alpha = 0.7f), CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    if (selected) Icon(AppIcons.CheckCircle, "已选中", tint = Ink, modifier = Modifier.size(17.dp))
                }
            }
            if (obj.isProtected) {
                Box(
                    modifier = Modifier.align(Alignment.TopEnd).padding(top = 35.dp, end = 6.dp).size(19.dp).clip(CircleShape).background(Amber.copy(alpha = 0.92f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(AppIcons.Lock, "已锁定", tint = Ink, modifier = Modifier.size(11.dp))
                }
            }
        } else if (obj.isProtected) {
            Box(
                modifier = Modifier.align(Alignment.TopEnd).padding(5.dp).size(20.dp).clip(CircleShape).background(Amber.copy(alpha = 0.92f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(AppIcons.Lock, "已锁定", tint = Ink, modifier = Modifier.size(12.dp))
            }
        }
        // Bottom gradient + imported mark / filename
        Box(
            modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(24.dp)
                .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.65f)))),
        )
        if (obj.imported) {
            Row(Modifier.align(Alignment.BottomStart).padding(start = 5.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(AppIcons.CheckCircle, "已导入", tint = OkGreen, modifier = Modifier.size(12.dp))
                Spacer(Modifier.width(3.dp))
                Text("已导入", color = OkGreen, fontSize = 9.sp, fontWeight = FontWeight.Medium)
            }
        }
        if (obj.isVideo && durationMs > 0) {
            Text(
                formatDuration(durationMs),
                color = Color.White,
                fontSize = 9.sp,
                fontWeight = FontWeight.Medium,
                modifier = Modifier.align(Alignment.BottomEnd).padding(end = 5.dp, bottom = 4.dp),
            )
        }
    }
}

@Composable
private fun PreviewPage(obj: CameraObjectEntity, vm: MainViewModel, connected: Boolean) {
    val small = remember(obj.key) { vm.smallCached(obj) }
    var large by remember(obj.key) { mutableStateOf(vm.largeCached(obj)) }
    var loading by remember(obj.key) { mutableStateOf(large == null) }
    LaunchedEffect(obj.key, connected) {
        if (large == null && connected) {
            loading = true
            val loaded = vm.loadLarge(obj) ?: vm.smallCached(obj)
            if (loaded != null) large = loaded
            loading = false
        } else if (large == null) {
            vm.smallCached(obj)?.let { large = it }
            loading = false
        }
    }
    Box(
        modifier = Modifier.fillMaxSize().background(Color.Black),
        contentAlignment = Alignment.Center,
    ) {
        val f = large ?: small
        if (f != null) {
            ThumbImage(
                file = f,
                contentDescription = obj.filename,
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize().padding(4.dp),
            )
        } else {
            Text("暂无预览", color = TextMuted, fontSize = 13.sp)
        }
        if (loading) {
            Surface(shape = RoundedCornerShape(50), color = PhotoTagBackground, modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 14.dp)) {
                Row(Modifier.padding(horizontal = 12.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(Modifier.size(13.dp), strokeWidth = 1.5.dp, color = Amber)
                    Spacer(Modifier.width(7.dp))
                    Text("正在加载大预览…", color = Color.White, fontSize = 11.sp)
                }
            }
        }
    }
}

/**
 * Full-screen gallery preview shared by the Browse and Locked pages.
 * Swiping left/right moves to the previous/next item in [objects] (same order as the page list).
 * The gallery itself always uses the dark palette so photos are judged against a neutral black matte.
 */
@Composable
fun PhotoPreviewOverlay(
    objects: List<CameraObjectEntity>,
    startKey: String,
    vm: MainViewModel,
    deleteAfter: Boolean,
    lockedMode: Boolean = false,
    selectionKeys: Set<String>? = null,
    onToggleSelection: ((CameraObjectEntity) -> Unit)? = null,
    onClose: () -> Unit,
) {
    if (objects.isEmpty()) {
        LaunchedEffect(Unit) { onClose() }
        return
    }
    val conn by vm.connectionState.collectAsStateWithLifecycle()
    val connected = conn is ConnectionState.Connected
    val context = LocalContext.current
    val tasks by vm.tasks.collectAsStateWithLifecycle()
    val initialIndex = remember(objects.size) {
        objects.indexOfFirst { it.key == startKey }.let { if (it >= 0) it else 0 }
    }
    val pagerState = rememberPagerState(initialPage = initialIndex, pageCount = { objects.size })
    LaunchedEffect(objects.size) {
        if (objects.isEmpty()) onClose()
        else if (pagerState.currentPage > objects.lastIndex) pagerState.scrollToPage(objects.lastIndex)
    }
    val page = pagerState.currentPage.coerceIn(0, objects.lastIndex)
    val latest = objects[page]
    // Warm the neighbouring full previews so a swipe usually hits the on-disk cache immediately.
    // Cancelling this effect (fast swiping / closing) cancels the queued PTP jobs via ThumbRepository.
    LaunchedEffect(page, connected, objects.size) {
        if (!connected) return@LaunchedEffect
        for (idx in listOf(page + 1, page - 1)) {
            if (idx in objects.indices) {
                launch { vm.loadLarge(objects[idx]) }
            }
        }
    }
    val activeTask = tasks.firstOrNull {
        it.cameraKey == latest.cameraKey && it.storageId == latest.storageId &&
            it.handle == latest.handle && it.totalBytes == latest.size &&
            it.status != TaskStatus.CANCELLED
    }
    var latestUri by remember(latest.key) { mutableStateOf<String?>(null) }
    LaunchedEffect(latest.key, latest.imported, activeTask?.status) {
        latestUri = if (latest.isVideo && (latest.imported || activeTask?.status == "COMPLETED")) {
            vm.mediaUriFor(latest) ?: activeTask?.mediaUri
        } else null
    }
    var latestMeta by remember(latest.key) { mutableStateOf<VideoMeta?>(null) }
    LaunchedEffect(latestUri) {
        val uri = latestUri
        latestMeta = if (uri != null) readVideoMeta(context, uri) else null
    }
    val shownW = if (latest.width > 0) latest.width else latestMeta?.width ?: 0
    val shownH = if (latest.height > 0) latest.height else latestMeta?.height ?: 0
    val useDelete = deleteAfter

    Dialog(
        onDismissRequest = onClose,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        Z50Theme(darkTheme = true) {
            Surface(modifier = Modifier.fillMaxSize(), color = Color(0xFF08090B)) {
                Column(Modifier.fillMaxSize().safeDrawingPadding()) {
                    // Top bar
                    Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        IconButton(onClick = onClose) { Icon(AppIcons.Close, "返回", tint = Color.White) }
                        Column(Modifier.weight(1f)) {
                            Text(
                                latest.filename.ifBlank { if (latest.isVideo) "视频 #${latest.handle}" else "照片 #${latest.handle}" },
                                fontWeight = FontWeight.SemiBold,
                                fontSize = 15.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                listOfNotNull(
                                    "视频".takeIf { latest.isVideo },
                                    latest.ext.uppercase().takeIf { it.isNotBlank() },
                                    if (latest.size > 0) formatBytes(latest.size) else null,
                                    "${shownW}×${shownH}".takeIf { shownW > 0 && shownH > 0 },
                                    formatDuration(latestMeta?.durationMs ?: -1L).takeIf { it.isNotBlank() },
                                    formatDate(latest.captureTimeMs).takeIf { it != "—" },
                                    "${page + 1}/${objects.size} · 左右滑动切换",
                                ).joinToString(" · "),
                                color = TextMuted,
                                fontSize = 11.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        if (latest.isProtected) {
                            Spacer(Modifier.width(6.dp))
                            Pill("已锁定", Amber, icon = AppIcons.Lock)
                            Spacer(Modifier.width(8.dp))
                        }
                        if (selectionKeys != null && onToggleSelection != null) {
                            val checked = latest.key in selectionKeys
                            IconButton(onClick = { onToggleSelection(latest) }) {
                                Icon(
                                    if (checked) AppIcons.CheckCircle else AppIcons.AddCircleOutline,
                                    contentDescription = if (checked) "取消选中" else "选中",
                                    tint = if (checked) Amber else Color.White,
                                )
                            }
                        }
                    }

                    // Swipeable image area
                    HorizontalPager(
                        state = pagerState,
                        modifier = Modifier.weight(1f).fillMaxWidth(),
                        key = { objects[it].key },
                    ) { pageIndex ->
                        val item = objects[pageIndex]
                        PreviewPage(obj = item, vm = vm, connected = connected)
                    }

                    // Info + full-width action for the currently visible item.
                    // Status text and the primary button are stacked so long status text can never squeeze
                    // or clip the button; the full-width 48dp button stays reachable above the nav bar.
                    Surface(color = Surface1, modifier = Modifier.fillMaxWidth()) {
                        Column(
                            modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 26.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Row(verticalAlignment = Alignment.Top) {
                                Column(Modifier.weight(1f)) {
                                    Text(
                                        when {
                                            activeTask != null && activeTask.status in TaskStatus.IN_PROGRESS ->
                                                "${statusLabel(activeTask.status)} · ${(activeTask.progress * 100).toInt()}%（${formatBytes(activeTask.committedOffset)} / ${formatBytes(activeTask.totalBytes)}）"
                                            activeTask?.status == "FAILED" -> "上次传输失败：${activeTask.error ?: "未知原因"}"
                                            activeTask?.status == "COMPLETED" && activeTask.deleteAfterTransfer -> when {
                                                activeTask.deleteDone -> "已导入手机并删除相机原片 · ${formatBytes(latest.size)}"
                                                activeTask.deleteError != null -> "已导入手机；删除相机原片失败：${activeTask.deleteError}"
                                                else -> "已导入手机；等待删除相机原片"
                                            }
                                            activeTask?.status == "COMPLETED" || latest.imported -> "已导入手机 · ${formatBytes(latest.size)}"
                                            latest.infoLoaded && latest.size > 0 -> "尚未导入 · ${formatBytes(latest.size)}"
                                            else -> "尚未导入"
                                        },
                                        color = when {
                                            activeTask?.deleteError != null -> WarnRed
                                            latest.imported || activeTask?.status == "COMPLETED" -> OkGreen
                                            activeTask?.status == "FAILED" -> WarnRed
                                            else -> Amber
                                        },
                                        fontSize = 13.sp,
                                        lineHeight = 18.sp,
                                        fontWeight = FontWeight.Medium,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Spacer(Modifier.height(2.dp))
                                    Text(
                                        "存储位置：${if (latest.storageId == 0xFFFFFFFFL) "机内内存" else "SD 卡"}",
                                        color = TextMuted,
                                        fontSize = 11.sp,
                                    )
                                    if (useDelete && !latest.imported && activeTask == null) {
                                        Spacer(Modifier.height(2.dp))
                                        Text("提示：下载成功后删除相机原片", color = WarnRed, fontSize = 11.sp, lineHeight = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    }
                                }
                                if (latest.imported || activeTask?.status == "COMPLETED") {
                                    Spacer(Modifier.width(8.dp))
                                    Pill("已导入", OkGreen, icon = AppIcons.CheckCircle)
                                }
                            }

                            when {
                                activeTask?.status == "FAILED" -> {
                                    Button(
                                        onClick = { vm.retryTask(activeTask.id) },
                                        modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp),
                                        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
                                    ) {
                                        Icon(AppIcons.Refresh, null, modifier = Modifier.size(17.dp))
                                        Spacer(Modifier.width(6.dp))
                                        Text("重试", fontSize = 14.sp, lineHeight = 20.sp)
                                    }
                                }
                                !latest.imported && activeTask == null -> {
                                    Button(
                                        onClick = {
                                            if (lockedMode) vm.enqueueLocked(listOf(latest)) else vm.enqueueBrowse(listOf(latest))
                                            vm.ensureServiceForTransfer()
                                        },
                                        enabled = connected && latest.infoLoaded && latest.size > 0,
                                        modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp),
                                        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
                                    ) {
                                        Icon(AppIcons.CloudDownload, null, modifier = Modifier.size(17.dp))
                                        Spacer(Modifier.width(6.dp))
                                        Text(
                                            if (useDelete) "下载并删除" else "下载",
                                            fontSize = 14.sp, lineHeight = 20.sp, fontWeight = FontWeight.Medium,
                                        )
                                    }
                                }
                                !latest.imported && activeTask != null -> {
                                    Button(
                                        onClick = {},
                                        enabled = false,
                                        modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp),
                                        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
                                    ) {
                                        Text(statusLabel(activeTask.status), fontSize = 14.sp, lineHeight = 20.sp)
                                    }
                                }
                                latest.isVideo && (latest.imported || activeTask?.status == "COMPLETED") -> {
                                    Button(
                                        onClick = { latestUri?.let { playVideo(context, it) } },
                                        enabled = latestUri != null,
                                        modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp),
                                        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
                                    ) {
                                        Icon(AppIcons.PlayArrow, null, modifier = Modifier.size(18.dp))
                                        Spacer(Modifier.width(6.dp))
                                        Text("播放", fontSize = 14.sp, lineHeight = 20.sp, fontWeight = FontWeight.Medium)
                                    }
                                }
                            }
                            if (activeTask?.status == "FAILED") {
                                Text("其他文件继续排队。", color = TextMuted, fontSize = 11.sp)
                            }
                            if (!connected && activeTask == null) {
                                Text("当前未连接相机，无法加载大预览；已缓存的缩略图仍可离线查看。", color = TextMuted, fontSize = 11.sp)
                            }
                        }
                    }
                }
            }
        }
    }
}

fun statusLabel(status: String): String = when (status) {
    "QUEUED" -> "排队中"
    "PARTIAL" -> "续传中"
    "WAITING_RETRY" -> "等待重试"
    "VERIFYING" -> "校验中"
    "FAILED" -> "失败"
    "COMPLETED" -> "已完成"
    "CANCELLED" -> "已取消"
    "IN_PROGRESS" -> "传输中"
    else -> status
}