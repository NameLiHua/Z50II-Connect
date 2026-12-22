package com.z50iiconnect.app.ptp

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import java.util.Locale

enum class CheckStatus { OK, WARN, INFO }
enum class DoctorAction(val label: String) {
    OPEN_WIFI_SETTINGS("打开系统 Wi-Fi"),
    OPEN_HOTSPOT_SETTINGS("打开热点设置"),
    OPEN_VPN_SETTINGS("打开 VPN 设置"),
    OPEN_BATTERY_SETTINGS("关闭电池优化"),
    OPEN_APP_NOTIFICATION_SETTINGS("打开通知设置"),
}

data class DoctorCheck(
    val title: String,
    val status: CheckStatus,
    val detail: String,
    val action: DoctorAction? = null,
)

object ConnectionDoctor {
    private val CAMERA_AP_HINTS = listOf("NIKON", "Z50", "Z_50", "COOLPIX")

    fun inspect(context: Context): List<DoctorCheck> {
        val checks = ArrayList<DoctorCheck>()
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager

        val activeCaps = runCatching { cm.activeNetwork?.let { cm.getNetworkCapabilities(it) } }.getOrNull()
        val vpnActive = activeCaps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
        checks += if (vpnActive) {
            DoctorCheck(
                "VPN 检查",
                CheckStatus.WARN,
                "检测到 VPN 正在接管流量。VPN 可能拦截局域网 15740 端口或阻止发现相机，请连接相机前暂时关闭。",
                DoctorAction.OPEN_VPN_SETTINGS,
            )
        } else {
            DoctorCheck("VPN 检查", CheckStatus.OK, "未检测到 VPN 干扰局域网连接。")
        }

        val wifiEnabled = runCatching { wifi.isWifiEnabled }.getOrDefault(false)
        checks += if (wifiEnabled) {
            DoctorCheck("Wi-Fi 开关", CheckStatus.OK, "Wi-Fi 已开启。")
        } else {
            DoctorCheck("Wi-Fi 开关", CheckStatus.WARN, "Wi-Fi 未开启。手机连相机 Wi-Fi 需要打开 Wi-Fi；相机连手机热点时请确认系统热点已打开。", DoctorAction.OPEN_WIFI_SETTINGS)
        }

        val ifaces = NetworkUtils.localIPv4Interfaces()
        checks += if (ifaces.isEmpty()) {
            DoctorCheck(
                "本机局域网地址",
                CheckStatus.WARN,
                "没有找到可用的私有网段 IPv4 地址。热点可能没有打开，或系统给热点分配了异常地址。",
                DoctorAction.OPEN_HOTSPOT_SETTINGS,
            )
        } else {
            val text = ifaces.joinToString("；") { "${it.iface}=${it.address}（将扫描 ${it.prefix24}.0/24）" }
            DoctorCheck("本机局域网地址", CheckStatus.INFO, text)
        }

        val ssid = runCatching {
            val info = wifi.connectionInfo
            @Suppress("DEPRECATION")
            info.ssid?.removePrefix("\"")?.removeSuffix("\"") ?: ""
        }.getOrDefault("")
        if (ssid.isNotBlank() && ssid != "<unknown ssid>") {
            val looksCamera = CAMERA_AP_HINTS.any { ssid.contains(it, ignoreCase = true) }
            checks += if (looksCamera) {
                DoctorCheck("当前 Wi-Fi", CheckStatus.OK, "当前连接「$ssid」，看起来是相机热点。")
            } else {
                DoctorCheck("当前 Wi-Fi", CheckStatus.INFO, "当前连接「$ssid」。若使用相机热点模式，请在连接页选择相机 Wi-Fi 并加入。")
            }
        }

        val snapbridgeInstalled = runCatching {
            context.packageManager.getPackageInfo("com.nikon.snapbridge.cmts", 0)
            true
        }.getOrDefault(false)
        checks += if (snapbridgeInstalled) {
            DoctorCheck(
                "可能占用相机的应用",
                CheckStatus.WARN,
                "检测到已安装 SnapBridge。请从最近任务中彻底关闭 SnapBridge、尼康影速传等应用；同一时间相机只允许一个 PTP 会话占用。若相机停在“等待连接/已连接智能设备”页面，请在相机上取消之前的连接后重试。",
            )
        } else {
            DoctorCheck(
                "可能占用相机的应用",
                CheckStatus.INFO,
                "未检测到 SnapBridge。仍请确保尼康影速传等其他相机应用没有停在后台连接状态。",
            )
        }

        val notificationsEnabled = runCatching { NotificationManagerCompat.from(context).areNotificationsEnabled() }.getOrDefault(true)
        if (!notificationsEnabled) {
            checks += DoctorCheck(
                "通知权限",
                CheckStatus.WARN,
                "通知已关闭。没有通知就无法显示前台传输进度，系统也更容易在后台结束传输。",
                DoctorAction.OPEN_APP_NOTIFICATION_SETTINGS,
            )
        } else {
            checks += DoctorCheck("通知权限", CheckStatus.OK, "已允许通知，可用于前台传输进度。")
        }

        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val batteryIgnored = runCatching { pm.isIgnoringBatteryOptimizations(context.packageName) }.getOrDefault(false)
        checks += if (batteryIgnored) {
            DoctorCheck("电池优化", CheckStatus.OK, "本应用已不受电池优化限制，后台传输更稳定。")
        } else {
            DoctorCheck(
                "电池优化",
                CheckStatus.WARN,
                "系统仍可能限制后台运行。建议把 Z50II Connect 设为“不受限制”，避免锁屏后传输被系统冻结。",
                DoctorAction.OPEN_BATTERY_SETTINGS,
            )
        }
        return checks
    }

    fun actionIntent(context: Context, action: DoctorAction): Intent? = when (action) {
        DoctorAction.OPEN_WIFI_SETTINGS -> Intent(Settings.ACTION_WIFI_SETTINGS)
        DoctorAction.OPEN_HOTSPOT_SETTINGS -> hotspotSettingsIntent(context)
        DoctorAction.OPEN_VPN_SETTINGS -> Intent(Settings.ACTION_VPN_SETTINGS)
        DoctorAction.OPEN_BATTERY_SETTINGS -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${context.packageName}"))
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))
        }
        DoctorAction.OPEN_APP_NOTIFICATION_SETTINGS -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(
            Settings.EXTRA_APP_PACKAGE, context.packageName,
        )
    }?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    @Suppress("DEPRECATION")
    private fun hotspotSettingsIntent(context: Context): Intent {
        val candidates = listOf(
            "com.android.settings.TetherSettings",
            "com.android.settings.WifiTetherSettings",
            "com.android.settings.network.TetherSettings",
        )
        for (cls in candidates) {
            val i = Intent().setClassName("com.android.settings", cls)
            if (i.resolveActivity(context.packageManager) != null) return i
        }
        return Intent(Settings.ACTION_WIRELESS_SETTINGS)
    }

    fun summaryText(context: Context, extra: String = ""): String {
        val sb = StringBuilder()
        sb.appendLine("Z50II Connect 诊断摘要（${java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(java.util.Date())}）")
        for (c in inspect(context)) {
            sb.appendLine("[${c.status}] ${c.title}: ${c.detail}")
        }
        if (extra.isNotBlank()) {
            sb.appendLine("---- 连接过程 ----")
            sb.appendLine(extra)
        }
        return sb.toString()
    }
}