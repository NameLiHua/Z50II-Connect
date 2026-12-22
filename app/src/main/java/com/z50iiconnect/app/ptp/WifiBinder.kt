package com.z50iiconnect.app.ptp

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import kotlinx.coroutines.suspendCancellableCoroutine
import java.io.IOException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

data class ApBinding(
    val network: Network,
    val gateway: String,
    val ssid: String,
)

/**
 * Owns the Android side of both Wi-Fi topologies:
 * - AP mode: joins a camera-created access point with WifiNetworkSpecifier, binds the process to
 *   that local-only network and derives the camera gateway IP.
 * - Hotspot mode: only keeps the Wi-Fi radio awake; discovery is done by NetworkUtils.
 */
class WifiBinder(context: Context) {
    private val appContext = context.applicationContext
    private val cm = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val wifiManager = appContext.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val lock = Any()
    private var callback: ConnectivityManager.NetworkCallback? = null
    private var boundNetwork: Network? = null
    private var wifiLock: WifiManager.WifiLock? = null

    @Volatile
    var boundGateway: String? = null
        private set

    @Volatile
    var onApLost: (() -> Unit)? = null

    fun isApBound(): Boolean = synchronized(lock) { boundNetwork != null }

    suspend fun joinCameraAp(ssid: String, password: String): ApBinding {
        releaseAp()
        acquireRadioLock()
        return suspendCancellableCoroutine { cont ->
            var settled = false
            val specifierBuilder = WifiNetworkSpecifier.Builder().setSsid(ssid)
            if (password.isNotEmpty()) {
                specifierBuilder.setWpa2Passphrase(password)
            }
            val specifier = specifierBuilder.build()
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .setNetworkSpecifier(specifier)
                .build()
            lateinit var cb: ConnectivityManager.NetworkCallback
            cb = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    if (settled) return
                    settled = true
                    cm.bindProcessToNetwork(network)
                    synchronized(lock) {
                        callback = cb
                        boundNetwork = network
                    }
                    val gateway = resolveGateway(network) ?: "192.168.1.1"
                    boundGateway = gateway
                    if (cont.isActive) cont.resume(ApBinding(network, gateway, ssid))
                }

                override fun onUnavailable() {
                    if (settled) return
                    settled = true
                    cleanupCallback(cb)
                    if (cont.isActive) {
                        cont.resumeWithException(
                            IOException("手机未能加入 Wi-Fi「$ssid」。请确认相机 Wi-Fi 已开启、密码正确，并且相机保持显示密码界面。"),
                        )
                    }
                }

                override fun onLost(network: Network) {
                    val wasActive = synchronized(lock) {
                        val same = boundNetwork == network
                        if (same) {
                            boundNetwork = null
                            callback = null
                            boundGateway = null
                        }
                        same
                    }
                    runCatching { cm.unregisterNetworkCallback(cb) }
                    if (!settled) {
                        settled = true
                        if (cont.isActive) {
                            cont.resumeWithException(IOException("加入 Wi-Fi「$ssid」后连接立即丢失，请靠近相机重试。"))
                        }
                    } else if (wasActive) {
                        runCatching { cm.bindProcessToNetwork(null) }
                        onApLost?.invoke()
                    }
                }
            }
            cont.invokeOnCancellation {
                if (!settled) {
                    settled = true
                    cleanupCallback(cb)
                }
            }
            try {
                cm.requestNetwork(request, cb, 40_000)
            } catch (e: Throwable) {
                if (!settled) {
                    settled = true
                    cleanupCallback(cb)
                    if (cont.isActive) cont.resumeWithException(e)
                }
            }
        }
    }

    private fun resolveGateway(network: Network): String? {
        val lp = runCatching { cm.getLinkProperties(network) }.getOrNull() ?: return null
        val defaultRoute = lp.routes.firstOrNull { it.isDefaultRoute && it.gateway != null }
        val gw = defaultRoute?.gateway?.hostAddress
        if (!gw.isNullOrBlank() && gw.contains('.')) return gw
        // Fallback: some camera APs do not advertise a default route; their DHCP server / DNS
        // address is the camera itself, so the first non-loopback DNS server is a good candidate.
        val dns = lp.dnsServers.firstOrNull { it.isSiteLocalAddress && !it.isLoopbackAddress }?.hostAddress
        if (!dns.isNullOrBlank()) return dns
        return null
    }

    private fun cleanupCallback(cb: ConnectivityManager.NetworkCallback?) {
        synchronized(lock) {
            if (callback === cb) callback = null
        }
        if (cb != null) runCatching { cm.unregisterNetworkCallback(cb) }
    }

    fun releaseAp() {
        val cb: ConnectivityManager.NetworkCallback?
        synchronized(lock) {
            cb = callback
            callback = null
            boundNetwork = null
            boundGateway = null
        }
        if (cb != null) runCatching { cm.unregisterNetworkCallback(cb) }
        runCatching { cm.bindProcessToNetwork(null) }
        releaseRadioLock()
    }

    /** Keeps Wi-Fi from power-saving during hotspot-mode transfers; released when disconnected. */
    fun acquireRadioLock() {
        synchronized(lock) {
            if (wifiLock?.isHeld == true) return
            try {
                wifiLock = wifiManager.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "Z50II:ptp-radio").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            } catch (_: Throwable) {
            }
        }
    }

    fun releaseRadioLock() {
        synchronized(lock) {
            runCatching { wifiLock?.release() }
            wifiLock = null
        }
    }

    @Suppress("DEPRECATION")
    fun scanWifiNetworks(): List<String> {
        return try {
            wifiManager.startScan()
            val results = wifiManager.scanResults
            results.asSequence()
                .map { it.SSID }
                .filter { it.isNotBlank() }
                .distinct()
                .sortedWith(compareByDescending<String> { it.contains("NIKON", true) || it.contains("Z50", true) }.thenBy { it })
                .toList()
        } catch (_: SecurityException) {
            emptyList()
        } catch (_: Throwable) {
            emptyList()
        }
    }

    fun currentWifiSsid(): String? {
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return null
        if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) return null
        val info = runCatching { wifiManager.connectionInfo }.getOrNull() ?: return null
        @Suppress("DEPRECATION")
        val ssid = info.ssid ?: return null
        return ssid.removePrefix("\"").removeSuffix("\"")
    }
}