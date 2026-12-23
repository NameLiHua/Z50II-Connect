package com.z50iiconnect.ptp.logic

import com.z50iiconnect.ptp.Ptp
import java.io.File
import java.io.RandomAccessFile
import java.security.MessageDigest

enum class ObjectKind { IMAGE, VIDEO, OTHER }

/** File-type rules shared by the indexer, filters, live capture and media publishing. */
object MediaKinds {
    private val JPEG_EXTS = setOf("JPG", "JPEG")
    private val HEIF_EXTS = setOf("HEIF", "HIF", "HEIC")
    private val RAW_EXTS = setOf("NEF", "NRW", "DNG")
    private val TIF_EXTS = setOf("TIF", "TIFF")
    private val VIDEO_EXTS = setOf("MOV", "MP4", "M4V", "AVI", "MKV")

    fun extensionOf(filename: String, formatCode: Int): String {
        val fromName = filename.substringAfterLast('.', "").uppercase()
        if (fromName.isNotBlank() && fromName.length <= 5) return fromName
        return when (formatCode) {
            Ptp.FORMAT_EXIF_JPEG -> "JPG"
            Ptp.FORMAT_NEF, Ptp.FORMAT_NEF_LEGACY -> "NEF"
            Ptp.FORMAT_HEIF -> "HEIF"
            Ptp.FORMAT_MOV, Ptp.FORMAT_MOV_LEGACY -> "MOV"
            Ptp.FORMAT_MP4 -> "MP4"
            Ptp.FORMAT_TIFF -> "TIF"
            else -> "BIN"
        }
    }

    fun kindOf(ext: String, formatCode: Int = 0): ObjectKind {
        val e = ext.uppercase()
        if (e in VIDEO_EXTS) return ObjectKind.VIDEO
        if (e in JPEG_EXTS || e in HEIF_EXTS || e in RAW_EXTS || e in TIF_EXTS) return ObjectKind.IMAGE
        return when (formatCode) {
            Ptp.FORMAT_MOV, Ptp.FORMAT_MOV_LEGACY, Ptp.FORMAT_MP4 -> ObjectKind.VIDEO
            Ptp.FORMAT_EXIF_JPEG, Ptp.FORMAT_NEF, Ptp.FORMAT_NEF_LEGACY, Ptp.FORMAT_HEIF, Ptp.FORMAT_TIFF -> ObjectKind.IMAGE
            else -> ObjectKind.OTHER
        }
    }

    fun isRaw(ext: String): Boolean = ext.uppercase() in RAW_EXTS
    fun isHeif(ext: String): Boolean = ext.uppercase() in HEIF_EXTS
    fun isJpeg(ext: String): Boolean = ext.uppercase() in JPEG_EXTS
    fun isVideo(ext: String): Boolean = ext.uppercase() in VIDEO_EXTS

    fun mimeType(ext: String): String = when (ext.uppercase()) {
        "JPG", "JPEG" -> "image/jpeg"
        "HEIF", "HIF", "HEIC" -> "image/heif"
        "NEF", "NRW", "DNG" -> "image/x-nikon-nef"
        "TIF", "TIFF" -> "image/tiff"
        "MOV" -> "video/quicktime"
        "MP4", "M4V" -> "video/mp4"
        "AVI" -> "video/x-msvideo"
        "MKV" -> "video/x-matroska"
        else -> "application/octet-stream"
    }

    fun mediaStoreCollection(ext: String): MediaCollection = when (kindOf(ext)) {
        ObjectKind.VIDEO -> MediaCollection.VIDEO
        ObjectKind.IMAGE -> if (isRaw(ext) || ext.equals("TIF", true) || ext.equals("TIFF", true)) {
            MediaCollection.DOWNLOADS
        } else {
            MediaCollection.IMAGES
        }
        ObjectKind.OTHER -> MediaCollection.DOWNLOADS
    }

    fun relativeDir(ext: String): String = when (kindOf(ext)) {
        ObjectKind.VIDEO -> "Movies/Z50II Connect"
        ObjectKind.IMAGE -> if (isRaw(ext) || ext.equals("TIF", true) || ext.equals("TIFF", true)) {
            "Download/Z50II Connect/RAW"
        } else {
            "Pictures/Z50II Connect"
        }
        ObjectKind.OTHER -> "Download/Z50II Connect"
    }
}

enum class MediaCollection { IMAGES, VIDEO, DOWNLOADS }

enum class TransferFormat(val label: String) {
    ALL("全部静态照片"),
    JPEG("仅 JPEG / HEIF"),
    RAW("仅 RAW (NEF)");

    /** Whether an object kind/extension passes the auto-transfer format filter. */
    fun accepts(kind: ObjectKind, ext: String): Boolean {
        if (kind != ObjectKind.IMAGE) return false
        return when (this) {
            ALL -> true
            JPEG -> MediaKinds.isJpeg(ext) || MediaKinds.isHeif(ext)
            RAW -> MediaKinds.isRaw(ext)
        }
    }

    /** Manual/UI format filter (photos only; videos are handled by the unified browse filters). */
    fun acceptsManual(kind: ObjectKind, ext: String): Boolean {
        return when (kind) {
            ObjectKind.IMAGE -> when (this) {
                ALL -> true
                JPEG -> MediaKinds.isJpeg(ext) || MediaKinds.isHeif(ext)
                RAW -> MediaKinds.isRaw(ext)
            }
            else -> false
        }
    }

    companion object {
        fun fromName(name: String?): TransferFormat = entries.firstOrNull { it.name == name } ?: ALL
    }
}

data class ObjectMeta(
    val storageId: Long,
    val handle: Int,
    val filename: String,
    val formatCode: Int,
    val size: Long,
    val protection: Int,
    val extension: String = MediaKinds.extensionOf(filename, formatCode),
    val kind: ObjectKind = MediaKinds.kindOf(extension, formatCode),
    val fingerprint: String = LogicalFingerprint.of(filename, size),
) {
    val isProtected: Boolean get() = protection != 0
}

object LogicalFingerprint {
    /** Stable identity across handle changes: filename + byte size (PTP ObjectInfo gives both). */
    fun of(filename: String, size: Long): String = Sha256.hex("${filename.trim()}|$size").take(32)
}

object Sha256 {
    fun hex(text: String): String = hex(text.toByteArray(Charsets.UTF_8))

    fun hex(bytes: ByteArray): String = digest(bytes).joinToString("") { "%02x".format(it) }

    fun digest(bytes: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(bytes)

    fun ofFile(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buf = ByteArray(256 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }
}

data class ValidationResult(val exists: Boolean, val sizeOk: Boolean, val headerOk: Boolean, val detail: String) {
    val ok: Boolean get() = exists && sizeOk && headerOk
}

object MediaValidator {
    /**
     * Verifies size and file signature. SHA-256 cannot be compared with the camera because PTP
     * exposes no checksum, so integrity = exact PTP byte count + recognizable container header
     * (+ JPEG EOI marker) and the computed SHA-256 is recorded for later corruption detection.
     */
    fun validate(file: File, ext: String, expectedSize: Long): ValidationResult {
        if (!file.exists()) return ValidationResult(false, false, false, "文件不存在")
        val actual = file.length()
        if (actual != expectedSize) {
            return ValidationResult(true, false, false, "大小不一致：实际 $actual，应为 $expectedSize")
        }
        val header = ByteArray(minOf(32L, actual).toInt())
        RandomAccessFile(file, "r").use { raf ->
            raf.readFully(header)
            val e = ext.uppercase()
            val headerOk = when {
                e == "JPG" || e == "JPEG" -> header.size >= 3 &&
                    (header[0].toInt() and 0xFF) == 0xFF && (header[1].toInt() and 0xFF) == 0xD8 &&
                    (header[2].toInt() and 0xFF) == 0xFF
                e == "NEF" || e == "NRW" -> header.size >= 4 &&
                    ((header[0].toInt() and 0xFF) == 0x49 && (header[1].toInt() and 0xFF) == 0x49 &&
                        header[2].toInt() == 0x2A && header[3].toInt() == 0x00 ||
                        (header[0].toInt() and 0xFF) == 0x4D && (header[1].toInt() and 0xFF) == 0x4D &&
                        header[2].toInt() == 0x00 && header[3].toInt() == 0x2A)
                e == "HEIF" || e == "HIF" || e == "HEIC" -> header.size >= 12 &&
                    String(header, 4, 4, Charsets.US_ASCII) == "ftyp"
                e == "MOV" || e == "MP4" || e == "M4V" -> header.size >= 12 &&
                    String(header, 4, 4, Charsets.US_ASCII) == "ftyp"
                e == "TIF" || e == "TIFF" -> header.size >= 4 &&
                    ((header[0].toInt() and 0xFF) == 0x49 && (header[1].toInt() and 0xFF) == 0x49 &&
                        header[2].toInt() == 0x2A ||
                        (header[0].toInt() and 0xFF) == 0x4D && (header[1].toInt() and 0xFF) == 0x4D)
                else -> true
            }
            if (!headerOk) return ValidationResult(true, true, false, "文件头不符合 $ext 格式，内容可能损坏")
            if (e == "JPG" || e == "JPEG") {
                if (actual >= 2) {
                    raf.seek(actual - 2)
                    val end = ByteArray(2)
                    raf.readFully(end)
                    val eoi = (end[0].toInt() and 0xFF) == 0xFF && (end[1].toInt() and 0xFF) == 0xD9
                    if (!eoi) return ValidationResult(true, true, false, "JPEG 缺少结束标记，文件不完整")
                }
            }
            return ValidationResult(true, true, true, "校验通过")
        }
    }
}

data class LockedPlan(
    val baselineToRecord: List<String>,
    val toTransfer: List<ObjectMeta>,
    val protectedCount: Int,
    val skippedByBaseline: Int,
    val skippedImported: Int,
    val skippedByFormat: Int,
    val baselineApplied: Boolean,
)

/**
 * Decision table for "传输锁定内容" + "是否导入之前锁定的图片".
 *
 * - switch OFF, no baseline yet: record every currently protected fingerprint as baseline, transfer nothing.
 * - switch OFF, baseline exists: transfer only protected items outside that baseline.
 * - switch ON: never apply baseline; transfer all protected items not already in the import ledger.
 * Imported fingerprints always win, so turning the switch back and forth never re-imports a file.
 */
object LockedPlanner {
    fun plan(
        protectedObjects: List<ObjectMeta>,
        existingBaseline: Set<String>,
        baselineInitialized: Boolean,
        importPreviouslyLocked: Boolean,
        importedFingerprints: Set<String>,
        format: TransferFormat,
        includeVideos: Boolean = false,
        alreadyQueuedFingerprints: Set<String> = emptySet(),
    ): LockedPlan {
        if (!importPreviouslyLocked && !baselineInitialized) {
            return LockedPlan(
                baselineToRecord = protectedObjects.map { it.fingerprint }.distinct(),
                toTransfer = emptyList(),
                protectedCount = protectedObjects.size,
                skippedByBaseline = protectedObjects.size,
                skippedImported = 0,
                skippedByFormat = 0,
                baselineApplied = true,
            )
        }
        val baseline = if (!importPreviouslyLocked) existingBaseline else emptySet()
        var skippedFormat = 0
        var skippedBaseline = 0
        var skippedImported = 0
        val out = ArrayList<ObjectMeta>()
        for (obj in protectedObjects) {
            val kindOk = obj.kind == ObjectKind.IMAGE || (includeVideos && obj.kind == ObjectKind.VIDEO)
            if (!kindOk) {
                skippedFormat++
                continue
            }
            // Photo format (JPEG/RAW) only filters still images; once locked videos are enabled
            // they are transferred like photos and never blocked by the photo format preference.
            val formatOk = if (obj.kind == ObjectKind.VIDEO) true else format.accepts(obj.kind, obj.extension)
            if (!formatOk) {
                skippedFormat++
                continue
            }
            if (obj.fingerprint in baseline) {
                skippedBaseline++
                continue
            }
            if (obj.fingerprint in importedFingerprints || obj.fingerprint in alreadyQueuedFingerprints) {
                skippedImported++
                continue
            }
            out += obj
        }
        return LockedPlan(
            baselineToRecord = emptyList(),
            toTransfer = out,
            protectedCount = protectedObjects.size,
            skippedByBaseline = skippedBaseline,
            skippedImported = skippedImported,
            skippedByFormat = skippedFormat,
            baselineApplied = !importPreviouslyLocked,
        )
    }
}

/** Adaptive GetPartialObject chunk sizing, informed by the verified Z50II 1/2/4/8 MiB support. */
class ChunkPolicy(
    private val initialBytes: Int = 1 shl 20,
    private val maxBytes: Int = 4 shl 20,
    private val minBytes: Int = 64 shl 10,
) {
    var currentBytes: Int = initialBytes.coerceIn(minBytes, maxBytes)
        private set
    private var successesInARow = 0

    fun onChunkSuccess() {
        successesInARow++
        if (successesInARow >= 3 && currentBytes < maxBytes) {
            currentBytes = (currentBytes * 2).coerceAtMost(maxBytes)
            successesInARow = 0
        }
    }

    fun onNetworkFailure() {
        successesInARow = 0
        currentBytes = (currentBytes / 2).coerceAtLeast(minBytes)
    }

    fun reset() {
        currentBytes = initialBytes.coerceIn(minBytes, maxBytes)
        successesInARow = 0
    }
}

object RetryPolicy {
    const val MAX_ATTEMPTS = 5
    fun canRetry(attempts: Int): Boolean = attempts < MAX_ATTEMPTS
    fun backoffMs(attempts: Int): Long = when {
        attempts <= 1 -> 1_000L
        attempts == 2 -> 2_000L
        attempts == 3 -> 4_000L
        else -> 8_000L
    }
}