package com.z50iiconnect.ptp

import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.DataInputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.charset.StandardCharsets
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

data class PtpInitAck(
    val connectionNumber: Long,
    val cameraGuid: ByteArray,
    val cameraName: String,
)

/**
 * Blocking PTP/IP client for Nikon Z-series bodies.
 *
 * A single [ReentrantLock] serialises every command transaction, matching the camera's single
 * command channel. The event socket has its own reader thread and never issues commands, so a
 * long transfer cannot corrupt the event stream. Callers that need cancellation or timeouts
 * wrap commands in a supervisor and close/reconnect the client.
 */
class PtpIpClient(
    val host: String,
    val port: Int = Ptp.DEFAULT_PORT,
    private val friendlyName: String = "Z50II Connect",
    private val guid: ByteArray = DEFAULT_GUID.copyOf(),
    private val connectTimeoutMs: Int = 5_000,
    private val readTimeoutMs: Int = 20_000,
    private val onEvent: (PtpEvent) -> Unit = {},
    private val onDisconnect: (Throwable?) -> Unit = {},
) : Closeable {
    private val lock = ReentrantLock()
    private val closed = AtomicBoolean(false)
    private val eventThreadStarted = AtomicBoolean(false)
    private val disconnectNotified = AtomicBoolean(false)

    @Volatile
    private var commandSocket: Socket? = null

    @Volatile
    private var eventSocket: Socket? = null

    @Volatile
    private var cmdIn: DataInputStream? = null

    @Volatile
    private var cmdOut: OutputStream? = null

    @Volatile
    private var eventInput: DataInputStream? = null

    @Volatile
    private var eventOut: OutputStream? = null

    private var nextTransactionId = 1
    private var sessionOpen = false

    @Volatile
    var initAck: PtpInitAck? = null
        private set

    val isClosed: Boolean get() = closed.get()
    val isSessionOpen: Boolean get() = sessionOpen && !closed.get()
    val eventsAvailable: Boolean get() = eventThreadStarted.get() && eventSocket?.isClosed == false

    fun connect(): PtpInitAck {
        check(!closed.get()) { "Client already closed" }
        val control = Socket()
        control.tcpNoDelay = true
        control.keepAlive = true
        control.soTimeout = readTimeoutMs
        control.connect(InetSocketAddress(host, port), connectTimeoutMs)
        // Nikon firmware drops connections that send PTP/IP data immediately after SYN-ACK.
        Thread.sleep(350)
        commandSocket = control
        cmdIn = DataInputStream(BufferedInputStream(control.getInputStream(), 64 * 1024))
        cmdOut = BufferedOutputStream(control.getOutputStream(), 16 * 1024)

        // Init_Command_Request: 16-byte GUID + null-terminated UTF-16LE friendly name + u32 0x00010000.
        // Nikon's own app ends the payload with that version word; some bodies reject init without it.
        val nameBytes = friendlyName.toByteArray(StandardCharsets.UTF_16LE)
        val initPayload = LeWriter()
            .write(ByteArray(16).also { System.arraycopy(guid, 0, it, 0, minOf(16, guid.size)) })
            .write(nameBytes)
            .u16(0)
            .u32(0x00010000L)
            .toByteArray()
        PtpPackets.write(cmdOut!!, Ptp.PACKET_INIT_COMMAND_REQUEST, initPayload)
        val ackPacket = PtpPackets.read(cmdIn!!)
        if (ackPacket.type == Ptp.PACKET_INIT_FAIL) {
            val code = if (ackPacket.payload.size >= 4) LeReader(ackPacket.payload).u32().toInt() else -1
            throw PtpIpException(ackPacket.type, code, "相机拒绝 PTP/IP 初始化（错误码 $code）")
        }
        if (ackPacket.type != Ptp.PACKET_INIT_COMMAND_ACK) {
            throw PtpIpException(ackPacket.type, -1, "相机返回了意外的握手包类型 ${ackPacket.type}")
        }
        val ar = LeReader(ackPacket.payload)
        val connNumber = ar.u32()
        val camGuid = ar.bytes(minOf(16, ar.remaining.coerceAtLeast(0))).let {
            if (it.size == 16) it else it.copyOf(16)
        }
        val camName = readNullTerminatedUtf16(ar)
        val ack = PtpInitAck(connNumber, camGuid, camName)
        initAck = ack

        // Init_Event_Request on a second TCP connection. Best effort: some bodies refuse the second
        // socket while the command channel is perfectly usable; event-loss is covered by polling.
        val evt = Socket()
        try {
            evt.tcpNoDelay = true
            evt.keepAlive = true
            evt.soTimeout = 8_000
            evt.connect(InetSocketAddress(host, port), connectTimeoutMs)
            Thread.sleep(350)
            val evtIn = DataInputStream(BufferedInputStream(evt.getInputStream(), 16 * 1024))
            val evtOut = BufferedOutputStream(evt.getOutputStream(), 1024)
            PtpPackets.write(evtOut, Ptp.PACKET_INIT_EVENT_REQUEST, LeWriter().u32(connNumber).toByteArray())
            val eventAck = PtpPackets.read(evtIn)
            if (eventAck.type != Ptp.PACKET_INIT_EVENT_ACK) {
                throw PtpIpException(eventAck.type, -1, "事件通道握手失败：包类型 ${eventAck.type}")
            }
            evt.soTimeout = 0
            eventSocket = evt
            eventInput = evtIn
            eventOut = evtOut
            startEventReader(evt)
        } catch (e: Throwable) {
            if (closed.get()) throw e
            runCatching { evt.close() }
            eventSocket = null
            eventInput = null
            eventOut = null
        }
        // Nikon bodies can be slow to answer after the first session command.
        control.soTimeout = maxOf(readTimeoutMs, 45_000)
        return ack
    }

    private fun startEventReader(socket: Socket) {
        if (!eventThreadStarted.compareAndSet(false, true)) return
        Thread({
            var failure: Throwable? = null
            try {
                val input = eventInput ?: throw IOException("Event socket not ready")
                while (!closed.get() && !socket.isClosed) {
                    val packet = PtpPackets.read(input)
                    if (packet.type == Ptp.PACKET_EVENT) {
                        val event = PtpDatasets.parseEvent(packet.payload)
                        if (event.code != 0) runCatching { onEvent(event) }
                    } else if (packet.type == Ptp.PACKET_PROBE_REQUEST) {
                        // Keep-alive probe from the body: answer with an empty probe response.
                        val out = eventOut
                        if (out != null) synchronized(out) {
                            PtpPackets.write(out, Ptp.PACKET_PROBE_RESPONSE, ByteArray(0))
                        }
                    }
                }
            } catch (e: Throwable) {
                failure = e
            } finally {
                if (!closed.get() && disconnectNotified.compareAndSet(false, true)) {
                    runCatching { onDisconnect(failure) }
                }
            }
        }, "ptp-event-reader").apply {
            isDaemon = true
            start()
        }
    }

    fun openSession(sessionId: Long = 1L) {
        try {
            transact(Ptp.OP_OPEN_SESSION, listOf(sessionId))
            sessionOpen = true
        } catch (e: PtpException) {
            if (e.code == Ptp.RESP_SESSION_ALREADY_OPEN) {
                // A previous app/crash may have left a session behind. Close and retry once.
                runCatching { transact(Ptp.OP_CLOSE_SESSION, emptyList()) }
                transact(Ptp.OP_OPEN_SESSION, listOf(sessionId))
                sessionOpen = true
            } else {
                throw e
            }
        }
    }

    fun closeSession() {
        if (!closed.get() && sessionOpen) {
            runCatching { transact(Ptp.OP_CLOSE_SESSION, emptyList()) }
        }
        sessionOpen = false
    }

    fun getDeviceInfo(): PtpDeviceInfo =
        PtpDatasets.parseDeviceInfo(transact(Ptp.OP_GET_DEVICE_INFO, emptyList(), maxCapture = 4 * 1024 * 1024))

    fun getStorageIds(): List<Long> =
        PtpDatasets.parseStorageIds(transact(Ptp.OP_GET_STORAGE_IDS, emptyList(), maxCapture = 64 * 1024))

    fun getNikonStorageIds(): List<Long> =
        PtpDatasets.parseStorageIds(transact(Ptp.OP_NIKON_STORAGE_IDS, emptyList(), maxCapture = 64 * 1024))

    fun getStorageInfo(storageId: Long): PtpStorageInfo {
        val bytes = transact(Ptp.OP_GET_STORAGE_INFO, listOf(storageId), maxCapture = 256 * 1024)
        return PtpDatasets.parseStorageInfo(storageId, bytes)
    }

    fun getObjectHandles(storageId: Long, format: Int = 0, parent: Long = 0): List<Int> {
        val bytes = transact(
            Ptp.OP_GET_OBJECT_HANDLES,
            listOf(storageId, format.toLong(), parent),
            maxCapture = 16 * 1024 * 1024,
        )
        return PtpDatasets.parseObjectHandles(bytes)
    }

    fun getObjectInfo(handle: Int): PtpObjectInfo {
        val bytes = transact(Ptp.OP_GET_OBJECT_INFO, listOf(handle.toLong() and 0xFFFFFFFFL), maxCapture = 256 * 1024)
        return PtpDatasets.parseObjectInfo(handle, 0, bytes)
    }

    fun getThumb(handle: Int): ByteArray =
        transact(Ptp.OP_GET_THUMB, listOf(handle.toLong() and 0xFFFFFFFFL), maxCapture = 32 * 1024 * 1024)

    fun getLargeThumbnail(handle: Int): ByteArray =
        transact(Ptp.OP_NIKON_LARGE_THUMB, listOf(handle.toLong() and 0xFFFFFFFFL), maxCapture = 32 * 1024 * 1024)

    fun getObject(handle: Int, sink: OutputStream): Long {
        var written = 0L
        transact(Ptp.OP_GET_OBJECT, listOf(handle.toLong() and 0xFFFFFFFFL), sink = { b, off, len ->
            sink.write(b, off, len)
            written += len
        })
        return written
    }

    /**
     * Downloads [length] bytes starting at [offset] with GetPartialObject. Data is streamed directly
     * to [sink] so a large movie chunk never has to be buffered as one ByteArray. Returns bytes read.
     */
    fun getPartialObject(handle: Int, offset: Long, length: Int, sink: OutputStream): Long {
        if (offset < 0 || offset > 0xFFFFFFFFL) throw IOException("Offset $offset exceeds PTP GetPartialObject range")
        var written = 0L
        transact(
            Ptp.OP_GET_PARTIAL_OBJECT,
            listOf(handle.toLong() and 0xFFFFFFFFL, offset, length.toLong() and 0xFFFFFFFFL),
            sink = { b, off, len ->
                sink.write(b, off, len)
                written += len
            },
        )
        return written
    }

    /**
     * Deletes an object from the camera. If the object is protected the camera may refuse with
     * ObjectWriteProtected; in that case clear protection first (used by "delete after transfer").
     */
    fun deleteObject(handle: Int) {
        try {
            transact(Ptp.OP_DELETE_OBJECT, listOf(handle.toLong() and 0xFFFFFFFFL))
        } catch (e: PtpException) {
            if (e.code == Ptp.RESP_OBJECT_WRITE_PROTECTED || e.code == Ptp.RESP_ACCESS_DENIED) {
                transact(Ptp.OP_SET_OBJECT_PROTECTION, listOf(handle.toLong() and 0xFFFFFFFFL, 0L))
                transact(Ptp.OP_DELETE_OBJECT, listOf(handle.toLong() and 0xFFFFFFFFL))
            } else {
                throw e
            }
        }
    }

    fun getNikonEventQueue(): List<PtpEvent> {
        val bytes = transact(Ptp.OP_NIKON_GET_EVENT, emptyList(), maxCapture = 64 * 1024)
        return PtpDatasets.parseNikonEvents(bytes)
    }

    /**
     * Registers this phone as a smart device the way SnapBridge does: enter Nikon's
     * pairing mode (0x9439 param 9), read the one-time pairing code (0x952B), accept
     * pairing (0x935A 0x2001), then leave pairing mode (0x9439 param 13).
     * The camera may ask the user to confirm on its screen; this call blocks until it answers.
     */
    fun pairAsSmartDevice(): String {
        transact(Ptp.OP_NIKON_PAIRING_MODE, listOf(9L))
        try {
            val code = runCatching {
                PtpDatasets.parsePairingCode(
                    transact(Ptp.OP_NIKON_GET_PAIRING_CODE, emptyList(), maxCapture = 4096),
                )
            }.getOrDefault("")
            transact(Ptp.OP_NIKON_COMPLETE_PAIRING, listOf(Ptp.RESP_OK.toLong()))
            return code
        } finally {
            runCatching { transact(Ptp.OP_NIKON_PAIRING_MODE, listOf(13L)) }
        }
    }

    /** Lightweight idle probe that does not allocate a large dataset. */
    fun ping() {
        transact(Ptp.OP_GET_STORAGE_IDS, emptyList(), maxCapture = 64 * 1024)
    }

    private fun transact(
        opcode: Int,
        params: List<Long>,
        sink: ((ByteArray, Int, Int) -> Unit)? = null,
        maxCapture: Int = 32 * 1024 * 1024,
    ): ByteArray = lock.withLock {
        if (closed.get()) throw IOException("PTP/IP client is closed")
        val output = cmdOut ?: throw IOException("Command socket is not connected")
        val input = cmdIn ?: throw IOException("Command socket is not connected")
        val tx = nextTransactionId++
        val request = LeWriter()
            .u32(1L) // data phase info: 1 is the conventional value for commands
            .u16(opcode)
            .u32(tx)
            .apply { params.forEach { u32(it) } }
            .toByteArray()
        try {
            PtpPackets.write(output, Ptp.PACKET_COMMAND_REQUEST, request)
            var captured: ByteArrayOutputStream? = if (sink == null) ByteArrayOutputStream() else null
            var dataSeen = 0L
            while (true) {
                val packet = PtpPackets.read(input)
                when (packet.type) {
                    Ptp.PACKET_START_DATA -> {
                        if (packet.payload.size >= 12) {
                            val sr = LeReader(packet.payload)
                            val dataTx = sr.u32()
                            val total = sr.u64()
                            if (dataTx == tx.toLong() && total > maxCapture.toLong() && sink == null) {
                                throw IOException("PTP data reply of $total bytes exceeds limit ($maxCapture bytes)")
                            }
                        }
                    }
                    Ptp.PACKET_DATA, Ptp.PACKET_END_DATA -> {
                        if (packet.payload.size < 4) throw IOException("Malformed PTP/IP data packet")
                        val dataTx = LeReader(packet.payload).u32()
                        if (dataTx != tx.toLong()) continue // stale fragment from an earlier transaction
                        val off = 4
                        val len = packet.payload.size - off
                        if (len > 0) {
                            dataSeen += len
                            if (sink != null) {
                                sink(packet.payload, off, len)
                            } else {
                                if (dataSeen > maxCapture) throw IOException("PTP data reply exceeds limit ($maxCapture bytes)")
                                captured!!.write(packet.payload, off, len)
                            }
                        }
                    }
                    Ptp.PACKET_COMMAND_RESPONSE -> {
                        // Real Z50II firmware sends a trimmed response header:
                        // u16 response code + u32 transaction id + optional u32 params (no data-phase word).
                        // Reading a u32 data-phase first over-reads zero-param responses (6 bytes) and kills the socket.
                        val raw = packet.payload
                        if (raw.size < 6) {
                            throw IOException(
                                "PTP/IP command response too short (${raw.size} bytes: ${hex(raw)}); " +
                                    "op=0x${opcode.toString(16)}, tx=$tx",
                            )
                        }
                        val r = LeReader(raw)
                        val code = r.u16()
                        val respTx = r.u32()
                        val respParams = ArrayList<Long>()
                        while (r.remaining >= 4) respParams += r.u32()
                        if (code != Ptp.RESP_OK) {
                            throw PtpException(
                                code,
                                "PTP ${Ptp.responseName(code)} (op=0x${opcode.toString(16)}, tx=$respTx/$tx" +
                                    (if (respParams.isEmpty()) "" else ", params=${respParams.joinToString { "0x${it.toString(16)}" }}") +
                                    ")",
                            )
                        }
                        return captured?.toByteArray() ?: ByteArray(0)
                    }
                    else -> {
                        // Ignore unrelated packets such as a late cancel ack.
                    }
                }
            }
            @Suppress("UNREACHABLE_CODE")
            ByteArray(0)
        } catch (e: PtpException) {
            throw e
        } catch (e: IOException) {
            throw e
        }
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        sessionOpen = false
        runCatching { commandSocket?.close() }
        runCatching { eventSocket?.close() }
        commandSocket = null
        eventSocket = null
        cmdIn = null
        cmdOut = null
        eventInput = null
        eventOut = null
    }

    companion object {
        /** Fixed initiator GUID advertised by Nikon's own app; bodies treat it as a known host. */
        val DEFAULT_GUID: ByteArray = byteArrayOf(
            0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
            0x88.toByte(), 0x99.toByte(), 0xAA.toByte(), 0xBB.toByte(),
            0xCC.toByte(), 0xDD.toByte(), 0xEE.toByte(), 0xFF.toByte(),
        )

        private fun hex(bytes: ByteArray): String =
            bytes.joinToString(" ") { "%02X".format(it.toInt() and 0xFF) }

        fun parseGuid(text: String): ByteArray {
            val clean = text.replace("-", "").replace(" ", "").trim()
            require(clean.length == 32 && clean.all { it.isDigit() || it.lowercaseChar() in 'a'..'f' }) {
                "GUID must be 32 hex characters"
            }
            return ByteArray(16) { clean.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
        }

        private fun readNullTerminatedUtf16(r: LeReader): String {
            val bytes = ByteArrayOutputStream()
            while (r.remaining >= 2) {
                val lo = r.u8()
                val hi = r.u8()
                if (lo == 0 && hi == 0) break
                bytes.write(lo)
                bytes.write(hi)
            }
            return String(bytes.toByteArray(), StandardCharsets.UTF_16LE).trimEnd('\u0000')
        }
    }
}