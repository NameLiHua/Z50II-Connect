package com.z50iiconnect.app.data

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase

@Database(
    entities = [
        CameraEntity::class,
        CameraObjectEntity::class,
        LockedBaselineEntity::class,
        LockedCardStateEntity::class,
        ImportLedgerEntity::class,
        TransferTaskEntity::class,
        LiveSeenEntity::class,
    ],
    version = 2,
    exportSchema = false,
)
abstract class AppDatabase : RoomDatabase() {
    abstract fun cameraDao(): CameraDao
    abstract fun objectDao(): CameraObjectDao
    abstract fun lockedDao(): LockedDao
    abstract fun ledgerDao(): LedgerDao
    abstract fun transferDao(): TransferDao
    abstract fun liveSeenDao(): LiveSeenDao

    companion object {
        @Volatile
        private var instance: AppDatabase? = null

        fun get(context: Context): AppDatabase = instance ?: synchronized(this) {
            instance ?: Room.databaseBuilder(
                context.applicationContext,
                AppDatabase::class.java,
                "z50ii-connect.db",
            ).addMigrations(MIGRATION_1_2)
                .fallbackToDestructiveMigration()
                .build().also { instance = it }
        }

        /** v2: per-task "delete from camera after verified transfer" intent and result. */
        private val MIGRATION_1_2 = object : Migration(1, 2) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL("ALTER TABLE transfer_tasks ADD COLUMN deleteAfterTransfer INTEGER NOT NULL DEFAULT 0")
                db.execSQL("ALTER TABLE transfer_tasks ADD COLUMN deleteDone INTEGER NOT NULL DEFAULT 0")
                db.execSQL("ALTER TABLE transfer_tasks ADD COLUMN deleteError TEXT")
            }
        }
    }
}