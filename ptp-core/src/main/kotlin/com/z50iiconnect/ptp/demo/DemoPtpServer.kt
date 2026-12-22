package com.z50iiconnect.ptp.demo

import com.z50iiconnect.ptp.LeReader
import com.z50iiconnect.ptp.LeWriter
import com.z50iiconnect.ptp.Ptp
import com.z50iiconnect.ptp.PtpException
import com.z50iiconnect.ptp.PtpInitAck
import com.z50iiconnect.ptp.PtpObjectInfo
import com.z50iiconnect.ptp.PtpPacket
import com.z50iiconnect.ptp.PtpPackets
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.DataInputStream
import java.io.EOFException
import java.io.IOException
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.charset.StandardCharsets
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.util.Collections
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

/**
 * An in-process PTP/IP camera simulator. It speaks the same packet framing as the Z50II client and
 * can inject the failures that matter for this project: rejected init, half-open transfers, busy
 * responses, new-object events, and protection changes.
 */
class DemoPtpServer(
    private val requestedPort: Int = 0,
    initialObjects: Int = 120,
    private val rejectGuid: ByteArray? = null,
) : Closeable {
    private val serverSocket = ServerSocket().apply {
        reuseAddress = true
        bind(InetSocketAddress(InetAddress.getByName("127.0.0.1"), requestedPort))
    }
    private val running = AtomicBoolean(true)
    private val connectionCounter = AtomicLong(0)
    private val lock = Any()

    private val objects = LinkedHashMap<Int, DemoObject>()
    private val vendorEvents = ArrayDeque<PtpEventRecord>()
    private val eventMonitors = mutableListOf<OutputStream>()
    private var nextHandle = 1
    private var pendingCommand: Session? = null

    @Volatile
    private var activeSession: Session? = null

    /** Test hooks. They are consumed by the next matching request. */
    @Volatile var failNextInit: Boolean = false
    @Volatile var sessionAlreadyOpenOnce: Boolean = false
    @Volatile var busyNextCommand: Boolean = false
    @Volatile var partialUnsupported: Boolean = false
    @Volatile var dropNextPartialAfterBytes: Long = -1
    @Volatile var strictPartialLimit: Boolean = false
    @Volatile var lastSessionOpenCount: Int = 0
    @Volatile var pairingMode: Boolean = false
        private set
    @Volatile var paired: Boolean = false
        private set
    @Volatile var pairingCompleteCount: Int = 0
        private set

    val pairingCode: String = "1472"

    val port: Int get() = serverSocket.localPort
    val host: String get() = "127.0.0.1"
    val connectionCount: Long get() = connectionCounter.get()

    init {
        repeat(initialObjects) {
            addObjectInternal(
                name = null,
                forceProtected = null,
            )
        }
    }

    fun start(): DemoPtpServer {
        Thread({ acceptLoop() }, "demo-ptp-accept").apply { isDaemon = true; start() }
        return this
    }

    fun snapshotObjects(): List<DemoObject> = synchronized(lock) { objects.values.toList() }
    fun snapshotHandles(): List<Int> = synchronized(lock) { objects.keys.toList() }
    fun snapshotVendorEvents(): List<PtpEventRecord> = synchronized(lock) { vendorEvents.toList() }

    fun addPhoto(name: String? = null, ext: String = "JPG", forceProtected: Boolean? = null): Int =
        addObjectInternal(name, forceProtected, ext)

    fun setProtected(handle: Int, protected: Boolean) = synchronized(lock) {
        val old = objects[handle] ?: return@synchronized
        objects[handle] = old.copy(protection = if (protected) 1 else 0)
    }

    fun queueVendorEvent(code: Int, param: Long) = synchronized(lock) {
        vendorEvents.addLast(PtpEventRecord(code, param))
    }

    fun pushEvent(code: Int, vararg params: Long) {
        val payload = LeWriter().u16(code).u32(0).apply { params.forEach { u32(it) } }.toByteArray()
        val targets = synchronized(lock) { eventMonitors.toList() }
        for (out in targets) {
            try {
                synchronized(out) { PtpPackets.write(out, Ptp.PACKET_EVENT, payload) }
            } catch (_: IOException) {
            }
        }
    }

    fun simulateCapture(ext: String = "JPG"): Int {
        val handle = addPhoto(ext = ext)
        queueVendorEvent(Ptp.EVENT_OBJECT_ADDED, handle.toLong())
        pushEvent(Ptp.EVENT_OBJECT_ADDED, handle.toLong())
        return handle
    }

    fun forceDisconnectClients() {
        val s = activeSession
        runCatching { s?.commandSocket?.close() }
        runCatching { s?.eventSocket?.close() }
        synchronized(lock) {
            for (out in eventMonitors) runCatching { out.close() }
            eventMonitors.clear()
        }
    }

    private fun addObjectInternal(name: String?, forceProtected: Boolean?, requestedExt: String? = null): Int {
        synchronized(lock) {
            val handle = nextHandle++
            val ext = requestedExt ?: FORMAT_CYCLE[(handle - 1) % FORMAT_CYCLE.size]
            val fileName = name ?: ("DSC_${handle.toString().padStart(4, '0')}.$ext")
            val format = when (ext) {
                "JPG", "JPEG" -> Ptp.FORMAT_EXIF_JPEG
                "NEF" -> Ptp.FORMAT_NEF
                "HEIF", "HEIC" -> Ptp.FORMAT_HEIF
                "MOV" -> Ptp.FORMAT_MOV
                "MP4" -> Ptp.FORMAT_MP4
                else -> Ptp.FORMAT_EXIF_JPEG
            }
            val size = when (ext) {
                "NEF" -> 620_000L + (handle % 5) * 30_000L
                "HEIF", "HEIC" -> 140_000L + (handle % 3) * 12_000L
                "MOV" -> 2_600_000L
                "MP4" -> 4_000_000L
                else -> 180_000L + (handle % 7) * 15_000L
            }
            val protected = forceProtected ?: (handle % 17 == 0)
            val capture = BASE_TIME.plusMinutes(handle.toLong() * 7L).format(CAPTURE_FMT)
            objects[handle] = DemoObject(
                handle = handle,
                storageId = CARD_STORAGE_ID,
                name = fileName,
                ext = ext,
                format = format,
                protection = if (protected) 1 else 0,
                size = size,
                captureDate = capture,
                width = if (ext in VIDEO_EXTS) 3840 else 5568,
                height = if (ext in VIDEO_EXTS) 2160 else 3712,
            )
            return handle
        }
    }

    private fun acceptLoop() {
        while (running.get()) {
            val socket = try {
                serverSocket.accept()
            } catch (_: IOException) {
                break
            }
            try {
                socket.tcpNoDelay = true
                socket.soTimeout = 15_000
                val input = DataInputStream(BufferedInputStream(socket.getInputStream(), 32 * 1024))
                val output = BufferedOutputStream(socket.getOutputStream(), 32 * 1024)
                val first = PtpPackets.read(input)
                when (first.type) {
                    Ptp.PACKET_INIT_COMMAND_REQUEST -> handleInitCommand(socket, input, output, first.payload)
                    Ptp.PACKET_INIT_EVENT_REQUEST -> handleInitEvent(socket, input, output, first.payload)
                    else -> socket.close()
                }
            } catch (_: Throwable) {
                runCatching { socket.close() }
            }
        }
    }

    private fun handleInitCommand(
        socket: Socket,
        input: DataInputStream,
        output: BufferedOutputStream,
        payload: ByteArray,
    ) {
        val requestedGuid = payload.copyOfRange(0, minOf(16, payload.size))
        val reject = failNextInit || (rejectGuid != null && !rejectGuid.contentEquals(requestedGuid))
        if (failNextInit) failNextInit = false
        if (reject) {
            PtpPackets.write(output, Ptp.PACKET_INIT_FAIL, LeWriter().u32(1L).toByteArray())
            socket.close()
            return
        }
        synchronized(lock) {
            activeSession?.closeQuietly()
            eventMonitors.clear()
        }
        val conn = connectionCounter.incrementAndGet()
        val session = Session(conn, socket, input, output)
        pendingCommand = session
        activeSession = session
        val ack = LeWriter()
            .u32(conn)
            .write(CAMERA_GUID)
            .also { w -> CAMERA_NAME.forEach { ch -> w.write(ch.toString().toByteArray(StandardCharsets.UTF_16LE)) } }
            .u16(0)
            .toByteArray()
        PtpPackets.write(output, Ptp.PACKET_INIT_COMMAND_ACK, ack)
    }

    private fun handleInitEvent(
        socket: Socket,
        input: DataInputStream,
        output: BufferedOutputStream,
        payload: ByteArray,
    ) {
        val conn = if (payload.size >= 4) LeReader(payload).u32() else -1L
        val pending = pendingCommand
        if (pending == null || pending.connectionNumber != conn) {
            PtpPackets.write(output, Ptp.PACKET_INIT_FAIL, LeWriter().u32(1L).toByteArray())
            socket.close()
            return
        }
        pendingCommand = null
        pending.eventSocket = socket
        pending.eventOut = output
        pending.eventIn = input
        socket.soTimeout = 0
        synchronized(lock) { eventMonitors += output }
        PtpPackets.write(output, Ptp.PACKET_INIT_EVENT_ACK, ByteArray(0))
        Thread({ runCommandLoop(pending) }, "demo-ptp-session-${pending.connectionNumber}").apply {
            isDaemon = true
            start()
        }
    }

    private fun runCommandLoop(session: Session) {
        var opened = false
        try {
            while (running.get() && !session.commandSocket.isClosed) {
                val packet = PtpPackets.read(session.commandIn)
                if (packet.type != Ptp.PACKET_COMMAND_REQUEST) continue
                val r = LeReader(packet.payload)
                r.u32() // data phase info
                val opcode = r.u16()
                val tx = r.u32()
                val params = ArrayList<Long>()
                while (r.remaining >= 4) params += r.u32()

                if (busyNextCommand) {
                    busyNextCommand = false
                    sendResponse(session, opcode, tx, Ptp.RESP_DEVICE_BUSY)
                    continue
                }
                try {
                    when (opcode) {
                        Ptp.OP_OPEN_SESSION -> {
                            if (sessionAlreadyOpenOnce) {
                                sessionAlreadyOpenOnce = false
                                throw PtpException(Ptp.RESP_SESSION_ALREADY_OPEN)
                            }
                            opened = true
                            synchronized(lock) { lastSessionOpenCount++ }
                        }
                        Ptp.OP_CLOSE_SESSION -> opened = false
                        Ptp.OP_GET_DEVICE_INFO -> sendData(session, opcode, tx, deviceInfoBytes())
                        Ptp.OP_GET_STORAGE_IDS -> sendData(
                            session, opcode, tx,
                            LeWriter().u32(2L).u32(CARD_STORAGE_ID).u32(SDRAM_STORAGE_ID).toByteArray(),
                        )
                        Ptp.OP_NIKON_STORAGE_IDS -> sendData(
                            session, opcode, tx, LeWriter().u32(1L).u32(CARD_STORAGE_ID).toByteArray(),
                        )
                        Ptp.OP_GET_STORAGE_INFO -> {
                            val sid = params.getOrElse(0) { throw PtpException(Ptp.RESP_INVALID_STORAGE_ID) }
                            sendData(session, opcode, tx, storageInfoBytes(sid))
                        }
                        Ptp.OP_GET_OBJECT_HANDLES -> {
                            val sid = params.getOrElse(0) { throw PtpException(Ptp.RESP_INVALID_STORAGE_ID) }
                            if (sid != CARD_STORAGE_ID && sid != SDRAM_STORAGE_ID) {
                                throw PtpException(Ptp.RESP_INVALID_STORAGE_ID)
                            }
                            val handles = synchronized(lock) {
                                if (sid == SDRAM_STORAGE_ID) emptyList() else objects.keys.toList()
                            }
                            val w = LeWriter().u32(handles.size.toLong())
                            handles.forEach { w.u32(it.toLong()) }
                            sendData(session, opcode, tx, w.toByteArray())
                        }
                        Ptp.OP_GET_OBJECT_INFO -> {
                            val handle = params.getOrElse(0) { throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE) }.toInt()
                            val obj = synchronized(lock) { objects[handle] }
                                ?: throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE)
                            sendData(session, opcode, tx, objectInfoBytes(obj))
                        }
                        Ptp.OP_GET_THUMB -> {
                            val handle = params.getOrElse(0) { throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE) }.toInt()
                            synchronized(lock) { objects[handle] } ?: throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE)
                            sendData(session, opcode, tx, DemoMedia.THUMB_JPEG)
                        }
                        Ptp.OP_NIKON_LARGE_THUMB -> {
                            val handle = params.getOrElse(0) { throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE) }.toInt()
                            synchronized(lock) { objects[handle] } ?: throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE)
                            sendData(session, opcode, tx, DemoMedia.LARGE_JPEG)
                        }
                        Ptp.OP_GET_OBJECT -> {
                            val handle = params.getOrElse(0) { throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE) }.toInt()
                            val obj = synchronized(lock) { objects[handle] }
                                ?: throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE)
                            sendObjectRange(session, opcode, tx, obj, 0, obj.size, allowDrop = false)
                        }
                        Ptp.OP_GET_PARTIAL_OBJECT -> {
                            val handle = params.getOrElse(0) { throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE) }.toInt()
                            val offset = params.getOrElse(1) { 0 }
                            val maxLen = params.getOrElse(2) { 0 }
                            val obj = synchronized(lock) { objects[handle] }
                                ?: throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE)
                            if (offset >= obj.size) throw PtpException(Ptp.RESP_INVALID_PARAMETER)
                            var len = minOf(maxLen, obj.size - offset)
                            if (strictPartialLimit) len = minOf(len, 64 * 1024L)
                            sendObjectRange(session, opcode, tx, obj, offset, len, allowDrop = true)
                        }
                        Ptp.OP_NIKON_GET_EVENT -> {
                            val bytes = synchronized(lock) {
                                val count = vendorEvents.size.coerceAtMost(128)
                                val w = LeWriter().u16(count)
                                repeat(count) {
                                    val e = vendorEvents.removeFirst()
                                    w.u16(e.code).u32(e.param)
                                }
                                w.toByteArray()
                            }
                            sendData(session, opcode, tx, bytes)
                        }
                        Ptp.OP_NIKON_PAIRING_MODE -> {
                            val mode = params.getOrElse(0) { throw PtpException(Ptp.RESP_INVALID_PARAMETER) }
                            if (mode != 9L && mode != 13L) throw PtpException(Ptp.RESP_INVALID_PARAMETER)
                            synchronized(lock) { pairingMode = mode == 9L }
                        }
                        Ptp.OP_NIKON_GET_PAIRING_CODE -> {
                            if (!pairingMode) throw PtpException(Ptp.RESP_GENERAL_ERROR)
                            sendData(session, opcode, tx, pairingCodePayload())
                        }
                        Ptp.OP_NIKON_COMPLETE_PAIRING -> {
                            val decision = params.getOrElse(0) { throw PtpException(Ptp.RESP_INVALID_PARAMETER) }
                            if (decision != Ptp.RESP_OK.toLong()) throw PtpException(Ptp.RESP_INVALID_PARAMETER)
                            if (!paired) pairingCompleteCount++
                            synchronized(lock) {
                                paired = true
                                pairingMode = false
                            }
                        }
                        Ptp.OP_DELETE_OBJECT -> {
                            val handle = params.getOrElse(0) { throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE) }.toInt()
                            val removed = synchronized(lock) {
                                val obj = objects[handle] ?: throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE)
                                if (obj.protection != 0) throw PtpException(Ptp.RESP_OBJECT_WRITE_PROTECTED)
                                objects.remove(handle)
                            }
                            if (removed != null) {
                                queueVendorEvent(Ptp.EVENT_OBJECT_REMOVED, handle.toLong())
                                pushEvent(Ptp.EVENT_OBJECT_REMOVED, handle.toLong())
                            }
                        }
                        Ptp.OP_SET_OBJECT_PROTECTION -> {
                            val handle = params.getOrElse(0) { throw PtpException(Ptp.RESP_INVALID_OBJECT_HANDLE) }.toInt()
                            val value = params.getOrElse(1) { 0 }.toInt()
                            setProtected(handle, value != 0)
                        }
                        else -> throw PtpException(Ptp.RESP_OPERATION_NOT_SUPPORTED)
                    }
                } catch (d: DropConnection) {
                    throw d
                } catch (e: PtpException) {
                    sendResponse(session, opcode, tx, e.code)
                    continue
                }
                sendResponse(session, opcode, tx, Ptp.RESP_OK)
            }
        } catch (_: DropConnection) {
            // Simulated Wi-Fi loss: close without END_DATA or response.
        } catch (_: EOFException) {
        } catch (_: IOException) {
        } catch (_: Throwable) {
        } finally {
            session.closeQuietly()
            synchronized(lock) {
                session.eventOut?.let { eventMonitors.remove(it) }
            }
        }
    }

    private fun sendResponse(session: Session, opcode: Int, tx: Long, code: Int) {
        // Match real Z50II firmware: u16 response code + u32 transaction id (no data-phase / opcode header).
        val payload = LeWriter().u16(code).u32(tx).toByteArray()
        synchronized(session.commandOut) {
            PtpPackets.write(session.commandOut, Ptp.PACKET_COMMAND_RESPONSE, payload)
        }
    }

    private fun sendData(session: Session, opcode: Int, tx: Long, data: ByteArray, allowDrop: Boolean = false) {
        synchronized(session.commandOut) {
            PtpPackets.write(
                session.commandOut,
                Ptp.PACKET_START_DATA,
                LeWriter().u32(tx).u64(data.size.toLong()).toByteArray(),
            )
            var offset = 0
            if (data.isEmpty()) {
                PtpPackets.write(session.commandOut, Ptp.PACKET_END_DATA, LeWriter().u32(tx).toByteArray())
                return
            }
            while (offset < data.size) {
                val n = minOf(64 * 1024, data.size - offset)
                val last = offset + n >= data.size
                val type = if (last) Ptp.PACKET_END_DATA else Ptp.PACKET_DATA
                val packet = ByteArray(4 + n)
                LeWriter().u32(tx).toByteArray().copyInto(packet, 0)
                data.copyInto(packet, 4, offset, offset + n)
                PtpPackets.write(session.commandOut, type, packet)
                offset += n
            }
        }
    }

    /**
     * Streams generated object bytes in [offset, offset+length). If a drop fault is armed, sends
     * the configured prefix and throws [DropConnection] without END_DATA or a response.
     */
    private fun sendObjectRange(
        session: Session,
        opcode: Int,
        tx: Long,
        obj: DemoObject,
        offset: Long,
        length: Long,
        allowDrop: Boolean,
    ) {
        val dropAt = if (allowDrop && dropNextPartialAfterBytes >= 0) {
            val v = dropNextPartialAfterBytes
            dropNextPartialAfterBytes = -1
            v.coerceAtMost(length)
        } else {
            -1L
        }
        synchronized(session.commandOut) {
            PtpPackets.write(
                session.commandOut,
                Ptp.PACKET_START_DATA,
                LeWriter().u32(tx).u64(length).toByteArray(),
            )
            var sent = 0L
            val packetSize = 64 * 1024
            if (dropAt >= 0) {
                val toSend = dropAt.coerceAtMost(length)
                while (sent < toSend) {
                    val n = minOf(packetSize.toLong(), toSend - sent).toInt()
                    val frag = DemoMedia.range(obj, offset + sent, n)
                    val payload = ByteArray(4 + n)
                    LeWriter().u32(tx).toByteArray().copyInto(payload, 0)
                    frag.copyInto(payload, 4)
                    PtpPackets.write(session.commandOut, Ptp.PACKET_DATA, payload)
                    sent += n
                }
                throw DropConnection()
            }
            if (length == 0L) {
                PtpPackets.write(session.commandOut, Ptp.PACKET_END_DATA, LeWriter().u32(tx).toByteArray())
                return
            }
            while (sent < length) {
                val n = minOf(packetSize.toLong(), length - sent).toInt()
                val last = sent + n >= length
                val frag = DemoMedia.range(obj, offset + sent, n)
                val payload = ByteArray(4 + n)
                LeWriter().u32(tx).toByteArray().copyInto(payload, 0)
                frag.copyInto(payload, 4)
                PtpPackets.write(
                    session.commandOut,
                    if (last) Ptp.PACKET_END_DATA else Ptp.PACKET_DATA,
                    payload,
                )
                sent += n
            }
        }
    }

    private fun pairingCodePayload(): ByteArray {
        val digits = pairingCode.map { it.digitToInt().toByte() }.toByteArray()
        val payload = ByteArray(20 + digits.size)
        payload[16] = (digits.size and 0xFF).toByte()
        payload[17] = ((digits.size shr 8) and 0xFF).toByte()
        digits.copyInto(payload, 20)
        return payload
    }

    private fun deviceInfoBytes(): ByteArray {
        val w = LeWriter()
            .u16(100)
            .u32(10)
            .u16(100)
            .ptpString("Z50II Connect demo camera")
            .u16(0)
        val ops = listOf(
            Ptp.OP_GET_DEVICE_INFO, Ptp.OP_OPEN_SESSION, Ptp.OP_CLOSE_SESSION,
            Ptp.OP_GET_STORAGE_IDS, Ptp.OP_GET_STORAGE_INFO, Ptp.OP_GET_OBJECT_HANDLES,
            Ptp.OP_GET_OBJECT_INFO, Ptp.OP_GET_OBJECT, Ptp.OP_GET_THUMB,
            Ptp.OP_SET_OBJECT_PROTECTION, Ptp.OP_NIKON_GET_EVENT, Ptp.OP_NIKON_LARGE_THUMB,
            Ptp.OP_NIKON_STORAGE_IDS, Ptp.OP_NIKON_PAIRING_MODE,
            Ptp.OP_NIKON_GET_PAIRING_CODE, Ptp.OP_NIKON_COMPLETE_PAIRING,
        ).let { base -> if (partialUnsupported) base else base + Ptp.OP_GET_PARTIAL_OBJECT }
        writeU16Array(w, ops)
        writeU16Array(
            w,
            listOf(
                Ptp.EVENT_OBJECT_ADDED, Ptp.EVENT_OBJECT_REMOVED, Ptp.EVENT_OBJECT_INFO_CHANGED,
                Ptp.EVENT_STORE_ADDED, Ptp.EVENT_STORE_REMOVED, Ptp.EVENT_DEVICE_PROP_CHANGED,
                Ptp.EVENT_OBJECT_ADDED_IN_SDRAM, Ptp.EVENT_NIKON_OBJECT_ADDED_VARIANT,
            ),
        )
        writeU16Array(w, emptyList())
        writeU16Array(w, listOf(Ptp.FORMAT_EXIF_JPEG, Ptp.FORMAT_NEF, Ptp.FORMAT_MOV))
        writeU16Array(w, listOf(Ptp.FORMAT_EXIF_JPEG, Ptp.FORMAT_NEF, Ptp.FORMAT_HEIF, Ptp.FORMAT_MOV, Ptp.FORMAT_MP4))
        w.ptpString("NIKON CORPORATION")
            .ptpString("NIKON Z 50II")
            .ptpString("C 1.11")
            .ptpString("DEMO00000001")
        return w.toByteArray()
    }

    private fun writeU16Array(w: LeWriter, values: List<Int>) {
        w.u32(values.size.toLong())
        values.forEach { w.u16(it) }
    }

    private fun storageInfoBytes(storageId: Long): ByteArray {
        val w = LeWriter()
        if (storageId == SDRAM_STORAGE_ID) {
            w.u16(4).u16(0).u16(0).u64(64L * 1024 * 1024).u64(64L * 1024 * 1024).u32(0)
                .ptpString("SDRAM").ptpString("")
        } else {
            w.u16(2).u16(2).u16(0)
                .u64(128L * 1024 * 1024 * 1024)
                .u64(48L * 1024 * 1024 * 1024)
                .u32(8453)
                .ptpString("SD card")
                .ptpString("Z50II-128G")
        }
        return w.toByteArray()
    }

    private fun objectInfoBytes(obj: DemoObject): ByteArray {
        val w = LeWriter()
            .u32(obj.storageId)
            .u16(obj.format)
            .u16(obj.protection)
            .u32(obj.size)
            .u16(Ptp.FORMAT_EXIF_JPEG)
            .u32(DemoMedia.THUMB_JPEG.size.toLong())
            .u32(160)
            .u32(120)
            .u32(obj.width.toLong())
            .u32(obj.height.toLong())
            .u32(0) // image bit depth (present in PTP ObjectInfo before parent object)
            .u32(0) // parent
            .u16(0) // association type
            .u32(0) // association desc
            .u32(obj.handle.toLong())
            .ptpString(obj.name)
            .ptpString(obj.captureDate)
            .ptpString(obj.captureDate)
            .ptpString("")
        return w.toByteArray()
    }

    override fun close() {
        if (!running.compareAndSet(true, false)) return
        runCatching { serverSocket.close() }
        runCatching { activeSession?.closeQuietly() }
    }

    private class DropConnection : RuntimeException()

    private class Session(
        val connectionNumber: Long,
        val commandSocket: Socket,
        val commandIn: DataInputStream,
        val commandOut: BufferedOutputStream,
    ) {
        var eventSocket: Socket? = null
        var eventIn: DataInputStream? = null
        var eventOut: BufferedOutputStream? = null

        fun closeQuietly() {
            runCatching { commandSocket.close() }
            runCatching { eventSocket?.close() }
        }
    }

    data class DemoObject(
        val handle: Int,
        val storageId: Long,
        val name: String,
        val ext: String,
        val format: Int,
        val protection: Int,
        val size: Long,
        val captureDate: String,
        val width: Int,
        val height: Int,
    )

    data class PtpEventRecord(val code: Int, val param: Long)

    companion object {
        const val CARD_STORAGE_ID = 0x00010001L
        const val SDRAM_STORAGE_ID = 0xFFFFFFFFL
        val CAMERA_GUID: ByteArray = byteArrayOf(
            0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x12,
            0x34, 0x56, 0x78, 0x01, 0x02, 0x03, 0x04, 0x05,
        )
        private const val CAMERA_NAME = "NIKON Z 50II"
        private val BASE_TIME: LocalDateTime = LocalDateTime.of(2026, 12, 1, 8, 0, 30)
        private val CAPTURE_FMT: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyyMMdd'T'HHmmss")
        private val FORMAT_CYCLE = listOf(
            "JPG", "JPG", "JPG", "JPG", "JPG", "JPG", "JPG", "JPG", "JPG", "JPG",
            "JPG", "NEF", "NEF", "NEF", "NEF", "JPG", "HEIF", "MOV", "JPG", "MP4",
        )
        private val VIDEO_EXTS = setOf("MOV", "MP4")
    }
}

object DemoMedia {
    // Smallest valid 1x1 JPEG, enough for tests that verify JPEG decoding.
    val THUMB_JPEG: ByteArray = byteArrayOf(
        0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte(), 0x00, 0x10, 0x4A, 0x46,
        0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00,
        0xFF.toByte(), 0xDB.toByte(), 0x00, 0x43, 0x00,
        0x08, 0x06, 0x06, 0x07, 0x06, 0x05, 0x08, 0x07, 0x07, 0x07, 0x09, 0x09, 0x08,
        0x0A, 0x0C, 0x14, 0x0D, 0x0C, 0x0B, 0x0B, 0x0C, 0x19, 0x12, 0x13, 0x0F, 0x14,
        0x1D, 0x1A, 0x1F, 0x1E, 0x1D, 0x1A, 0x1C, 0x1C, 0x20, 0x24, 0x2E, 0x27, 0x20,
        0x22, 0x2C, 0x23, 0x1C, 0x1C, 0x28, 0x37, 0x29, 0x2C, 0x30, 0x31, 0x34, 0x34,
        0x34, 0x1F, 0x27, 0x39, 0x3D, 0x38, 0x32, 0x3C, 0x2E, 0x33, 0x34, 0x32,
        0xFF.toByte(), 0xC0.toByte(), 0x00, 0x0B, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01,
        0x01, 0x11, 0x00,
        0xFF.toByte(), 0xC4.toByte(), 0x00, 0x1F, 0x00, 0x00, 0x01, 0x05, 0x01, 0x01,
        0x01, 0x01, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B,
        0xFF.toByte(), 0xC4.toByte(), 0x00, 0xB5.toByte(), 0x10, 0x00, 0x02, 0x01, 0x03,
        0x03, 0x02, 0x04, 0x03, 0x05, 0x05, 0x04, 0x04, 0x00, 0x00, 0x01, 0x7D,
        0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06,
        0x13, 0x51, 0x61, 0x07, 0x22, 0x71, 0x14, 0x32, 0x81.toByte(), 0x91.toByte(),
        0xA1.toByte(), 0x08, 0x23, 0x42, 0xB1.toByte(), 0xC1.toByte(), 0x15, 0x52,
        0xD1.toByte(), 0xF0.toByte(), 0x24, 0x33, 0x62, 0x72, 0x82.toByte(), 0x09,
        0x0A, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2A,
        0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47,
        0x48, 0x49, 0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5A, 0x63,
        0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6A, 0x73, 0x74, 0x75, 0x76, 0x77,
        0x78, 0x79, 0x7A, 0x83.toByte(), 0x84.toByte(), 0x85.toByte(), 0x86.toByte(),
        0x87.toByte(), 0x88.toByte(), 0x89.toByte(), 0x8A.toByte(), 0x92.toByte(),
        0x93.toByte(), 0x94.toByte(), 0x95.toByte(), 0x96.toByte(), 0x97.toByte(),
        0x98.toByte(), 0x99.toByte(), 0x9A.toByte(), 0xA2.toByte(), 0xA3.toByte(),
        0xA4.toByte(), 0xA5.toByte(), 0xA6.toByte(), 0xA7.toByte(), 0xA8.toByte(),
        0xA9.toByte(), 0xAA.toByte(), 0xB2.toByte(), 0xB3.toByte(), 0xB4.toByte(),
        0xB5.toByte(), 0xB6.toByte(), 0xB7.toByte(), 0xB8.toByte(), 0xB9.toByte(),
        0xBA.toByte(), 0xC2.toByte(), 0xC3.toByte(), 0xC4.toByte(), 0xC5.toByte(),
        0xC6.toByte(), 0xC7.toByte(), 0xC8.toByte(), 0xC9.toByte(), 0xCA.toByte(),
        0xD2.toByte(), 0xD3.toByte(), 0xD4.toByte(), 0xD5.toByte(), 0xD6.toByte(),
        0xD7.toByte(), 0xD8.toByte(), 0xD9.toByte(), 0xDA.toByte(), 0xE1.toByte(),
        0xE2.toByte(), 0xE3.toByte(), 0xE4.toByte(), 0xE5.toByte(), 0xE6.toByte(),
        0xE7.toByte(), 0xE8.toByte(), 0xE9.toByte(), 0xEA.toByte(), 0xF1.toByte(),
        0xF2.toByte(), 0xF3.toByte(), 0xF4.toByte(), 0xF5.toByte(), 0xF6.toByte(),
        0xF7.toByte(), 0xF8.toByte(), 0xF9.toByte(), 0xFA.toByte(),
        0xFF.toByte(), 0xDA.toByte(), 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F,
        0x00, 0xD2.toByte(), 0xCF.toByte(), 0x20, 0xFF.toByte(), 0xD9.toByte(),
    )
    val LARGE_JPEG: ByteArray = THUMB_JPEG + ByteArray(4096) { (0x20 + (it and 0x3F)).toByte() }
    private val VIDEO_EXTS = setOf("MOV", "MP4")

    /** Deterministic bytes with file-signature headers so integrity checks are meaningful. */
    fun range(obj: DemoPtpServer.DemoObject, offset: Long, length: Int): ByteArray {
        val out = ByteArray(length)
        val header = when (obj.ext) {
            "JPG", "JPEG" -> byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte())
            "NEF" -> byteArrayOf(0x49, 0x49, 0x2A, 0x00)
            "HEIF", "HEIC" -> byteArrayOf(0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63)
            "MOV" -> byteArrayOf(0x00, 0x00, 0x00, 0x14, 0x66, 0x74, 0x79, 0x70, 0x71, 0x74, 0x20, 0x20)
            "MP4" -> byteArrayOf(0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6D, 0x70, 0x34, 0x32)
            else -> byteArrayOf()
        }
        for (i in 0 until length) {
            val pos = offset + i
            out[i] = when {
                pos < header.size -> header[pos.toInt()]
                obj.ext == "JPG" && pos == obj.size - 2 -> 0xFF.toByte()
                obj.ext == "JPG" && pos == obj.size - 1 -> 0xD9.toByte()
                else -> ((obj.handle * 31 + pos * 17) and 0xFF).toByte()
            }
        }
        return out
    }
}