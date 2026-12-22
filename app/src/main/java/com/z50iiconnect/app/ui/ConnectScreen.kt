package com.z50iiconnect.app.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Build
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Error
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.NetworkCheck
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.material.icons.rounded.WifiTethering
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.z50iiconnect.app.data.SettingsStore
import com.z50iiconnect.app.ptp.CheckStatus
import com.z50iiconnect.app.ptp.ConnectionDoctor
import com.z50iiconnect.app.ptp.ConnectionState
import com.z50iiconnect.app.ptp.DoctorAction
import com.z50iiconnect.app.ptp.DoctorCheck
import com.z50iiconnect.app.ui.theme.Amber
import com.z50iiconnect.app.ui.theme.InfoBlue
import com.z50iiconnect.app.ui.theme.OkGreen
import com.z50iiconnect.app.ui.theme.Surface2
import com.z50iiconnect.app.ui.theme.TextMuted
import com.z50iiconnect.app.ui.theme.WarnRed

private fun hasWifiPermission(context: Context): Boolean {
    return if (Build.VERSION.SDK_INT >= 33) {
        ContextCompat.checkSelfPermission(context, Manifest.permission.NEARBY_WIFI_DEVICES) == PackageManager.PERMISSION_GRANTED
    } else {
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
    }
}

private fun requiredWifiPermissions(): Array<String> =
    if (Build.VERSION.SDK_INT >= 33) {
        arrayOf(Manifest.permission.NEARBY_WIFI_DEVICES)
    } else {
        arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
    }

private fun openSystemIntent(context: Context, intent: Intent?) {
    if (intent == null) return
    runCatching { context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        .onFailure { Toast.makeText(context, "无法打开系统设置页面：${it.message}", Toast.LENGTH_SHORT).show() }
}

@Composable
fun ConnectScreen(vm: MainViewModel, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val state by vm.connectionState.collectAsStateWithLifecycle()
    val settings by vm.settings.collectAsStateWithLifecycle()
    val discovered by vm.discoveredHosts.collectAsStateWithLifecycle()
    val scanningHosts by vm.scanningHosts.collectAsStateWithLifecycle()
    val wifiResults by vm.wifiScanResults.collectAsStateWithLifecycle()
    val scanningWifi by vm.scanningWifi.collectAsStateWithLifecycle()

    var mode by rememberSaveable { mutableStateOf(settings.lastTopology.ifBlank { SettingsStore.TOPOLOGY_HOTSPOT }) }
    var hostInput by rememberSaveable { mutableStateOf(settings.lastHost) }
    var ssidInput by rememberSaveable { mutableStateOf(settings.lastSsid) }
    var passwordInput by rememberSaveable { mutableStateOf("") }
    var pendingAction by remember { mutableStateOf("") }
    var showDoctor by remember { mutableStateOf(false) }
    var showSteps by rememberSaveable { mutableStateOf(false) }

    val busy = state is ConnectionState.Preparing
    val permLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { grants ->
        val granted = hasWifiPermission(context) || grants.values.any { it }
        if (granted) {
            when (pendingAction) {
                "scan" -> vm.scanWifiNetworks()
                "join" -> vm.connectAp(ssidInput, passwordInput)
            }
        } else {
            Toast.makeText(context, "没有附近设备/位置权限无法扫描相机 Wi-Fi；可以在下方直接手动输入相机 SSID 和密码。", Toast.LENGTH_LONG).show()
        }
        pendingAction = ""
    }

    val requestWifiThen: (String) -> Unit = { action ->
        if (hasWifiPermission(context)) {
            when (action) {
                "scan" -> vm.scanWifiNetworks()
                "join" -> vm.connectAp(ssidInput, passwordInput)
            }
        } else {
            pendingAction = action
            permLauncher.launch(requiredWifiPermissions())
        }
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp, 12.dp, 16.dp, 96.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("连接 Z50II", fontSize = 22.sp, fontWeight = FontWeight.Bold)
                Text("选一种连接方式。", color = TextMuted, fontSize = 12.sp)
            }
        }

        item {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                ModeCard(
                    modifier = Modifier.weight(1f),
                    selected = mode == SettingsStore.TOPOLOGY_HOTSPOT,
                    icon = Icons.Rounded.WifiTethering,
                    title = "相机连我的手机热点",
                    tag = "推荐 · 5GHz 更稳",
                    desc = "相机接入手机热点，本机扫描 15740 端口找到它",
                    enabled = !busy,
                    onClick = { mode = SettingsStore.TOPOLOGY_HOTSPOT },
                )
                ModeCard(
                    modifier = Modifier.weight(1f),
                    selected = mode == SettingsStore.TOPOLOGY_AP,
                    icon = Icons.Rounded.Wifi,
                    title = "手机连相机 Wi-Fi",
                    tag = "兜底方案",
                    desc = "加入相机自己发出的热点，再按相机网关连接",
                    enabled = !busy,
                    onClick = { mode = SettingsStore.TOPOLOGY_AP },
                )
            }
        }

        if (state is ConnectionState.Preparing || state is ConnectionState.Reconnecting) {
            item { StepProgressCard(state) }
        }
        if (state is ConnectionState.Failed) {
            item { FailedCard(state as ConnectionState.Failed, vm) }
        }

        if (mode == SettingsStore.TOPOLOGY_HOTSPOT) {
            item {
                ZCard {
                    Text("相机 → 我的手机热点", fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                    Spacer(Modifier.height(4.dp))
                    TextButton(onClick = { showSteps = !showSteps }, contentPadding = PaddingValues(0.dp)) {
                        Text(if (showSteps) "收起操作步骤" else "查看操作步骤", fontSize = 12.sp)
                    }
                    if (showSteps) {
                        Spacer(Modifier.height(4.dp))
                        BulletHint("1", "手机打开「个人热点」（建议 5GHz，密码至少 8 位）。")
                        BulletHint("2", "相机：网络菜单 → 连接到智能设备 → Wi‑Fi 连接，连接手机热点并输入热点名和密码。相机只显示自己的 Wi-Fi 时改用右侧方式。")
                        BulletHint("3", "相机停留在 Wi‑Fi 连接界面，回到这里点扫描。")
                    }
                    Spacer(Modifier.height(10.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(
                            onClick = { openSystemIntent(context, ConnectionDoctor.actionIntent(context, DoctorAction.OPEN_HOTSPOT_SETTINGS)) },
                            modifier = Modifier.weight(1f),
                            enabled = !busy,
                        ) { Text("打开热点设置", fontSize = 13.sp) }
                        Button(
                            onClick = { vm.scanHotspotHosts() },
                            modifier = Modifier.weight(1f),
                            enabled = !busy && !scanningHosts,
                        ) {
                            if (scanningHosts) {
                                CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.onPrimary)
                                Spacer(Modifier.width(6.dp))
                            }
                            Text(if (scanningHosts) "扫描中…" else "扫描并查找相机", fontSize = 13.sp)
                        }
                    }
                    if (scanningHosts) {
                        Spacer(Modifier.height(8.dp))
                        Text("正在探测本机私有网段的 15740 端口（约几秒）…", color = Amber, fontSize = 12.sp)
                    }
                    if (discovered.isNotEmpty()) {
                        Spacer(Modifier.height(10.dp))
                        Text("发现以下设备开放 15740 端口：", color = OkGreen, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                        Spacer(Modifier.height(6.dp))
                        for (ip in discovered) {
                            Row(
                                modifier = Modifier.fillMaxWidth().padding(vertical = 3.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Icon(Icons.Rounded.CheckCircle, null, tint = OkGreen, modifier = Modifier.size(16.dp))
                                Spacer(Modifier.width(6.dp))
                                Text(ip, modifier = Modifier.weight(1f), fontSize = 14.sp)
                                Button(
                                    onClick = { hostInput = ip; vm.connectHotspot(ip) },
                                    enabled = !busy,
                                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 4.dp),
                                ) { Text("连接", fontSize = 12.sp) }
                            }
                        }
                    }
                    Spacer(Modifier.height(10.dp))
                    OutlinedTextField(
                        value = hostInput,
                        onValueChange = { hostInput = it.trim() },
                        label = { Text("相机 IP（自动填入，或手动输入）") },
                        singleLine = true,
                        enabled = !busy,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Spacer(Modifier.height(8.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Button(
                            onClick = { vm.connectHotspot(hostInput) },
                            enabled = !busy && hostInput.isNotBlank(),
                            modifier = Modifier.weight(1f),
                        ) { Text("连接此地址") }
                        if (settings.lastTopology == SettingsStore.TOPOLOGY_HOTSPOT && settings.lastHost.isNotBlank()) {
                            TextButton(
                                onClick = { vm.retryOrLastHotspot() },
                                enabled = !busy,
                            ) { Text("重连上次") }
                        }
                    }
                }
            }
        } else {
            item {
                ZCard {
                    Text("相机 Wi-Fi → 我的手机", fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                    Spacer(Modifier.height(4.dp))
                    TextButton(onClick = { showSteps = !showSteps }, contentPadding = PaddingValues(0.dp)) {
                        Text(if (showSteps) "收起操作步骤" else "查看操作步骤", fontSize = 12.sp)
                    }
                    if (showSteps) {
                        Spacer(Modifier.height(4.dp))
                        BulletHint("1", "相机：网络菜单 → 连接到智能设备 → Wi-Fi 连接（相机热点模式），记下屏幕上的 Wi-Fi 名称和密码。")
                        BulletHint("2", "点“扫描相机 Wi-Fi”或手动输入名称，密码填相机屏幕显示的 8 位密码。")
                        BulletHint("3", "点“加入并连接”；系统提示“此 WLAN 无法访问互联网”时保持连接。")
                    }
                    Spacer(Modifier.height(10.dp))
                    OutlinedButton(
                        onClick = { requestWifiThen("scan") },
                        enabled = !busy && !scanningWifi,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        if (scanningWifi) {
                            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                            Spacer(Modifier.width(6.dp))
                        }
                        Text(if (scanningWifi) "正在扫描附近 Wi-Fi…" else "扫描相机 Wi-Fi")
                    }
                    if (wifiResults.isNotEmpty()) {
                        Spacer(Modifier.height(8.dp))
                        Text("点选相机 Wi-Fi（Nikon / Z50 开头的已排在前面）：", color = TextMuted, fontSize = 12.sp)
                        Spacer(Modifier.height(4.dp))
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            for (ssid in wifiResults.take(14)) {
                                val selected = ssid == ssidInput
                                Surface(
                                    shape = RoundedCornerShape(10.dp),
                                    color = if (selected) Amber.copy(alpha = 0.16f) else Surface2,
                                    modifier = Modifier.fillMaxWidth().clickable(enabled = !busy) { ssidInput = ssid },
                                ) {
                                    Row(Modifier.padding(horizontal = 12.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Icon(Icons.Rounded.Wifi, null, tint = if (selected) Amber else TextMuted, modifier = Modifier.size(16.dp))
                                        Spacer(Modifier.width(8.dp))
                                        Text(ssid, color = if (selected) Amber else MaterialTheme.colorScheme.onSurface, fontSize = 14.sp)
                                    }
                                }
                            }
                        }
                    }
                    Spacer(Modifier.height(10.dp))
                    OutlinedTextField(
                        value = ssidInput,
                        onValueChange = { ssidInput = it },
                        label = { Text("相机 Wi-Fi 名称 (SSID)") },
                        singleLine = true,
                        enabled = !busy,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Spacer(Modifier.height(8.dp))
                    OutlinedTextField(
                        value = passwordInput,
                        onValueChange = { passwordInput = it },
                        label = { Text("相机屏幕上显示的 8 位密码") },
                        singleLine = true,
                        enabled = !busy,
                        visualTransformation = PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Spacer(Modifier.height(4.dp))
                    Text("密码只保留在当前连接内存中，不会写入设置或日志；每次重连需要重新输入。", color = TextMuted, fontSize = 11.sp, lineHeight = 15.sp)
                    Spacer(Modifier.height(10.dp))
                    Button(
                        onClick = { requestWifiThen("join") },
                        enabled = !busy && ssidInput.isNotBlank() && passwordInput.isNotEmpty(),
                        modifier = Modifier.fillMaxWidth(),
                    ) { Text(if (busy) "正在连接…" else "加入并连接") }
                }
            }
        }

        if (settings.lastHost.isNotBlank() && mode == SettingsStore.TOPOLOGY_HOTSPOT) {
            item {
                Text(
                    "上次成功：${if (settings.lastTopology == SettingsStore.TOPOLOGY_AP) "手机连相机 Wi-Fi「${settings.lastSsid}」" else "热点模式"} · ${settings.lastHost}",
                    color = TextMuted,
                    fontSize = 11.sp,
                )
            }
        }

        item {
            ZCard(onClick = { vm.refreshDoctor(); showDoctor = true }) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Build, null, tint = Amber, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(8.dp))
                    Column(Modifier.weight(1f)) {
                        Text("连接不上？打开“连接医生”", fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                        Text("检查 VPN、SnapBridge 占用、Wi-Fi/热点状态、电池优化和通知权限，并给出对应开关。", color = TextMuted, fontSize = 12.sp, lineHeight = 17.sp)
                    }
                    Text("→", color = Amber, fontSize = 18.sp)
                }
            }
        }
    }

    if (showDoctor) {
        DoctorDialog(vm, onClose = { showDoctor = false })
    }
}

@Composable
private fun ModeCard(
    modifier: Modifier,
    selected: Boolean,
    icon: ImageVector,
    title: String,
    tag: String,
    desc: String,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val shape = RoundedCornerShape(16.dp)
    val dark = com.z50iiconnect.app.ui.theme.LocalZPalette.current.isDark
    val selectedBg = if (dark) Color(0xFF2E2410) else Color(0xFFFFF4E2)
    Surface(
        modifier = modifier.clickable(enabled = enabled, onClick = onClick),
        shape = shape,
        color = if (selected) selectedBg else com.z50iiconnect.app.ui.theme.Surface1,
        contentColor = MaterialTheme.colorScheme.onSurface,
        border = BorderStroke(if (selected) 1.5.dp else 1.dp, if (selected) Amber else com.z50iiconnect.app.ui.theme.BorderColor),
    ) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Icon(icon, null, tint = if (selected) Amber else TextMuted, modifier = Modifier.size(22.dp))
            Text(title, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, lineHeight = 17.sp)
            Text(tag, color = if (selected) Amber else InfoBlue, fontSize = 10.sp, fontWeight = FontWeight.Medium)
            Text(desc, color = TextMuted, fontSize = 11.sp, lineHeight = 15.sp)
        }
    }
}

@Composable
private fun BulletHint(num: String, text: String) {
    Row(modifier = Modifier.padding(vertical = 4.dp), verticalAlignment = Alignment.Top) {
        Surface(shape = RoundedCornerShape(50), color = Amber.copy(alpha = 0.16f)) {
            Text(num, color = Amber, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp))
        }
        Spacer(Modifier.width(8.dp))
        Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp, lineHeight = 18.sp)
    }
}

@Composable
private fun StepProgressCard(state: ConnectionState) {
    val steps = when (state) {
        is ConnectionState.Preparing -> state.steps
        is ConnectionState.Reconnecting -> state.steps
        else -> emptyList()
    }
    ZCard {
        when (state) {
            is ConnectionState.Reconnecting -> {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp, color = Amber)
                    Spacer(Modifier.width(8.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            if (steps.isEmpty()) "正在自动重连（第 ${state.attempt} 次）…" else "自动重连中（第 ${state.attempt} 次尝试）",
                            color = Amber,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 14.sp,
                        )
                        if (state.lastError.isNotBlank()) {
                            Text("上次中断原因：${state.lastError}", color = TextMuted, fontSize = 11.sp, maxLines = 2)
                        }
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
            is ConnectionState.Preparing -> {
                Text("正在连接相机…", color = Amber, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                Spacer(Modifier.height(8.dp))
            }
            else -> Unit
        }
        if (steps.isNotEmpty()) {
            steps.forEachIndexed { index, step ->
                Row(modifier = Modifier.fillMaxWidth().padding(vertical = 5.dp), verticalAlignment = Alignment.Top) {
                    StepDot(
                        state = when (step.state) {
                            com.z50iiconnect.app.ptp.StepState.PENDING -> StepStateUi.PENDING
                            com.z50iiconnect.app.ptp.StepState.RUNNING -> StepStateUi.RUNNING
                            com.z50iiconnect.app.ptp.StepState.OK -> StepStateUi.OK
                            com.z50iiconnect.app.ptp.StepState.FAILED -> StepStateUi.FAILED
                        },
                        index = index,
                    )
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                step.title,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.Medium,
                                color = when (step.state) {
                                    com.z50iiconnect.app.ptp.StepState.PENDING -> TextMuted
                                    com.z50iiconnect.app.ptp.StepState.RUNNING -> Amber
                                    com.z50iiconnect.app.ptp.StepState.OK -> MaterialTheme.colorScheme.onSurface
                                    com.z50iiconnect.app.ptp.StepState.FAILED -> WarnRed
                                },
                            )
                            if (step.state == com.z50iiconnect.app.ptp.StepState.RUNNING) {
                                Spacer(Modifier.width(6.dp))
                                CircularProgressIndicator(Modifier.size(11.dp), strokeWidth = 1.5.dp, color = Amber)
                            }
                        }
                        if (step.detail.isNotBlank()) {
                            Text(
                                step.detail,
                                fontSize = 11.sp,
                                lineHeight = 16.sp,
                                color = if (step.state == com.z50iiconnect.app.ptp.StepState.FAILED) WarnRed.copy(alpha = 0.9f) else TextMuted,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun FailedCard(state: ConnectionState.Failed, vm: MainViewModel) {
    ZCard(color = com.z50iiconnect.app.ui.theme.WarnRed.copy(alpha = 0.10f)) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(Icons.Rounded.Error, null, tint = WarnRed, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
            Column(Modifier.weight(1f)) {
                Text("连接没有成功", color = WarnRed, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                Spacer(Modifier.height(4.dp))
                Text(state.message, fontSize = 13.sp, lineHeight = 18.sp)
                Spacer(Modifier.height(4.dp))
                Text(state.hint, color = TextMuted, fontSize = 12.sp, lineHeight = 17.sp)
            }
        }
        Spacer(Modifier.height(10.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = { vm.retryConnection() }, enabled = state.host != null || true) { Text("重试") }
            OutlinedButton(onClick = { vm.emitMessage("先按照提示检查相机与网络，再点重试；还可以打开下方“连接医生”做系统检查。") }) { Text("怎么处理") }
        }
    }
}

@Composable
fun DoctorDialog(vm: MainViewModel, onClose: () -> Unit) {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val checks by vm.doctorChecks.collectAsStateWithLifecycle()
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxWidth().padding(18.dp).heightIn(max = 680.dp),
            shape = RoundedCornerShape(20.dp),
            color = com.z50iiconnect.app.ui.theme.Surface1,
        ) {
            Column(Modifier.padding(18.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Build, null, tint = Amber, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("连接医生", fontWeight = FontWeight.Bold, fontSize = 18.sp, modifier = Modifier.weight(1f))
                    IconButton(onClick = onClose) { Icon(Icons.Rounded.Error, "关闭", tint = TextMuted, modifier = Modifier.size(18.dp)) }
                }
                Text("检查手机系统状态，不会修改任何设置；每一项后面直接给出该打开的开关。", color = TextMuted, fontSize = 12.sp, lineHeight = 17.sp)
                Spacer(Modifier.height(8.dp))
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    for (c in checks) DoctorCheckRow(c, context)
                    val st = vm.connectionState.value
                    val hint = when (st) {
                        is ConnectionState.Failed -> "当前错误：${st.message}\n下一步：${st.hint}"
                        is ConnectionState.Reconnecting -> "当前状态：正在自动重连（第 ${st.attempt} 次）。上次原因：${st.lastError}"
                        is ConnectionState.Preparing -> "当前状态：正在连接…"
                        is ConnectionState.Connected -> "当前状态：已连接 ${st.cameraName} @ ${st.host}"
                        else -> "当前状态：未连接。请先按连接页的步骤操作。"
                    }
                    ZCard(color = Surface2, padding = PaddingValues(12.dp)) {
                        Text("本次连接", fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                        Spacer(Modifier.height(4.dp))
                        Text(hint, color = TextMuted, fontSize = 12.sp, lineHeight = 17.sp)
                    }
                }
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    OutlinedButton(onClick = { vm.refreshDoctor() }, modifier = Modifier.weight(1f)) {
                        Icon(Icons.Rounded.Refresh, null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("重新检查", fontSize = 12.sp)
                    }
                    OutlinedButton(
                        onClick = {
                            vm.refreshDiagnostics()
                            clipboard.setText(AnnotatedString(vm.doctorSummary()))
                            Toast.makeText(context, "已复制诊断摘要", Toast.LENGTH_SHORT).show()
                        },
                        modifier = Modifier.weight(1f),
                    ) {
                        Icon(Icons.Rounded.ContentCopy, null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("复制诊断", fontSize = 12.sp)
                    }
                    Button(onClick = onClose) { Text("关闭") }
                }
            }
        }
    }
}

@Composable
private fun DoctorCheckRow(check: DoctorCheck, context: Context) {
    val color = when (check.status) {
        CheckStatus.OK -> OkGreen
        CheckStatus.WARN -> Amber
        CheckStatus.INFO -> InfoBlue
    }
    val icon = when (check.status) {
        CheckStatus.OK -> Icons.Rounded.CheckCircle
        CheckStatus.WARN -> Icons.Rounded.Warning
        CheckStatus.INFO -> Icons.Rounded.Info
    }
    Row(verticalAlignment = Alignment.Top) {
        Icon(icon, null, tint = color, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Column(Modifier.weight(1f)) {
            Text(check.title, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, color = color)
            Spacer(Modifier.height(2.dp))
            Text(check.detail, color = TextMuted, fontSize = 12.sp, lineHeight = 17.sp)
            if (check.action != null) {
                Spacer(Modifier.height(4.dp))
                OutlinedButton(
                    onClick = { openSystemIntent(context, ConnectionDoctor.actionIntent(context, check.action)) },
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 2.dp),
                ) {
                    Text(check.action.label, fontSize = 12.sp)
                }
            }
        }
    }
}