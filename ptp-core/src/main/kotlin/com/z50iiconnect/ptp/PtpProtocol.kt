package com.z50iiconnect.ptp

import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.charset.StandardCharsets
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** PTP/IP and PTP constants that are useful to the client and the probe. */
object Ptp {
    const val DEFAULT_PORT = 15740

    // PTP/IP packet types
    const val PACKET_INIT_COMMAND_REQUEST = 1
    const val PACKET_INIT_COMMAND_ACK = 2
    const val PACKET_INIT_EVENT_REQUEST = 3
    const val PACKET_INIT_EVENT_ACK = 4
    const val PACKET_INIT_FAIL = 5
    const val PACKET_COMMAND_REQUEST = 6
    const val PACKET_COMMAND_RESPONSE = 7
    const val PACKET_EVENT = 8
    const val PACKET_START_DATA = 9
    const val PACKET_DATA = 10
    const val PACKET_CANCEL = 11
    const val PACKET_END_DATA = 12
    const val PACKET_PROBE_REQUEST = 13
    const val PACKET_PROBE_RESPONSE = 14

    // PTP operations
    const val OP_GET_DEVICE_INFO = 0x1001
    const val OP_OPEN_SESSION = 0x1002
    const val OP_CLOSE_SESSION = 0x1003
    const val OP_GET_STORAGE_IDS = 0x1004
    const val OP_GET_STORAGE_INFO = 0x1005
    const val OP_GET_NUM_OBJECTS = 0x1006
    const val OP_GET_OBJECT_HANDLES = 0x1007
    const val OP_GET_OBJECT_INFO = 0x1008
    const val OP_GET_OBJECT = 0x1009
    const val OP_GET_THUMB = 0x100A
    const val OP_DELETE_OBJECT = 0x100B
    const val OP_SET_OBJECT_PROTECTION = 0x1012
    const val OP_GET_DEVICE_PROP_DESC = 0x1014
    const val OP_GET_DEVICE_PROP_VALUE = 0x1015
    const val OP_SET_DEVICE_PROP_VALUE = 0x1016
    const val OP_GET_PARTIAL_OBJECT = 0x101B

    // Nikon vendor operations used by Z-series bodies (verified by the community on Z50II C 1.11
    // and re-checked by our own hardware probe before being trusted).
    const val OP_NIKON_GET_EVENT = 0x90C7
    const val OP_NIKON_LARGE_THUMB = 0x90C4
    const val OP_NIKON_STORAGE_IDS = 0x9209
    const val OP_NIKON_GET_CAMERA_STATUS = 0x9203
    const val OP_NIKON_TRANSFER_LIST_LOCK = 0x9407
    const val OP_NIKON_TRANSFER_LIST = 0x9408
    const val OP_NIKON_PAIRING_MODE = 0x9439
    const val OP_NIKON_GET_PAIRING_CODE = 0x952B
    const val OP_NIKON_COMPLETE_PAIRING = 0x935A

    // Response codes
    const val RESP_OK = 0x2001
    const val RESP_GENERAL_ERROR = 0x2002
    const val RESP_SESSION_NOT_OPEN = 0x2003
    const val RESP_INVALID_TRANSACTION_ID = 0x2004
    const val RESP_OPERATION_NOT_SUPPORTED = 0x2005
    const val RESP_PARAMETER_NOT_SUPPORTED = 0x2006
    const val RESP_INCOMPLETE_TRANSFER = 0x2007
    const val RESP_INVALID_STORAGE_ID = 0x2008
    const val RESP_INVALID_OBJECT_HANDLE = 0x2009
    const val RESP_STORE_NOT_AVAILABLE = 0x2010
    const val RESP_SPECIFICATION_BY_FORMAT_NOT_SUPPORTED = 0x2011
    const val RESP_NO_VALID_OBJECT_INFO = 0x2012
    const val RESP_DEVICE_BUSY = 0x2019
    const val RESP_TRANSACTION_CANCELLED = 0x201B
    const val RESP_INVALID_OBJECT_PROP_FORMAT = 0x201C
    const val RESP_INVALID_PARAMETER = 0x201D
    const val RESP_SESSION_ALREADY_OPEN = 0x201E
    const val RESP_ACCESS_DENIED = 0x200F
    const val RESP_STORE_FULL = 0x200C
    const val RESP_OBJECT_WRITE_PROTECTED = 0x201F

    // Events
    const val EVENT_OBJECT_ADDED = 0x4002
    const val EVENT_OBJECT_REMOVED = 0x4003
    const val EVENT_STORE_ADDED = 0x4004
    const val EVENT_STORE_REMOVED = 0x4005
    const val EVENT_DEVICE_PROP_CHANGED = 0x4006
    const val EVENT_OBJECT_INFO_CHANGED = 0x4007
    const val EVENT_OBJECT_ADDED_IN_SDRAM = 0xC101
    const val EVENT_NIKON_OBJECT_ADDED_VARIANT = 0x400D

    // Object format codes
    const val FORMAT_EXIF_JPEG = 0x3801
    const val FORMAT_TIFF = 0x380D
    const val FORMAT_HEIF = 0x3810
    // Z50II C 1.11 reports NEF as 0xB101 (Nikon raw format code); 0x3811 is kept as a legacy alias.
    const val FORMAT_NEF = 0xB101
    const val FORMAT_NEF_LEGACY = 0x3811
    const val FORMAT_MOV = 0x300D
    const val FORMAT_MOV_LEGACY = 0x300B
    const val FORMAT_MP4 = 0x300C

    fun responseName(code: Int): String = when (code) {
        RESP_OK -> "OK"
        RESP_GENERAL_ERROR -> "GeneralError"
        RESP_SESSION_NOT_OPEN -> "SessionNotOpen"
        RESP_OPERATION_NOT_SUPPORTED -> "OperationNotSupported"
        RESP_INCOMPLETE_TRANSFER -> "IncompleteTransfer"
        RESP_INVALID_OBJECT_HANDLE -> "InvalidObjectHandle"
        RESP_DEVICE_BUSY -> "DeviceBusy"
        RESP_TRANSACTION_CANCELLED -> "TransactionCancelled"
        RESP_INVALID_PARAMETER -> "InvalidParameter"
        RESP_SESSION_ALREADY_OPEN -> "SessionAlreadyOpen"
        RESP_ACCESS_DENIED -> "AccessDenied"
        RESP_STORE_FULL -> "StoreFull"
        RESP_OBJECT_WRITE_PROTECTED -> "ObjectWriteProtected"
        RESP_STORE_NOT_AVAILABLE -> "StoreNotAvailable"
        else -> "0x${code.toString(16)}"
    }

    fun eventName(code: Int): String = when (code) {
        EVENT_OBJECT_ADDED -> "ObjectAdded"
        EVENT_OBJECT_REMOVED -> "ObjectRemoved"
        EVENT_STORE_ADDED -> "StoreAdded"
        EVENT_STORE_REMOVED -> "StoreRemoved"
        EVENT_DEVICE_PROP_CHANGED -> "DevicePropChanged"
        EVENT_OBJECT_INFO_CHANGED -> "ObjectInfoChanged"
        EVENT_OBJECT_ADDED_IN_SDRAM -> "ObjectAddedInSDRAM"
        EVENT_NIKON_OBJECT_ADDED_VARIANT -> "ObjectAddedVariant"
        else -> "0x${code.toString(16)}"
    }
}

class PtpException(val code: Int, message: String? = null) :
    IOException(message ?: "PTP ${Ptp.responseName(code)} (0x${code.toString(16)})")

class PtpIpException(val packetType: Int, val errorCode: Int, message: String) : IOException(message)

data class PtpPacket(val type: Int, val payload: ByteArray)

class LeReader(private val data: ByteArray) {
    var pos: Int = 0
        private set

    val remaining: Int get() = data.size - pos

    private fun need(n: Int) {
        if (n < 0 || pos + n > data.size) {
            throw EOFException("Dataset truncated: need $n at $pos of ${data.size}")
        }
    }

    fun u8(): Int {
        need(1)
        return data[pos++].toInt() and 0xFF
    }

    fun u16(): Int {
        need(2)
        val v = (data[pos].toInt() and 0xFF) or ((data[pos + 1].toInt() and 0xFF) shl 8)
        pos += 2
        return v
    }

    fun u32(): Long {
        need(4)
        val v = (data[pos].toLong() and 0xFF) or
            ((data[pos + 1].toLong() and 0xFF) shl 8) or
            ((data[pos + 2].toLong() and 0xFF) shl 16) or
            ((data[pos + 3].toLong() and 0xFF) shl 24)
        pos += 4
        return v and 0xFFFFFFFFL
    }

    fun i32(): Int = u32().toInt()

    fun u64(): Long {
        val lo = u32()
        val hi = u32()
        return (hi shl 32) or lo
    }

    fun bytes(n: Int): ByteArray {
        need(n)
        val out = data.copyOfRange(pos, pos + n)
        pos += n
        return out
    }

    fun skip(n: Int) {
        need(n)
        pos += n
    }

    /** PTP string: one byte character count (including trailing NUL), then UTF-16LE characters. */
    fun ptpString(): String {
        val count = u8()
        if (count == 0) return ""
        val raw = bytes(count * 2)
        val s = String(raw, StandardCharsets.UTF_16LE)
        return s.trimEnd('\u0000')
    }

    fun u16Array(): List<Int> {
        val count = u32()
        // Never clamp silently: a 128 GB card can return thousands of handles.
        if (count > remaining.toLong() / 2) throw IOException("Bad PTP u16 array count $count (remaining $remaining bytes)")
        return ArrayList<Int>(count.toInt()).apply { repeat(count.toInt()) { add(u16()) } }
    }

    fun u32Array(): List<Long> {
        val count = u32()
        if (count > remaining.toLong() / 4) throw IOException("Bad PTP u32 array count $count (remaining $remaining bytes)")
        return ArrayList<Long>(count.toInt()).apply { repeat(count.toInt()) { add(u32()) } }
    }
}

class LeWriter {
    private val out = ByteArrayOutputStream()

    fun u8(v: Int) = apply { out.write(v and 0xFF) }
    fun u16(v: Int) = apply {
        out.write(v and 0xFF)
        out.write((v ushr 8) and 0xFF)
    }

    fun u32(v: Long) = apply {
        out.write((v and 0xFF).toInt())
        out.write(((v ushr 8) and 0xFF).toInt())
        out.write(((v ushr 16) and 0xFF).toInt())
        out.write(((v ushr 24) and 0xFF).toInt())
    }

    fun u32(v: Int) = this.u32(v.toLong() and 0xFFFFFFFFL)

    fun u64(v: Long) = apply {
        u32(v and 0xFFFFFFFFL)
        u32((v ushr 32) and 0xFFFFFFFFL)
    }

    fun write(bytes: ByteArray) = apply { out.write(bytes) }

    fun ptpString(value: String) = apply {
        val chars = value.codePoints().toArray()
        val maxChars = 254
        val used = chars.take(maxChars).filter { it != 0 }.toIntArray()
        if (used.isEmpty()) {
            u8(0)
        } else {
            u8(used.size + 1)
            for (cp in used) {
                val s = String(Character.toChars(cp))
                val b = s.toByteArray(StandardCharsets.UTF_16LE)
                out.write(b)
            }
            out.write(0)
            out.write(0)
        }
    }

    fun toByteArray(): ByteArray = out.toByteArray()
}

object PtpPackets {
    fun read(input: InputStream): PtpPacket {
        val header = ByteArray(8)
        readFully(input, header, 0, 8)
        val length = LeReader(header).u32()
        val type = LeReader(header.copyOfRange(4, 8)).u32().toInt()
        if (length < 8 || length > 128L * 1024 * 1024) {
            throw IOException("Invalid PTP/IP packet length: $length")
        }
        val payload = ByteArray((length - 8).toInt())
        readFully(input, payload, 0, payload.size)
        return PtpPacket(type, payload)
    }

    fun write(out: OutputStream, type: Int, payload: ByteArray) {
        val header = LeWriter().u32(8L + payload.size).u32(type).toByteArray()
        out.write(header)
        if (payload.isNotEmpty()) out.write(payload)
        out.flush()
    }

    fun readFully(input: InputStream, buf: ByteArray, off: Int, len: Int) {
        var left = len
        var at = off
        while (left > 0) {
            val n = input.read(buf, at, left)
            if (n < 0) throw EOFException("Socket closed by camera")
            at += n
            left -= n
        }
    }

    fun readFully(input: InputStream, len: Int): ByteArray {
        val buf = ByteArray(len)
        readFully(input, buf, 0, len)
        return buf
    }
}

data class PtpDeviceInfo(
    val standardVersion: Int,
    val vendorExtensionId: Long,
    val vendorExtensionVersion: Int,
    val vendorExtensionDesc: String,
    val functionalMode: Int,
    val operationsSupported: Set<Int>,
    val eventsSupported: Set<Int>,
    val devicePropertiesSupported: Set<Int>,
    val captureFormats: List<Int>,
    val imageFormats: List<Int>,
    val manufacturer: String,
    val model: String,
    val deviceVersion: String,
    val serialNumber: String,
) {
    fun supportsOperation(op: Int): Boolean = op in operationsSupported
    fun supportsEvent(event: Int): Boolean = event in eventsSupported
}

data class PtpStorageInfo(
    val id: Long = 0,
    val storageType: Int = 0,
    val filesystemType: Int = 0,
    val accessCapability: Int = 0,
    val maxCapacity: Long = 0,
    val freeSpace: Long = 0,
    val freeSpaceInImages: Long = 0,
    val description: String = "",
    val volumeLabel: String = "",
) {
    val isSdram: Boolean
        get() = description.contains("SDRAM", ignoreCase = true) ||
            volumeLabel.contains("SDRAM", ignoreCase = true) ||
            id == 0xFFFFFFFFL

    val isUsableCard: Boolean
        get() = !isSdram && (maxCapacity > 0 || freeSpace > 0)
}

data class PtpObjectInfo(
    val handle: Int,
    val storageId: Long = 0,
    val format: Int = 0,
    val protectionStatus: Int = 0,
    val compressedSize: Long = 0,
    val thumbFormat: Int = 0,
    val thumbCompressedSize: Long = 0,
    val thumbPixWidth: Long = 0,
    val thumbPixHeight: Long = 0,
    val imagePixWidth: Long = 0,
    val imagePixHeight: Long = 0,
    val parentObject: Long = 0,
    val associationType: Int = 0,
    val associationDesc: Long = 0,
    val sequenceNumber: Long = 0,
    val filename: String = "",
    val captureDate: String = "",
    val modificationDate: String = "",
    val keywords: String = "",
) {
    val isFolder: Boolean get() = associationType == 0x0001 || format == 0x3001
    val isProtected: Boolean get() = protectionStatus != 0
    val extension: String get() = filename.substringAfterLast('.', "").uppercase()
}

data class PtpEvent(val code: Int, val transactionId: Long = 0, val params: List<Long> = emptyList())

object PtpDatasets {
    private val DATE_RE = Regex("^(\\d{4})(\\d{2})(\\d{2})T(\\d{2})(\\d{2})(\\d{2})(?:\\.(\\d+))?")
    private val FORMATS = listOf(
        "yyyyMMdd'T'HHmmss.SSS", "yyyyMMdd'T'HHmmss",
        "yyyyMMdd'T'HHmmss.S", "yyyy-MM-dd'T'HH:mm:ss",
    )

    /**
     * Decodes the payload of Nikon's GetPtpipPairingCode (0x952B): 16-byte header,
     * u32 digit count, then single-byte digits (e.g. 1,4,7,2 -> "1472").
     */
    fun parsePairingCode(data: ByteArray): String {
        if (data.size < 24) return ""
        val count = (data[16].toInt() and 0xFF) or ((data[17].toInt() and 0xFF) shl 8)
        if (count !in 1..8) return ""
        val start = 20
        if (data.size < start + count) return ""
        val digits = (0 until count).map { data[start + it].toInt() and 0xFF }
        if (digits.any { it !in 0..9 }) return ""
        return digits.joinToString("")
    }

    fun parseDeviceInfo(data: ByteArray): PtpDeviceInfo {
        val r = LeReader(data)
        val std = r.u16()
        val vendorId = r.u32()
        val vendorVersion = r.u16()
        val vendorDesc = r.ptpString()
        val functionalMode = r.u16()
        val ops = r.u16Array().toSet()
        val events = r.u16Array().toSet()
        val props = r.u16Array().toSet()
        val capture = r.u16Array()
        val formats = r.u16Array()
        val manufacturer = r.ptpString()
        val model = r.ptpString()
        val version = r.ptpString()
        val serial = r.ptpString()
        return PtpDeviceInfo(
            std, vendorId, vendorVersion, vendorDesc, functionalMode, ops, events, props,
            capture, formats, manufacturer, model, version, serial,
        )
    }

    fun parseStorageIds(data: ByteArray): List<Long> = LeReader(data).u32Array()

    fun parseStorageInfo(id: Long, data: ByteArray): PtpStorageInfo {
        val r = LeReader(data)
        val type = r.u16()
        val fs = r.u16()
        val access = r.u16()
        val max = r.u64()
        val free = r.u64()
        val freeImages = r.u32()
        val desc = r.ptpString()
        val label = runCatching { r.ptpString() }.getOrDefault("")
        return PtpStorageInfo(id, type, fs, access, max, free, freeImages, desc, label)
    }

    fun parseObjectHandles(data: ByteArray): List<Int> =
        LeReader(data).u32Array().map { it.toInt() }

    fun parseObjectInfo(handle: Int, storageId: Long, data: ByteArray): PtpObjectInfo {
        val r = LeReader(data)
        val sid = r.u32()
        val format = r.u16()
        val protection = r.u16()
        val compressed = r.u32()
        val thumbFormat = r.u16()
        val thumbSize = r.u32()
        val thumbW = r.u32()
        val thumbH = r.u32()
        val imgW = r.u32()
        val imgH = r.u32()
        val bitDepth = r.u32() // PTP ObjectInfo has ImageBitDepth before ParentObject
        val parent = r.u32()
        val assocType = r.u16()
        val assocDesc = r.u32()
        val sequence = r.u32()
        val filename = r.ptpString()
        val capture = runCatching { r.ptpString() }.getOrDefault("")
        val modified = runCatching { r.ptpString() }.getOrDefault("")
        val keywords = runCatching { r.ptpString() }.getOrDefault("")
        return PtpObjectInfo(
            handle = handle,
            storageId = sid,
            format = format,
            protectionStatus = protection,
            compressedSize = compressed,
            thumbFormat = thumbFormat,
            thumbCompressedSize = thumbSize,
            thumbPixWidth = thumbW,
            thumbPixHeight = thumbH,
            imagePixWidth = imgW,
            imagePixHeight = imgH,
            parentObject = parent,
            associationType = assocType,
            associationDesc = assocDesc,
            sequenceNumber = sequence,
            filename = filename,
            captureDate = capture,
            modificationDate = modified,
            keywords = keywords,
        )
    }

    fun parseEvent(payload: ByteArray): PtpEvent {
        if (payload.size < 6) return PtpEvent(0)
        val r = LeReader(payload)
        val code = r.u16()
        val tx = r.u32()
        val params = ArrayList<Long>()
        while (r.remaining >= 4) params += r.u32()
        return PtpEvent(code, tx, params)
    }

    /** Parses Nikon's 0x90C7 queue: u16 count followed by (u16 code, u32 param) records. */
    fun parseNikonEvents(data: ByteArray): List<PtpEvent> {
        if (data.size < 2) return emptyList()
        val r = LeReader(data)
        val count = r.u16().coerceAtMost(128)
        val out = ArrayList<PtpEvent>(count)
        repeat(count) {
            if (r.remaining < 6) return out
            val code = r.u16()
            val param = r.u32()
            out += PtpEvent(code, 0, listOf(param))
        }
        return out
    }

    fun parseCaptureTimeMs(captureDate: String): Long? {
        if (captureDate.isBlank()) return null
        val m = DATE_RE.find(captureDate.trim()) ?: return null
        return try {
            val frac = (m.groupValues[7].ifBlank { "0" }).padEnd(3, '0').take(3).toInt()
            val dt = LocalDateTime.of(
                m.groupValues[1].toInt(), m.groupValues[2].toInt(), m.groupValues[3].toInt(),
                m.groupValues[4].toInt(), m.groupValues[5].toInt(), m.groupValues[6].toInt(),
                frac * 1_000_000,
            )
            dt.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        } catch (_: Exception) {
            null
        }
    }

    fun parseDateTimeOrNull(value: String): Long? {
        for (p in FORMATS) {
            try {
                val dt = LocalDateTime.parse(value, DateTimeFormatter.ofPattern(p))
                return dt.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
            } catch (_: Exception) {
            }
        }
        return parseCaptureTimeMs(value)
    }
}