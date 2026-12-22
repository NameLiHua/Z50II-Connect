package com.z50iiconnect.probe

import com.z50iiconnect.ptp.Ptp
import com.z50iiconnect.ptp.PtpEvent
import com.z50iiconnect.ptp.PtpIpClient
import com.z50iiconnect.ptp.PtpObjectInfo
import com.z50iiconnect.ptp.PtpStorageInfo
import com.z50iiconnect.ptp.demo.DemoMedia
import com.z50iiconnect.ptp.demo.DemoPtpServer
import java.io.BufferedOutputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.OutputStream
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.Paths
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.system.exitProcess

private class ProbeConfig {
    var demo = false
    var host: String? = null
    var port = Ptp.DEFAULT_PORT
    var guidText: String? = null
    var friendlyName = "Z50II Connect Probe"
    var list = false
    var all = false
    var limit = 12
    var downloadHandle: Int? = null
    var thumbHandle: Int? = null
    var largeThumbHandle: Int? = null
    var out: Path? = null
    var watchSeconds = 0
    var chunkBytes = 1 shl 20
    var timeoutMs = 8_000
}

fun main(args: Array<String>) {
    val cfg = parseArgs(args) ?: run {
        printUsage()
        exitProcess(if (args.any { it == "--help" || it == "-h" }) 0 else 2)
    }
    val code = try {
        when {
            cfg.demo -> runDemo(cfg)
            cfg.host != null -> runRealCamera(cfg)
            else -> {
                printUsage()
                2
            }
        }
    } catch (e: Throwable) {
        System.err.println("探针失败：${e.javaClass.simpleName}: ${e.message}")
        1
    }
    exitProcess(code)
}

private fun printUsage() {
    println(
        """
        Z50II Connect 第0轮协议探针

        用法:
          gradlew :probe:run --args="--demo"
          或
          gradlew :probe:run --args="--host 192.168.1.1 [选项]"

        参数:
          --demo                 使用内置模拟相机跑完整自检（含中途断线与续传）
          --host <ip>            真实相机/手机热点网关的 IP
          --port <port>          PTP/IP 端口，默认 15740
          --guid <32位hex>       覆盖 PTP/IP 初始化 GUID（真机若拒绝默认 GUID 时使用）
          --name <name>          握手时上报的设备名
          --list                 读取并列出最新的若干张照片（--all 时列出全部）
          --limit <n>            配合 --list 显示最新 n 项，默认 12
          --all                  配合 --list 显示所有句柄
          --download <handle>    用 GetPartialObject 分块下载指定句柄（带断线重连续传）
          --out <目录>           下载/缩略图输出目录，默认 ./probe-out
          --thumb <handle>       下载标准缩略图
          --large-thumb <handle> 下载 Nikon 0x90C4 大缩略图
          --watch <秒>           监听事件通道和 Nikon 0x90C7 事件队列
          --chunk <字节>         分块大小，默认 1 MiB
          --timeout <毫秒>       单次 socket 读超时，默认 8000
        """.trimIndent(),
    )
}

private fun parseArgs(args: Array<String>): ProbeConfig? {
    val cfg = ProbeConfig()
    var i = 0
    while (i < args.size) {
        when (val a = args[i]) {
            "--help", "-h" -> return null
            "--demo" -> cfg.demo = true
            "--list" -> cfg.list = true
            "--all" -> { cfg.all = true; cfg.list = true }
            "--host" -> cfg.host = args.getOrNull(++i)
            "--port" -> cfg.port = args.getOrNull(++i)?.toIntOrNull() ?: return null
            "--guid" -> cfg.guidText = args.getOrNull(++i)
            "--name" -> cfg.friendlyName = args.getOrNull(++i) ?: return null
            "--limit" -> cfg.limit = args.getOrNull(++i)?.toIntOrNull() ?: return null
            "--download" -> cfg.downloadHandle = args.getOrNull(++i)?.toIntOrNull() ?: return null
            "--thumb" -> cfg.thumbHandle = args.getOrNull(++i)?.toIntOrNull() ?: return null
            "--large-thumb" -> cfg.largeThumbHandle = args.getOrNull(++i)?.toIntOrNull() ?: return null
            "--out" -> cfg.out = args.getOrNull(++i)?.let { Paths.get(it) }
            "--watch" -> cfg.watchSeconds = args.getOrNull(++i)?.toIntOrNull() ?: return null
            "--chunk" -> cfg.chunkBytes = args.getOrNull(++i)?.toIntOrNull() ?: return null
            "--timeout" -> cfg.timeoutMs = args.getOrNull(++i)?.toIntOrNull() ?: return null
            else -> {
                System.err.println("未知参数：$a")
                return null
            }
        }
        i++
    }
    return cfg
}

private fun guidOf(cfg: ProbeConfig): ByteArray =
    cfg.guidText?.let { PtpIpClient.parseGuid(it) } ?: PtpIpClient.DEFAULT_GUID.copyOf()

private fun makeClient(
    host: String,
    port: Int,
    guid: ByteArray,
    name: String,
    timeoutMs: Int,
    onEvent: (PtpEvent) -> Unit = {},
    onDisconnect: (Throwable?) -> Unit = {},
) = PtpIpClient(
    host = host,
    port = port,
    friendlyName = name,
    guid = guid.copyOf(),
    connectTimeoutMs = 6_000,
    readTimeoutMs = timeoutMs,
    onEvent = onEvent,
    onDisconnect = onDisconnect,
)

private fun runRealCamera(cfg: ProbeConfig): Int {
    val host = cfg.host!!
    val guid = guidOf(cfg)
    println("== Z50II Connect 探针：目标 $host:${cfg.port} ==")
    report(host, cfg.port, guid, cfg.friendlyName, cfg.timeoutMs, cfg.list, cfg.all, cfg.limit)
    val outDir = cfg.out ?: Paths.get("probe-out")
    cfg.thumbHandle?.let { handle ->
        val bytes = withSession(host, cfg.port, guid, cfg.friendlyName, cfg.timeoutMs) { it.getThumb(handle) }
        val file = saveBytes(outDir, "thumb_$handle.jpg", bytes)
        println("标准缩略图 handle=$handle 已保存: $file (${bytes.size} 字节)")
    }
    cfg.largeThumbHandle?.let { handle ->
        val bytes = withSession(host, cfg.port, guid, cfg.friendlyName, cfg.timeoutMs) { it.getLargeThumbnail(handle) }
        val file = saveBytes(outDir, "large_thumb_$handle.jpg", bytes)
        println("Nikon 大缩略图 handle=$handle 已保存: $file (${bytes.size} 字节)")
    }
    cfg.downloadHandle?.let { handle ->
        probeDownload(host, cfg.port, guid, cfg.friendlyName, cfg.timeoutMs, handle, outDir, cfg.chunkBytes, 5)
    }
    if (cfg.watchSeconds > 0) watch(host, cfg.port, guid, cfg.friendlyName, cfg.timeoutMs, cfg.watchSeconds)
    return 0
}

private fun <T> withSession(
    host: String,
    port: Int,
    guid: ByteArray,
    name: String,
    timeoutMs: Int,
    block: (PtpIpClient) -> T,
): T {
    makeClient(host, port, guid, name, timeoutMs).use { client ->
        client.connect()
        client.openSession()
        return block(client)
    }
}

private fun report(
    host: String,
    port: Int,
    guid: ByteArray,
    name: String,
    timeoutMs: Int,
    listItems: Boolean,
    allItems: Boolean,
    limit: Int,
): List<PtpObjectInfo> {
    val rows = ArrayList<PtpObjectInfo>()
    makeClient(host, port, guid, name, timeoutMs).use { client ->
        val t0 = System.nanoTime()
        val ack = client.connect()
        val connectMs = (System.nanoTime() - t0) / 1_000_000
        println("握手成功：相机=\"${ack.cameraName}\" 连接号=${ack.connectionNumber} 耗时=${connectMs}ms")
        client.openSession()

        val info = client.getDeviceInfo()
        println("设备：${info.manufacturer} ${info.model} 固件=${info.deviceVersion} 序列号=${info.serialNumber.ifBlank { "-" }}")
        println(
            "能力：GetPartialObject=${info.supportsOperation(Ptp.OP_GET_PARTIAL_OBJECT)} " +
                "0x90C4大缩略图=${info.supportsOperation(Ptp.OP_NIKON_LARGE_THUMB)} " +
                "0x90C7事件队列=${info.supportsOperation(Ptp.OP_NIKON_GET_EVENT)} " +
                "操作数=${info.operationsSupported.size}",
        )

        val standardIds = runCatching { client.getStorageIds() }.getOrDefault(emptyList())
        val nikonIds = if (info.supportsOperation(Ptp.OP_NIKON_STORAGE_IDS)) {
            runCatching { client.getNikonStorageIds() }.getOrDefault(emptyList())
        } else {
            emptyList()
        }
        val allIds = (nikonIds + standardIds).distinct()
        val infos = ArrayList<PtpStorageInfo>()
        for (sid in allIds) {
            val si = runCatching { client.getStorageInfo(sid) }.getOrNull() ?: continue
            infos += si
            println(
                "存储卡：id=0x${sid.toString(16)} 类型=${if (si.isSdram) "SDRAM(跳过)" else "卡"} " +
                    "卷标=\"${si.volumeLabel}\" 描述=\"${si.description}\" 总容量=${gib(si.maxCapacity)} " +
                    "剩余=${gib(si.freeSpace)} 可拍=${si.freeSpaceInImages}",
            )
        }

        val cardIds = nikonIds.filter { id -> infos.none { it.id == id && it.isSdram } }
            .ifEmpty { infos.filter { it.isUsableCard && !it.isSdram }.map { it.id } }
        val th = System.nanoTime()
        var total = 0
        for (card in cardIds.distinct()) {
            val handles = runCatching { client.getObjectHandles(card, 0, 0) }.getOrElse { e ->
                println("读取句柄失败（卡 0x${card.toString(16)}）：${e.message}")
                emptyList()
            }
            total += handles.size
            println("句柄枚举：卡 0x${card.toString(16)} 共 ${handles.size} 个对象，耗时=${(System.nanoTime() - th) / 1_000_000}ms")
            if (listItems) {
                val sorted = handles.sortedDescending()
                val wanted = if (allItems) sorted else sorted.take(limit.coerceAtLeast(1))
                println("最新 ${wanted.size} 项（handle 降序）：")
                for (h in wanted) {
                    val oi = runCatching { client.getObjectInfo(h) }.getOrNull()
                    if (oi == null) {
                        println("  handle=$h <读取失败>")
                    } else {
                        rows += oi
                        println(
                            "  handle=${oi.handle} ${oi.filename} " +
                                "格式=0x${oi.format.toString(16).uppercase()} " +
                                "${oi.imagePixWidth}x${oi.imagePixHeight} " +
                                "大小=${"%.1f".format(Locale.US, oi.compressedSize / 1024.0 / 1024.0)}MiB " +
                                "锁定=${oi.isProtected} 拍摄=${oi.captureDate}",
                        )
                    }
                }
            }
        }
        println("对象总数：$total")
    }
    return rows
}

private fun gib(bytes: Long): String = "%.1fGiB".format(Locale.US, bytes / 1024.0 / 1024.0 / 1024.0)

private fun sha256(file: Path): String {
    val md = MessageDigest.getInstance("SHA-256")
    Files.newInputStream(file).use { input ->
        val buf = ByteArray(256 * 1024)
        while (true) {
            val n = input.read(buf)
            if (n < 0) break
            md.update(buf, 0, n)
        }
    }
    return md.digest().joinToString("") { "%02x".format(it) }
}

private fun saveBytes(outDir: Path, fileName: String, bytes: ByteArray): Path {
    Files.createDirectories(outDir)
    val file = outDir.resolve(fileName)
    Files.write(file, bytes)
    return file.toAbsolutePath()
}

/**
 * Downloads one object with chunked GetPartialObject and reconnects/continues from the bytes
 * already written to the .part file after any network error. Returns the finished file.
 */
private fun probeDownload(
    host: String,
    port: Int,
    guid: ByteArray,
    name: String,
    timeoutMs: Int,
    handle: Int,
    outDir: Path,
    chunkBytes: Int,
    maxAttempts: Int,
): Path {
    Files.createDirectories(outDir)
    var lastError: Throwable? = null
    for (attempt in 1..maxAttempts) {
        var client: PtpIpClient? = null
        try {
            client = makeClient(host, port, guid, name, timeoutMs)
            client.connect()
            client.openSession()
            val info = client.getObjectInfo(handle)
            val expected = info.compressedSize
            val supportsPartial = client.getDeviceInfo().supportsOperation(Ptp.OP_GET_PARTIAL_OBJECT)
            val finalFile = outDir.resolve(info.filename.ifBlank { "handle_$handle.bin" })
            val partFile = outDir.resolve("${info.filename.ifBlank { "handle_$handle.bin" }}.part")
            if (!Files.exists(partFile)) {
                println("开始下载：handle=$handle ${info.filename} ${expected} 字节，使用=${if (supportsPartial) "GetPartialObject" else "GetObject(不支持分块)"}")
            }
            if (!supportsPartial) {
                Files.deleteIfExists(partFile)
                BufferedOutputStream(FileOutputStream(partFile.toFile())).use { out -> client.getObject(handle, out) }
            } else {
                var offset = if (Files.exists(partFile)) Files.size(partFile) else 0L
                if (offset > expected) {
                    Files.deleteIfExists(partFile)
                    offset = 0L
                }
                if (offset > 0 && offset < expected) println("从已有分段继续：offset=$offset/$expected (${pct(offset, expected)})")
                var lastPrinted = -1
                while (offset < expected) {
                    val want = minOf(chunkBytes.toLong(), expected - offset).toInt()
                    val out: OutputStream = BufferedOutputStream(FileOutputStream(partFile.toFile(), true))
                    val n = try {
                        out.use { client.getPartialObject(handle, offset, want, it) }
                    } catch (e: IOException) {
                        out.close()
                        throw e
                    }
                    if (n <= 0L) throw IOException("相机在 offset=$offset 返回 0 字节")
                    offset += n
                    val p = pct(offset, expected)
                    if (p / 10 != lastPrinted / 10 || offset >= expected) {
                        println("  进度 $p% ($offset/$expected 字节)")
                        lastPrinted = p
                    }
                }
            }
            val actualSize = Files.size(partFile)
            if (actualSize != expected) throw IOException("大小不一致：收到 $actualSize，应为 $expected")
            val digest = sha256(partFile)
            Files.move(partFile, finalFile, StandardCopyOption.REPLACE_EXISTING)
            println("下载完成：${finalFile.toAbsolutePath()} ($actualSize 字节) SHA-256=$digest 尝试次数=$attempt")
            return finalFile
        } catch (e: IOException) {
            lastError = e
            println("下载中断（第 $attempt/$maxAttempts 次）：${e.javaClass.simpleName}: ${e.message}")
            if (attempt < maxAttempts) Thread.sleep(500L * attempt)
        } finally {
            runCatching { client?.close() }
        }
    }
    throw IOException("下载失败，已重试 $maxAttempts 次", lastError)
}

private fun pct(done: Long, total: Long): Int = ((done * 100) / total.coerceAtLeast(1)).toInt()

private fun watch(host: String, port: Int, guid: ByteArray, name: String, timeoutMs: Int, seconds: Int) {
    val events = CopyOnWriteArrayList<String>()
    val dropped = CountDownLatch(1)
    makeClient(
        host, port, guid, name, timeoutMs,
        onEvent = { e ->
            events += "事件 ${Ptp.eventName(e.code)} params=${e.params}"
            println("事件：${Ptp.eventName(e.code)} params=${e.params}")
        },
        onDisconnect = { e ->
            println("事件通道断开：${e?.message}")
            dropped.countDown()
        },
    ).use { client ->
        client.connect()
        client.openSession()
        println("监听 $seconds 秒（相机上拍照/切换锁定试试）...")
        val deadline = System.currentTimeMillis() + seconds * 1000L
        while (System.currentTimeMillis() < deadline && dropped.count != 0L) {
            val queue = runCatching { client.getNikonEventQueue() }.getOrElse { emptyList() }
            for (e in queue) println("0x90C7 队列：${Ptp.eventName(e.code)} params=${e.params}")
            Thread.sleep(500)
        }
        println("监听结束，收到事件 ${events.size} 条")
    }
}

private fun runDemo(cfg: ProbeConfig): Int {
    val server = DemoPtpServer(initialObjects = 120).start()
    val demoDir = Files.createTempDirectory("z50ii-probe-demo-")
    try {
        println("== 第0轮 PTP/IP 探针：内置模拟相机 127.0.0.1:${server.port} ==")
        report(server.host, server.port, PtpIpClient.DEFAULT_GUID, cfg.friendlyName, cfg.timeoutMs, true, false, 4)
        val objects = server.snapshotObjects()
        println("模拟相机：共 ${objects.size} 个对象，锁定(保护位=1) ${objects.count { it.protection != 0 }} 个")

        val target = objects.first { it.handle == 51 }
        server.dropNextPartialAfterBytes = 150_123
        println("\n== 故障注入：下载 handle=${target.handle} ${target.name} (${target.size} 字节)，首包 150123 字节后断开连接 ==")
        val file = probeDownload(
            server.host, server.port, PtpIpClient.DEFAULT_GUID, cfg.friendlyName,
            cfg.timeoutMs, target.handle, demoDir, chunkBytes = 256 * 1024, maxAttempts = 5,
        )
        val expected = DemoMedia.range(target, 0, target.size.toInt())
        val actual = Files.readAllBytes(file)
        val ok = expected.contentEquals(actual)
        println("模拟断线续传文件比对：${if (ok) "PASS（字节完全一致）" else "FAIL"}")
        if (!ok) return 1

        // Event channel + vendor queue check.
        println("\n== 事件通道：模拟相机新拍一张照片 ==")
        val events = CopyOnWriteArrayList<PtpEvent>()
        val latch = CountDownLatch(1)
        makeClient(server.host, server.port, PtpIpClient.DEFAULT_GUID, cfg.friendlyName, cfg.timeoutMs, onEvent = {
            events += it
            latch.countDown()
        }).use { client ->
            client.connect()
            client.openSession()
            val newHandle = server.simulateCapture()
            val got = latch.await(3, TimeUnit.SECONDS)
            val queue = client.getNikonEventQueue()
            println("新照片 handle=$newHandle 事件通道收到=${if (got) Ptp.eventName(events.first().code) + " params=" + events.first().params else "超时"} 0x90C7队列=${queue.size}条")
            if (!got || events.first().params.firstOrNull() != newHandle.toLong()) {
                println("事件校验：FAIL")
                return 1
            }
        }
        println("\n== 协议探针模拟自检全部通过 ==")
        return 0
    } finally {
        runCatching { server.close() }
        runCatching {
            Files.walk(demoDir).use { stream ->
                stream.sorted(Comparator.reverseOrder()).forEach { runCatching { Files.delete(it) } }
            }
        }
    }
}