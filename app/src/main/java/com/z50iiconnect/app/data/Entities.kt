package com.z50iiconnect.app.data

import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey
import com.z50iiconnect.ptp.logic.LogicalFingerprint
import com.z50iiconnect.ptp.logic.MediaKinds
import com.z50iiconnect.ptp.logic.ObjectKind
import com.z50iiconnect.ptp.logic.ObjectMeta

@Entity(tableName = "cameras")
data class CameraEntity(
    @PrimaryKey val cameraKey: String,
    val name: String,
    val lastHost: String = "",
    val lastPort: Int = 15740,
    val lastTopology: String = "",
    val lastConnectedAt: Long = 0,
)

object ObjectKeys {
    const val MODE_BROWSE = "BROWSE"
    const val MODE_VIDEO = "VIDEO"
    const val MODE_LOCKED = "LOCKED"
    const val MODE_LIVE = "LIVE"
}

@Entity(
    tableName = "camera_objects",
    primaryKeys = ["cameraKey", "storageId", "handle"],
    indices = [
        Index(value = ["cameraKey"]),
        Index(value = ["cameraKey", "protection"]),
        Index(value = ["cameraKey", "infoLoaded"]),
        Index(value = ["cameraKey", "fingerprint"]),
    ],
)
data class CameraObjectEntity(
    val cameraKey: String,
    val storageId: Long,
    val handle: Int,
    val filename: String = "",
    val ext: String = "",
    val format: Int = 0,
    val kind: String = ObjectKind.OTHER.name,
    val size: Long = 0,
    val width: Int = 0,
    val height: Int = 0,
    val protection: Int = 0,
    val captureTimeMs: Long? = null,
    val captureDate: String = "",
    val thumbSize: Long = 0,
    val infoLoaded: Boolean = false,
    val fingerprint: String = "",
    val imported: Boolean = false,
    val importedSha256: String? = null,
    val updatedAt: Long = 0,
) {
    val kindEnum: ObjectKind get() = runCatching { ObjectKind.valueOf(kind) }.getOrDefault(ObjectKind.OTHER)
    val isProtected: Boolean get() = protection != 0
    val isVideo: Boolean get() = kindEnum == ObjectKind.VIDEO
    val key: String get() = "$cameraKey:$storageId:$handle"

    fun toMeta(): ObjectMeta = ObjectMeta(
        storageId = storageId,
        handle = handle,
        filename = filename,
        formatCode = format,
        size = size,
        protection = protection,
    )
}

@Entity(
    tableName = "locked_baseline",
    primaryKeys = ["cameraKey", "cardKey", "fingerprint"],
)
data class LockedBaselineEntity(
    val cameraKey: String,
    val cardKey: String,
    val fingerprint: String,
    val createdAt: Long,
)

@Entity(tableName = "locked_card_state", primaryKeys = ["cameraKey", "cardKey"])
data class LockedCardStateEntity(
    val cameraKey: String,
    val cardKey: String,
    val initialized: Boolean,
    val updatedAt: Long,
)

@Entity(
    tableName = "import_ledger",
    primaryKeys = ["cameraKey", "fingerprint"],
    indices = [Index(value = ["cameraKey", "sha256"])],
)
data class ImportLedgerEntity(
    val cameraKey: String,
    val fingerprint: String,
    val sha256: String,
    val filename: String,
    val size: Long,
    val mediaUri: String?,
    val importedAt: Long,
)

object TaskStatus {
    const val QUEUED = "QUEUED"
    const val PARTIAL = "PARTIAL"
    const val WAITING_RETRY = "WAITING_RETRY"
    const val VERIFYING = "VERIFYING"
    const val FAILED = "FAILED"
    const val COMPLETED = "COMPLETED"
    const val CANCELLED = "CANCELLED"
    val RUNNABLE = setOf(QUEUED, PARTIAL, WAITING_RETRY, VERIFYING)
    val IN_PROGRESS = setOf(QUEUED, PARTIAL, WAITING_RETRY, VERIFYING)
}

@Entity(
    tableName = "transfer_tasks",
    indices = [
        Index(value = ["status"]),
        Index(value = ["cameraKey", "storageId", "handle", "totalBytes"]),
    ],
)
data class TransferTaskEntity(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val cameraKey: String,
    val storageId: Long,
    val handle: Int,
    val filename: String,
    val ext: String,
    val kind: String,
    val format: Int,
    val totalBytes: Long,
    val committedOffset: Long = 0,
    val chunkBytes: Int = 1 shl 20,
    val status: String = TaskStatus.QUEUED,
    val attempts: Int = 0,
    val error: String? = null,
    val remoteFingerprint: String,
    val priority: Int = 0,
    val mode: String = ObjectKeys.MODE_BROWSE,
    val mediaUri: String? = null,
    val deleteAfterTransfer: Boolean = false,
    val deleteDone: Boolean = false,
    val deleteError: String? = null,
    val createdAt: Long,
    val updatedAt: Long,
) {
    val progress: Float
        get() = if (totalBytes <= 0) 0f else (committedOffset.toFloat() / totalBytes.toFloat()).coerceIn(0f, 1f)
    val isFinished: Boolean get() = status == TaskStatus.COMPLETED || status == TaskStatus.CANCELLED
}

@Entity(
    tableName = "live_seen",
    primaryKeys = ["cameraKey", "storageId", "handle"],
)
data class LiveSeenEntity(
    val cameraKey: String,
    val storageId: Long,
    val handle: Int,
    val seenAt: Long,
)

fun CameraObjectEntity.withProtection(value: Int): CameraObjectEntity = copy(protection = value)

fun filterFormatAccepts(formatName: String, kind: ObjectKind, ext: String): Boolean =
    com.z50iiconnect.ptp.logic.TransferFormat.fromName(formatName).acceptsManual(kind, ext)

fun makeSkeleton(cameraKey: String, storageId: Long, handle: Int, now: Long): CameraObjectEntity =
    CameraObjectEntity(
        cameraKey = cameraKey,
        storageId = storageId,
        handle = handle,
        infoLoaded = false,
        updatedAt = now,
    )

@Suppress("unused")
fun skeletonFingerprintPlaceholder(filename: String, size: Long): String = LogicalFingerprint.of(filename, size)

@Suppress("unused")
fun extOf(filename: String, format: Int): String = MediaKinds.extensionOf(filename, format)