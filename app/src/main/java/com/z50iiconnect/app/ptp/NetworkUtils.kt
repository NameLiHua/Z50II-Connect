package com.z50iiconnect.app.ptp

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.util.Collections
import java.util.concurrent.CopyOnWriteArrayList

object NetworkUtils {
    data class LocalV4(val iface: String, val address: String, val prefix24: String)

    private val VIRTUAL_PREFIXES = listOf("rmnet", "ccmni", "pdp", "tun", "ppp", "dummy", "lo")

    fun localIPv4Interfaces(): List<LocalV4> {
        val out = ArrayList<LocalV4>()
        try {
            val all = Collections.list(NetworkInterface.getNetworkInterfaces())
            for (nif in all) {
                if (!nif.isUp || nif.isLoopback) continue
                val name = nif.name.lowercase()
                if (VIRTUAL_PREFIXES.any { name.startsWith(it) }) continue
                for (addr in Collections.list(nif.inetAddresses)) {
                    if (addr !is Inet4Address || addr.isLoopbackAddress) continue
                    if (!addr.isSiteLocalAddress) continue
                    val host = addr.hostAddress ?: continue
                    val parts = host.split('.')
                    if (parts.size != 4) continue
                    out += LocalV4(nif.name, host, parts.take(3).joinToString("."))
                }
            }
        } catch (_: Throwable) {
        }
        return out
    }

    suspend fun portOpen(host: String, port: Int = 15740, timeoutMs: Int = 600): Boolean =
        withContext(Dispatchers.IO) {
            try {
                Socket().use { s ->
                    s.tcpNoDelay = true
                    s.connect(InetSocketAddress(host, port), timeoutMs)
                    true
                }
            } catch (_: Throwable) {
                false
            }
        }

    /**
     * In "camera joins phone hotspot" mode the camera is a DHCP client on the phone's hotspot subnet.
     * We first try the cached camera IP (fast path), then probe /24 hosts on every private local IPv4
     * interface concurrently. 64 workers keep a full /24 scan to a few seconds even when the camera
     * is missing.
     */
    suspend fun discoverHotspotHosts(cachedHost: String?, port: Int = 15740, timeoutMs: Int = 450): List<String> =
        coroutineScope {
            val found = CopyOnWriteArrayList<String>()
            if (!cachedHost.isNullOrBlank() && portOpen(cachedHost, port, timeoutMs)) {
                found += cachedHost
            }
            val interfaces = localIPv4Interfaces()
            val candidates = LinkedHashSet<String>()
            for (i in interfaces) {
                for (last in 1..254) {
                    val ip = "${i.prefix24}.$last"
                    if (ip != i.address) candidates += ip
                }
            }
            // A few well-known camera AP gateways as a courtesy fallback (cheap to probe).
            for (common in listOf("192.168.1.1")) {
                if (common !in found) candidates += common
            }
            val sem = Semaphore(64)
            candidates.map { ip ->
                async(Dispatchers.IO) {
                    sem.withPermit {
                        if (portOpen(ip, port, timeoutMs)) found.add(ip)
                    }
                }
            }.awaitAll()
            found.toList()
        }

    fun subnetCandidates(iface: LocalV4): List<String> =
        (1..254).map { "${iface.prefix24}.$it" }.filter { it != iface.address }
}