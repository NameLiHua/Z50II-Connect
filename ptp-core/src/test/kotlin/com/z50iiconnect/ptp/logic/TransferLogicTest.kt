package com.z50iiconnect.ptp.logic

import java.io.File
import java.nio.file.Files
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class TransferLogicTest {
    private fun meta(
        handle: Int,
        name: String,
        size: Long = 1_000,
        protected: Boolean = true,
        format: Int = 0,
    ) = ObjectMeta(
        storageId = 1L,
        handle = handle,
        filename = name,
        formatCode = format,
        size = size,
        protection = if (protected) 1 else 0,
    )

    @Test
    fun kindsAndFilters() {
        assertEquals(ObjectKind.IMAGE, MediaKinds.kindOf("JPG"))
        assertEquals(ObjectKind.IMAGE, MediaKinds.kindOf("HEIF"))
        assertEquals(ObjectKind.IMAGE, MediaKinds.kindOf("NEF"))
        assertEquals(ObjectKind.VIDEO, MediaKinds.kindOf("MOV"))
        assertEquals(ObjectKind.VIDEO, MediaKinds.kindOf("MP4"))
        assertEquals("MOV", MediaKinds.extensionOf("clip", 0x300B))
        assertTrue(TransferFormat.JPEG.accepts(ObjectKind.IMAGE, "JPG"))
        assertTrue(TransferFormat.JPEG.accepts(ObjectKind.IMAGE, "HEIF"))
        assertFalse(TransferFormat.JPEG.accepts(ObjectKind.IMAGE, "NEF"))
        assertTrue(TransferFormat.RAW.accepts(ObjectKind.IMAGE, "NEF"))
        assertFalse(TransferFormat.RAW.accepts(ObjectKind.IMAGE, "JPG"))
        assertTrue(TransferFormat.ALL.accepts(ObjectKind.IMAGE, "JPG"))
        // Videos are never auto-transferred by the photo format filter.
        assertFalse(TransferFormat.ALL.accepts(ObjectKind.VIDEO, "MOV"))
        assertEquals("Movies/Z50II Connect", MediaKinds.relativeDir("MOV"))
        assertEquals("Pictures/Z50II Connect", MediaKinds.relativeDir("JPG"))
        assertEquals("Download/Z50II Connect/RAW", MediaKinds.relativeDir("NEF"))
        assertEquals(MediaCollection.VIDEO, MediaKinds.mediaStoreCollection("MOV"))
        assertEquals("video/quicktime", MediaKinds.mimeType("MOV"))
    }

    @Test
    fun fingerprintsIgnoreHandleButDetectRenameOrResize() {
        val a = meta(1, "DSC_0001.JPG", 500)
        val b = meta(99, "DSC_0001.JPG", 500)
        val renamed = meta(1, "DSC_0002.JPG", 500)
        val resized = meta(1, "DSC_0001.JPG", 501)
        assertEquals(a.fingerprint, b.fingerprint)
        assertTrue(a.fingerprint != renamed.fingerprint)
        assertTrue(a.fingerprint != resized.fingerprint)
        assertEquals(32, a.fingerprint.length)
    }

    @Test
    fun lockedPlannerBaselineAndImportModes() {
        val p1 = meta(1, "DSC_0001.JPG", 100)
        val p2 = meta(2, "DSC_0002.NEF", 200)
        val p3 = meta(3, "DSC_0003.MOV", 300)
        val unprotected = meta(4, "DSC_0004.JPG", 400, protected = false)
        val protectedList = listOf(p1, p2, p3)

        // First run with switch OFF: record baseline, transfer nothing.
        val first = LockedPlanner.plan(
            protectedObjects = protectedList,
            existingBaseline = emptySet(),
            baselineInitialized = false,
            importPreviouslyLocked = false,
            importedFingerprints = emptySet(),
            format = TransferFormat.ALL,
        )
        assertEquals(setOf(p1.fingerprint, p2.fingerprint, p3.fingerprint), first.baselineToRecord.toSet())
        assertTrue(first.toTransfer.isEmpty())
        assertTrue(first.baselineApplied)
        assertEquals(unprotected.fingerprint !in first.baselineToRecord, true)

        // Second run with switch OFF: baseline items skipped, only new protected item transferred.
        val p4 = meta(5, "DSC_0005.JPG", 500)
        val second = LockedPlanner.plan(
            protectedObjects = protectedList + p4,
            existingBaseline = first.baselineToRecord.toSet(),
            baselineInitialized = true,
            importPreviouslyLocked = false,
            importedFingerprints = emptySet(),
            format = TransferFormat.ALL,
        )
        assertEquals(listOf(p4), second.toTransfer)
        assertEquals(2, second.skippedByBaseline)
        assertEquals(1, second.skippedByFormat)
        assertTrue(second.baselineToRecord.isEmpty())

        // Switch ON: ignore baseline, transfer everything not imported (photos only by default).
        val imported = setOf(p1.fingerprint)
        val on = LockedPlanner.plan(
            protectedObjects = protectedList + p4,
            existingBaseline = first.baselineToRecord.toSet(),
            baselineInitialized = true,
            importPreviouslyLocked = true,
            importedFingerprints = imported,
            format = TransferFormat.ALL,
        )
        assertEquals(setOf(p2, p4), on.toTransfer.toSet())
        assertEquals(1, on.skippedImported)
        assertEquals(1, on.skippedByFormat) // MOV skipped while includeVideos=false

        // V2.5: include locked videos when format is ALL.
        val onVideo = LockedPlanner.plan(
            protectedObjects = protectedList + p4,
            existingBaseline = emptySet(),
            baselineInitialized = false,
            importPreviouslyLocked = true,
            importedFingerprints = imported,
            format = TransferFormat.ALL,
            includeVideos = true,
        )
        assertEquals(setOf(p2, p3, p4), onVideo.toTransfer.toSet())
        assertTrue(onVideo.baselineToRecord.isEmpty())

        // Locked videos are treated like photos: once includeVideos=true, a photo-only format such as JPEG
        // must not block them; only non-matching still images (NEF) are skipped by format.
        val onJpeg = LockedPlanner.plan(
            protectedObjects = protectedList + p4,
            existingBaseline = emptySet(),
            baselineInitialized = true,
            importPreviouslyLocked = true,
            importedFingerprints = emptySet(),
            format = TransferFormat.JPEG,
            includeVideos = true,
        )
        assertEquals(setOf(p1, p3, p4), onJpeg.toTransfer.toSet())
        assertEquals(1, onJpeg.skippedByFormat)

        // Already queued fingerprint is not queued twice.
        val dedup = LockedPlanner.plan(
            protectedObjects = protectedList,
            existingBaseline = emptySet(),
            baselineInitialized = true,
            importPreviouslyLocked = true,
            importedFingerprints = emptySet(),
            format = TransferFormat.ALL,
            alreadyQueuedFingerprints = setOf(p1.fingerprint),
        )
        assertFalse(dedup.toTransfer.any { it.fingerprint == p1.fingerprint })
        assertTrue(dedup.toTransfer.any { it.fingerprint == p2.fingerprint })
    }

    @Test
    fun chunkPolicyGrowsAndShrinksWithinBounds() {
        val p = ChunkPolicy()
        assertEquals(1 shl 20, p.currentBytes)
        p.onNetworkFailure()
        assertEquals(512 shl 10, p.currentBytes)
        p.onNetworkFailure()
        assertEquals(256 shl 10, p.currentBytes)
        repeat(20) { p.onNetworkFailure() }
        assertTrue(p.currentBytes >= 64 shl 10)
        repeat(3) { p.onChunkSuccess() }
        assertTrue(p.currentBytes >= 128 shl 10)
        repeat(30) { repeat(3) { p.onChunkSuccess() } }
        assertEquals(4 shl 20, p.currentBytes)
    }

    @Test
    fun retryPolicyIsBounded() {
        assertTrue(RetryPolicy.canRetry(0))
        assertTrue(RetryPolicy.canRetry(4))
        assertFalse(RetryPolicy.canRetry(5))
        assertEquals(1_000L, RetryPolicy.backoffMs(1))
        assertEquals(8_000L, RetryPolicy.backoffMs(9))
    }

    @Test
    fun validatorChecksSignaturesAndSize() {
        val dir = Files.createTempDirectory("z50ii-validator").toFile()
        try {
            val jpg = File(dir, "ok.jpg")
            jpg.writeBytes(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte(), 1, 2, 3, 0xFF.toByte(), 0xD9.toByte()))
            assertTrue(MediaValidator.validate(jpg, "JPG", jpg.length()).ok)
            assertFalse(MediaValidator.validate(jpg, "JPG", jpg.length() + 1).ok)
            val badJpg = File(dir, "bad.jpg")
            badJpg.writeBytes(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte(), 1, 2, 3))
            val v = MediaValidator.validate(badJpg, "JPG", badJpg.length())
            assertTrue(v.sizeOk)
            assertFalse(v.headerOk) // missing EOI
            val badHeader = File(dir, "bad2.jpg")
            badHeader.writeBytes(byteArrayOf(1, 2, 3, 4, 0xFF.toByte(), 0xD9.toByte()))
            assertFalse(MediaValidator.validate(badHeader, "JPG", badHeader.length()).ok)

            val nef = File(dir, "a.nef")
            nef.writeBytes(byteArrayOf(0x49, 0x49, 0x2A, 0x00, 8, 0, 0, 0, 1, 2))
            assertTrue(MediaValidator.validate(nef, "NEF", nef.length()).ok)
            val nefBad = File(dir, "b.nef")
            nefBad.writeBytes(byteArrayOf(0x4D, 0x4D, 0x00, 0x2A, 0, 0, 0, 8))
            assertTrue(MediaValidator.validate(nefBad, "NEF", nefBad.length()).ok)

            val heif = File(dir, "a.heif")
            heif.writeBytes(byteArrayOf(0, 0, 0, 0x18, 'f'.code.toByte(), 't'.code.toByte(), 'y'.code.toByte(), 'p'.code.toByte(), 'h'.code.toByte(), 'e'.code.toByte(), 'i'.code.toByte(), 'c'.code.toByte(), 1, 2))
            assertTrue(MediaValidator.validate(heif, "HEIF", heif.length()).ok)

            val mov = File(dir, "a.mov")
            mov.writeBytes(byteArrayOf(0, 0, 0, 0x14, 'f'.code.toByte(), 't'.code.toByte(), 'y'.code.toByte(), 'p'.code.toByte(), 'q'.code.toByte(), 't'.code.toByte(), ' '.code.toByte(), ' '.code.toByte(), 1))
            assertTrue(MediaValidator.validate(mov, "MOV", mov.length()).ok)
            assertTrue(MediaValidator.validate(File(dir, "empty.mov").apply { writeBytes(ByteArray(0)) }, "MOV", 0).ok == false)

            val text = "hello-z50ii"
            assertEquals(Sha256.hex(text), Sha256.ofFile(File(dir, "hash.txt").apply { writeText(text) }))
        } finally {
            dir.deleteRecursively()
        }
    }
}