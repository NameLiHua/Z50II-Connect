package com.z50iiconnect.app.data

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import kotlinx.coroutines.flow.Flow

data class HandleRef(val storageId: Long, val handle: Int)

data class IndexCounts(val total: Int = 0, val loaded: Int = 0, val protected: Int = 0, val imported: Int = 0)

@Dao
interface CameraDao {
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(camera: CameraEntity)

    @Query("SELECT * FROM cameras WHERE cameraKey = :key")
    suspend fun get(key: String): CameraEntity?

    @Query("SELECT * FROM cameras ORDER BY lastConnectedAt DESC LIMIT 1")
    suspend fun latest(): CameraEntity?

    @Query("SELECT * FROM cameras ORDER BY lastConnectedAt DESC LIMIT 1")
    fun observeLatest(): Flow<CameraEntity?>
}

@Dao
interface CameraObjectDao {
    @Query("SELECT * FROM camera_objects WHERE cameraKey = :cameraKey ORDER BY handle DESC")
    fun observeAll(cameraKey: String): Flow<List<CameraObjectEntity>>

    @Query("SELECT * FROM camera_objects WHERE cameraKey = :cameraKey AND protection != 0 ORDER BY handle DESC")
    fun observeProtected(cameraKey: String): Flow<List<CameraObjectEntity>>

    @Query("SELECT * FROM camera_objects WHERE cameraKey = :cameraKey ORDER BY handle DESC")
    suspend fun getAll(cameraKey: String): List<CameraObjectEntity>

    @Query("SELECT * FROM camera_objects WHERE cameraKey = :cameraKey AND protection != 0 ORDER BY handle DESC")
    suspend fun getProtected(cameraKey: String): List<CameraObjectEntity>

    @Query("SELECT handle FROM camera_objects WHERE cameraKey = :cameraKey AND storageId = :storageId")
    suspend fun getHandles(cameraKey: String, storageId: Long): List<Int>

    @Query("SELECT COUNT(*) FROM camera_objects WHERE cameraKey = :cameraKey AND infoLoaded = 1")
    suspend fun countLoaded(cameraKey: String): Int

    @Query("SELECT storageId, handle FROM camera_objects WHERE cameraKey = :cameraKey AND infoLoaded = 0 ORDER BY handle DESC")
    suspend fun getUnloadedRefs(cameraKey: String): List<HandleRef>

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertSkeletons(items: List<CameraObjectEntity>)

    @Query("DELETE FROM camera_objects WHERE cameraKey = :cameraKey AND storageId = :storageId AND handle IN (:handles)")
    suspend fun deleteHandles(cameraKey: String, storageId: Long, handles: List<Int>)

    @Query("DELETE FROM camera_objects WHERE cameraKey = :cameraKey AND storageId = :storageId")
    suspend fun deleteCard(cameraKey: String, storageId: Long)

    @Query(
        "UPDATE camera_objects SET filename = :filename, ext = :ext, format = :format, kind = :kind, " +
            "size = :size, width = :width, height = :height, protection = :protection, " +
            "captureTimeMs = :captureTimeMs, captureDate = :captureDate, thumbSize = :thumbSize, " +
            "fingerprint = :fingerprint, infoLoaded = 1, updatedAt = :now " +
            "WHERE cameraKey = :cameraKey AND storageId = :storageId AND handle = :handle",
    )
    suspend fun updateInfo(
        cameraKey: String,
        storageId: Long,
        handle: Int,
        filename: String,
        ext: String,
        format: Int,
        kind: String,
        size: Long,
        width: Int,
        height: Int,
        protection: Int,
        captureTimeMs: Long?,
        captureDate: String,
        thumbSize: Long,
        fingerprint: String,
        now: Long,
    )

    @Query("UPDATE camera_objects SET protection = :protection, updatedAt = :now WHERE cameraKey = :cameraKey AND storageId = :storageId AND handle = :handle")
    suspend fun updateProtection(cameraKey: String, storageId: Long, handle: Int, protection: Int, now: Long)

    @Query("UPDATE camera_objects SET imported = 1, importedSha256 = :sha256, updatedAt = :now WHERE cameraKey = :cameraKey AND fingerprint = :fingerprint")
    suspend fun markImported(cameraKey: String, fingerprint: String, sha256: String, now: Long)

    @Query("SELECT * FROM camera_objects WHERE cameraKey = :cameraKey AND storageId = :storageId AND handle = :handle LIMIT 1")
    suspend fun find(cameraKey: String, storageId: Long, handle: Int): CameraObjectEntity?

    @Query("SELECT * FROM camera_objects WHERE cameraKey = :cameraKey AND handle = :handle")
    suspend fun findByHandle(cameraKey: String, handle: Int): List<CameraObjectEntity>

    @Query(
        "SELECT (SELECT COUNT(*) FROM camera_objects WHERE cameraKey = :cameraKey) AS total, " +
            "(SELECT COUNT(*) FROM camera_objects WHERE cameraKey = :cameraKey AND infoLoaded = 1) AS loaded, " +
            "(SELECT COUNT(*) FROM camera_objects WHERE cameraKey = :cameraKey AND protection != 0) AS protected, " +
            "(SELECT COUNT(*) FROM camera_objects WHERE cameraKey = :cameraKey AND imported = 1) AS imported",
    )
    fun observeCounts(cameraKey: String): Flow<IndexCounts>

    @Query("SELECT * FROM camera_objects WHERE cameraKey = :cameraKey AND fingerprint = :fingerprint LIMIT 1")
    suspend fun findByFingerprint(cameraKey: String, fingerprint: String): CameraObjectEntity?
}

@Dao
interface LockedDao {
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertBaseline(items: List<LockedBaselineEntity>)

    @Query("SELECT fingerprint FROM locked_baseline WHERE cameraKey = :cameraKey AND cardKey = :cardKey")
    suspend fun getBaseline(cameraKey: String, cardKey: String): List<String>

    @Query("SELECT COUNT(*) FROM locked_baseline WHERE cameraKey = :cameraKey AND cardKey = :cardKey")
    suspend fun baselineCount(cameraKey: String, cardKey: String): Int

    @Query("SELECT COUNT(*) FROM locked_baseline WHERE cameraKey = :cameraKey")
    fun observeBaselineCount(cameraKey: String): Flow<Int>

    @Query("DELETE FROM locked_baseline WHERE cameraKey = :cameraKey")
    suspend fun clearBaseline(cameraKey: String)

    @Query("DELETE FROM locked_baseline WHERE cameraKey = :cameraKey AND cardKey = :cardKey")
    suspend fun clearBaselineForCard(cameraKey: String, cardKey: String)

    @Query("SELECT * FROM locked_card_state WHERE cameraKey = :cameraKey AND cardKey = :cardKey")
    suspend fun getState(cameraKey: String, cardKey: String): LockedCardStateEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun putState(state: LockedCardStateEntity)

    @Query("SELECT * FROM locked_card_state WHERE cameraKey = :cameraKey")
    suspend fun getStates(cameraKey: String): List<LockedCardStateEntity>

    @Query("DELETE FROM locked_card_state WHERE cameraKey = :cameraKey")
    suspend fun clearStates(cameraKey: String)

    @Query("SELECT * FROM locked_card_state WHERE cameraKey = :cameraKey")
    fun observeStates(cameraKey: String): Flow<List<LockedCardStateEntity>>
}

@Dao
interface LedgerDao {
    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(entry: ImportLedgerEntity)

    @Query("SELECT fingerprint FROM import_ledger WHERE cameraKey = :cameraKey")
    suspend fun fingerprints(cameraKey: String): List<String>

    @Query("SELECT fingerprint FROM import_ledger WHERE cameraKey = :cameraKey")
    fun observeFingerprints(cameraKey: String): Flow<List<String>>

    @Query("SELECT * FROM import_ledger WHERE cameraKey = :cameraKey AND fingerprint = :fingerprint LIMIT 1")
    suspend fun find(cameraKey: String, fingerprint: String): ImportLedgerEntity?

    @Query("SELECT COUNT(*) FROM import_ledger WHERE cameraKey = :cameraKey")
    suspend fun count(cameraKey: String): Int
}

@Dao
interface TransferDao {
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insert(task: TransferTaskEntity): Long

    @Query("SELECT * FROM transfer_tasks WHERE id = :id")
    suspend fun get(id: Long): TransferTaskEntity?

    @Query("SELECT * FROM transfer_tasks WHERE status IN ('QUEUED','PARTIAL','WAITING_RETRY','VERIFYING') ORDER BY priority DESC, id ASC")
    suspend fun getRunnable(): List<TransferTaskEntity>

    @Query("SELECT * FROM transfer_tasks ORDER BY updatedAt DESC LIMIT 120")
    fun observeRecent(): Flow<List<TransferTaskEntity>>

    @Query("SELECT * FROM transfer_tasks WHERE mode = :mode ORDER BY id DESC LIMIT 60")
    fun observeByMode(mode: String): Flow<List<TransferTaskEntity>>

    @Query(
        "SELECT * FROM transfer_tasks WHERE cameraKey = :cameraKey AND storageId = :storageId AND handle = :handle " +
            "AND totalBytes = :totalBytes AND status IN ('QUEUED','PARTIAL','WAITING_RETRY','VERIFYING','COMPLETED') LIMIT 1",
    )
    suspend fun findActiveOrCompleted(cameraKey: String, storageId: Long, handle: Int, totalBytes: Long): TransferTaskEntity?

    @Query("UPDATE transfer_tasks SET status = :status, committedOffset = :offset, chunkBytes = :chunkBytes, attempts = :attempts, error = :error, updatedAt = :now WHERE id = :id")
    suspend fun updateProgress(id: Long, status: String, offset: Long, chunkBytes: Int, attempts: Int, error: String?, now: Long)

    @Query("UPDATE transfer_tasks SET status = :status, error = :error, updatedAt = :now WHERE id = :id")
    suspend fun updateStatus(id: Long, status: String, error: String?, now: Long)

    @Query("UPDATE transfer_tasks SET status = :status, committedOffset = :offset, error = :error, updatedAt = :now WHERE id = :id")
    suspend fun updateStatusWithOffset(id: Long, status: String, offset: Long, error: String?, now: Long)

    @Query("UPDATE transfer_tasks SET status = 'QUEUED', attempts = 0, error = NULL, updatedAt = :now WHERE id = :id")
    suspend fun requeue(id: Long, now: Long)

    @Query("UPDATE transfer_tasks SET status = 'COMPLETED', committedOffset = totalBytes, mediaUri = :mediaUri, error = NULL, updatedAt = :now WHERE id = :id")
    suspend fun markCompleted(id: Long, mediaUri: String?, now: Long)

    @Query("UPDATE transfer_tasks SET deleteDone = :done, deleteError = :error, updatedAt = :now WHERE id = :id")
    suspend fun updateDeleteResult(id: Long, done: Boolean, error: String?, now: Long)

    @Query("SELECT * FROM transfer_tasks WHERE status = 'COMPLETED' AND deleteAfterTransfer = 1 AND deleteDone = 0 AND deleteError IS NULL")
    suspend fun getPendingCameraDeletes(): List<TransferTaskEntity>

    @Query("UPDATE transfer_tasks SET status = 'CANCELLED', updatedAt = :now WHERE id = :id")
    suspend fun cancel(id: Long, now: Long)

    @Query("DELETE FROM transfer_tasks WHERE status = 'CANCELLED'")
    suspend fun deleteCancelled()

    @Query("SELECT COUNT(*) FROM transfer_tasks WHERE status IN ('QUEUED','PARTIAL','WAITING_RETRY','VERIFYING')")
    suspend fun countPending(): Int

    @Query("SELECT remoteFingerprint FROM transfer_tasks WHERE cameraKey = :cameraKey AND status IN ('QUEUED','PARTIAL','WAITING_RETRY','VERIFYING','COMPLETED')")
    suspend fun activeOrDoneFingerprints(cameraKey: String): List<String>

    @Query("SELECT COUNT(*) FROM transfer_tasks WHERE status = 'FAILED'")
    suspend fun countFailed(): Int

    @Query("UPDATE transfer_tasks SET status = 'QUEUED', error = NULL, updatedAt = :now WHERE status IN ('WAITING_RETRY','VERIFYING')")
    suspend fun resetInterruptedToQueued(now: Long)

    @Query("SELECT * FROM transfer_tasks WHERE status = 'FAILED' ORDER BY updatedAt DESC LIMIT 30")
    fun observeFailed(): Flow<List<TransferTaskEntity>>
}

@Dao
interface LiveSeenDao {
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insertAll(items: List<LiveSeenEntity>)

    @Query("SELECT handle FROM live_seen WHERE cameraKey = :cameraKey AND storageId = :storageId")
    suspend fun handles(cameraKey: String, storageId: Long): List<Int>

    @Query("DELETE FROM live_seen WHERE cameraKey = :cameraKey")
    suspend fun clear(cameraKey: String)
}