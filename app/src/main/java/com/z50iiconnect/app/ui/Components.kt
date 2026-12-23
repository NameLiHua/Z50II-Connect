package com.z50iiconnect.app.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import coil.request.ImageRequest
import com.z50iiconnect.app.ui.theme.AccentGradientEnd
import com.z50iiconnect.app.ui.theme.AccentGradientStart
import com.z50iiconnect.app.ui.theme.Amber
import com.z50iiconnect.app.ui.theme.BorderColor
import com.z50iiconnect.app.ui.theme.Ink
import com.z50iiconnect.app.ui.theme.OkGreen
import com.z50iiconnect.app.ui.theme.OnAccentGradient
import com.z50iiconnect.app.ui.theme.PhotoTagBackground
import com.z50iiconnect.app.ui.theme.Surface1
import com.z50iiconnect.app.ui.theme.Surface2
import com.z50iiconnect.app.ui.theme.TextMuted
import com.z50iiconnect.app.ui.theme.WarnRed
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

fun formatBytes(bytes: Long): String = when {
    bytes >= 1024L * 1024 * 1024 -> "%.2f GB".format(Locale.US, bytes / 1024.0 / 1024.0 / 1024.0)
    bytes >= 1024L * 1024 -> "%.1f MB".format(Locale.US, bytes / 1024.0 / 1024.0)
    bytes >= 1024L -> "%.0f KB".format(Locale.US, bytes / 1024.0)
    else -> "$bytes B"
}

fun formatSpeed(bytesPerSec: Long): String = when {
    bytesPerSec <= 0L -> "—"
    bytesPerSec >= 1024L * 1024 -> "%.1f MB/s".format(Locale.US, bytesPerSec / 1024.0 / 1024.0)
    bytesPerSec >= 1024L -> "%.0f KB/s".format(Locale.US, bytesPerSec / 1024.0)
    else -> "$bytesPerSec B/s"
}

fun formatEta(seconds: Long): String = when {
    seconds < 0L -> "—"
    seconds >= 3600L -> "%d小时%02d分".format(Locale.US, seconds / 3600L, (seconds % 3600L) / 60L)
    seconds >= 60L -> "%d分%02d秒".format(Locale.US, seconds / 60L, seconds % 60L)
    else -> "${seconds}秒"
}

fun formatDate(ms: Long?): String {
    if (ms == null || ms <= 0) return "—"
    return SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.getDefault()).format(Date(ms))
}

@Composable
fun ZCard(
    modifier: Modifier = Modifier,
    onClick: (() -> Unit)? = null,
    padding: PaddingValues = PaddingValues(14.dp),
    color: Color = Surface1,
    content: @Composable ColumnScope.() -> Unit,
) {
    val shape = RoundedCornerShape(20.dp)
    val base = modifier
        .fillMaxWidth()
        .clip(shape)
        .background(color)
        .border(BorderStroke(1.dp, BorderColor), shape)
    Surface(
        modifier = if (onClick != null) base.clickable(onClick = onClick) else base,
        color = Color.Transparent,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(modifier = Modifier.padding(padding), content = content)
    }
}

@Composable
fun StatusDotLabel(text: String, color: Color, modifier: Modifier = Modifier) {
    Surface(
        shape = RoundedCornerShape(50),
        color = Surface1,
        contentColor = color,
        border = BorderStroke(1.dp, BorderColor),
        modifier = modifier,
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Box(Modifier.size(7.dp).clip(CircleShape).background(color))
            Text(text, color = color, fontSize = 11.sp, fontWeight = FontWeight.Medium, maxLines = 1)
        }
    }
}

@Composable
fun PrimaryGradientButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    icon: ImageVector? = null,
    height: Dp = 54.dp,
) {
    val shape = RoundedCornerShape(16.dp)
    val start = AccentGradientStart
    val end = AccentGradientEnd
    val onGradient = OnAccentGradient
    Box(
        modifier = modifier
            .height(height)
            .shadow(
                elevation = if (enabled) 10.dp else 0.dp,
                shape = shape,
                ambientColor = end.copy(alpha = 0.45f),
                spotColor = end.copy(alpha = 0.45f),
            )
            .clip(shape)
            .background(Brush.horizontalGradient(listOf(start, end)))
            .alpha(if (enabled) 1f else 0.45f)
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 18.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            if (icon != null) {
                Icon(icon, null, tint = onGradient, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(6.dp))
            }
            Text(text, color = onGradient, fontSize = 15.sp, fontWeight = FontWeight.Bold)
        }
    }
}

@Composable
fun Pill(text: String, color: Color = Amber, bg: Color = color.copy(alpha = 0.16f), icon: ImageVector? = null) {
    Surface(shape = RoundedCornerShape(50), color = bg, contentColor = color) {
        Row(
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            if (icon != null) Icon(icon, null, modifier = Modifier.size(12.dp))
            Text(text, fontSize = 11.sp, fontWeight = FontWeight.Medium, maxLines = 1)
        }
    }
}

@Composable
fun BackToLibraryChip(onClick: () -> Unit) {
    Surface(shape = RoundedCornerShape(50), color = Surface2, modifier = Modifier.clickable(onClick = onClick)) {
        Text("← 浏览", modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp), fontSize = 12.sp, color = Amber)
    }
}

@Composable
fun ThumbImage(
    file: File?,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    contentScale: ContentScale = ContentScale.Crop,
    alignment: Alignment = Alignment.Center,
) {
    if (file != null) {
        AsyncImage(
            model = ImageRequest.Builder(LocalContext.current).data(file).crossfade(false).build(),
            contentDescription = contentDescription,
            contentScale = contentScale,
            alignment = alignment,
            modifier = modifier,
        )
    } else {
        Box(modifier = modifier.background(Surface2))
    }
}

@Composable
fun OptionRow(
    title: String,
    subtitle: String? = null,
    icon: ImageVector? = null,
    selected: Boolean = false,
    trailing: (@Composable () -> Unit)? = null,
    onClick: (() -> Unit)? = null,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .background(if (selected) Amber.copy(alpha = 0.10f) else Color.Transparent)
            .padding(horizontal = 10.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(icon, null, tint = if (selected) Amber else TextMuted, modifier = Modifier.size(20.dp))
            Spacer(Modifier.size(10.dp))
        }
        Column(modifier = Modifier.weight(1f)) {
            Text(title, color = if (selected) Amber else MaterialTheme.colorScheme.onSurface, fontWeight = FontWeight.Medium, fontSize = 14.sp)
            if (!subtitle.isNullOrBlank()) {
                Spacer(Modifier.height(2.dp))
                Text(subtitle, color = TextMuted, fontSize = 12.sp, lineHeight = 16.sp)
            }
        }
        if (trailing != null) trailing()
    }
}

@Composable
fun StepDot(state: StepStateUi, index: Int) {
    val color = when (state) {
        StepStateUi.OK -> OkGreen
        StepStateUi.RUNNING -> Amber
        StepStateUi.FAILED -> WarnRed
        StepStateUi.PENDING -> TextMuted.copy(alpha = 0.5f)
    }
    Box(
        modifier = Modifier.size(24.dp).clip(CircleShape).background(color.copy(alpha = 0.18f)),
        contentAlignment = Alignment.Center,
    ) {
        Text("${index + 1}", color = color, fontSize = 12.sp, fontWeight = FontWeight.Bold)
    }
}

enum class StepStateUi { PENDING, RUNNING, OK, FAILED }

@Composable
fun EmptyState(icon: ImageVector, title: String, body: String, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier.fillMaxWidth().padding(28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(icon, null, tint = TextMuted, modifier = Modifier.size(40.dp))
        Text(title, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
        Text(body, color = TextMuted, fontSize = 13.sp, lineHeight = 19.sp)
    }
}

/** Toggle button for "delete camera original after verified transfer". Tapping it while OFF
 *  always opens a confirmation dialog; deletion never happens for failed/incomplete files. */
@Composable
fun DeleteAfterTransferChip(
    checked: Boolean,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    label: String = "传完删除相机原片",
    onCheckedChange: (Boolean) -> Unit,
) {
    var ask by remember { mutableStateOf(false) }
    val accent = if (checked) WarnRed else TextMuted
    val bg = if (checked) WarnRed.copy(alpha = 0.12f) else Surface1
    Surface(
        shape = RoundedCornerShape(50),
        color = bg,
        contentColor = accent,
        border = BorderStroke(1.dp, if (checked) WarnRed else BorderColor),
        modifier = modifier
            .alpha(if (enabled) 1f else 0.5f)
            .clickable(enabled = enabled) {
                if (checked) onCheckedChange(false) else ask = true
            },
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Icon(AppIcons.Delete, null, modifier = Modifier.size(14.dp))
            Text(
                if (checked) "已开启：$label" else label,
                fontSize = 12.sp,
                fontWeight = if (checked) FontWeight.Bold else FontWeight.Medium,
            )
        }
    }
    if (ask) {
        AlertDialog(
            onDismissRequest = { ask = false },
            title = { Text("是否开启“传完删除相机原片”？") },
            text = {
                Text(
                    "开启后，本页新加入队列的文件在传输完成并校验成功后，会自动从相机存储卡删除对应原片。\n\n" +
                        "删除不可恢复；未传完或传输失败的文件不会被删除。只影响开启之后新加入队列的任务。\n\n确认开启吗？",
                )
            },
            confirmButton = {
                TextButton(onClick = { ask = false; onCheckedChange(true) }) {
                    Text("开启", color = WarnRed, fontWeight = FontWeight.Bold)
                }
            },
            dismissButton = {
                TextButton(onClick = { ask = false }) { Text("取消") }
            },
        )
    }
}

@Composable
fun InfoButton(title: String, text: String, modifier: Modifier = Modifier) {
    var show by remember { mutableStateOf(false) }
    Box(
        modifier = modifier
            .size(28.dp)
            .clip(CircleShape)
            .clickable { show = true },
        contentAlignment = Alignment.Center,
    ) {
        Icon(AppIcons.Info, "说明", tint = TextMuted, modifier = Modifier.size(16.dp))
    }
    if (show) {
        AlertDialog(
            onDismissRequest = { show = false },
            title = { Text(title) },
            text = { Text(text) },
            confirmButton = {
                TextButton(onClick = { show = false }) { Text("知道了", color = Amber) }
            },
        )
    }
}

@Composable
fun SmallTag(text: String, color: Color = Color(0xFFE7E9ED)) {
    Text(
        text,
        color = color,
        fontSize = 10.sp,
        fontWeight = FontWeight.SemiBold,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier
            .background(PhotoTagBackground, RoundedCornerShape(4.dp))
            .padding(horizontal = 4.dp, vertical = 2.dp),
    )
}