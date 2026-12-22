package com.z50iiconnect.ptp.logic

import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertNull

class NefEmbeddedJpegTest {
    private fun le16(v: Int): ByteArray = byteArrayOf((v and 0xFF).toByte(), ((v shr 8) and 0xFF).toByte())
    private fun le32(v: Int): ByteArray = byteArrayOf(
        (v and 0xFF).toByte(), ((v shr 8) and 0xFF).toByte(),
        ((v shr 16) and 0xFF).toByte(), ((v shr 24) and 0xFF).toByte(),
    )

    @Test
    fun extractsLargestEmbeddedJpegAcrossIfdChain() {
        val small = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1, 2, 0xFF.toByte(), 0xD9.toByte())
        val big = ByteArray(500) { if (it == 0) 0xFF.toByte() else if (it == 1) 0xD8.toByte() else (it % 251).toByte() }
        val out = ByteArrayOutputStream()
        // IFD0 @8 (2 entries + next = 30 bytes) -> IFD1 @38 (2 entries + next = 30 bytes) -> data @68
        out.write("II".toByteArray()); out.write(le16(42)); out.write(le32(8))
        out.write(le16(2))
        out.write(le16(0x0201)); out.write(le16(4)); out.write(le32(1)); out.write(le32(68))
        out.write(le16(0x0202)); out.write(le16(4)); out.write(le32(1)); out.write(le32(big.size))
        out.write(le32(38)) // next IFD
        out.write(le16(2))
        out.write(le16(0x0201)); out.write(le16(4)); out.write(le32(1)); out.write(le32(68 + big.size))
        out.write(le16(0x0202)); out.write(le16(4)); out.write(le32(1)); out.write(le32(small.size))
        out.write(le32(0))
        out.write(big)
        out.write(small)
        val f = File.createTempFile("nef_test", ".nef")
        try {
            f.writeBytes(out.toByteArray())
            val extracted = NefEmbeddedJpeg.extract(f)
            assertContentEquals(big, extracted)
        } finally {
            f.delete()
        }
    }

    @Test
    fun returnsNullWhenNoEmbeddedJpeg() {
        val f = File.createTempFile("not_nef", ".bin")
        try {
            f.writeBytes("not a tiff".toByteArray())
            assertNull(NefEmbeddedJpeg.extract(f))
        } finally {
            f.delete()
        }
    }

    @Test
    fun extractsFromSubIfd() {
        val jpeg = ByteArray(200) { if (it == 0) 0xFF.toByte() else if (it == 1) 0xD8.toByte() else 7 }
        val out = ByteArrayOutputStream()
        val ifd0 = 8
        val subIfdOff = ifd0 + 2 + 1 * 12 + 4
        val jpegOff = subIfdOff + 2 + 2 * 12 + 4
        out.write("II".toByteArray()); out.write(le16(42)); out.write(le32(ifd0))
        out.write(le16(1))
        out.write(le16(0x014A)); out.write(le16(4)); out.write(le32(1)); out.write(le32(subIfdOff))
        out.write(le32(0))
        out.write(le16(2))
        out.write(le16(0x0201)); out.write(le16(4)); out.write(le32(1)); out.write(le32(jpegOff))
        out.write(le16(0x0202)); out.write(le16(4)); out.write(le32(1)); out.write(le32(jpeg.size))
        out.write(le32(0))
        out.write(jpeg)
        val f = File.createTempFile("nef_sub", ".nef")
        try {
            f.writeBytes(out.toByteArray())
            val extracted = NefEmbeddedJpeg.extract(f)
            assertEquals(jpeg.size, extracted?.size)
            assertContentEquals(jpeg, extracted)
        } finally {
            f.delete()
        }
    }
}