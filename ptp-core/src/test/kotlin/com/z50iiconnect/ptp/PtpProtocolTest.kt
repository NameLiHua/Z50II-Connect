package com.z50iiconnect.ptp

import kotlin.test.Test
import kotlin.test.assertEquals

class PtpProtocolTest {

    private fun objectInfo(parent: Long, bitDepth: Long, filename: String): ByteArray =
        LeWriter()
            .u32(0x00010001L) // storage id
            .u16(Ptp.FORMAT_EXIF_JPEG)
            .u16(0)
            .u32(12345)
            .u16(Ptp.FORMAT_EXIF_JPEG)
            .u32(160) // thumb size
            .u32(120) // thumb width
            .u32(100) // thumb height
            .u32(5568) // image width
            .u32(3712) // image height
            .u32(bitDepth) // image bit depth
            .u32(parent)
            .u16(0)
            .u32(0)
            .u32(42)
            .ptpString(filename)
            .ptpString("20261223T004000")
            .ptpString("20261223T004000")
            .ptpString("")
            .toByteArray()

    @Test
    fun parseObjectInfoSkipsImageBitDepthBeforeParent() {
        val parsed = PtpDatasets.parseObjectInfo(42, 0, objectInfo(parent = 7, bitDepth = 14, filename = "DSC_0042.JPG"))
        assertEquals(7, parsed.parentObject.toInt())
        assertEquals(42, parsed.sequenceNumber.toInt())
        assertEquals("DSC_0042.JPG", parsed.filename)
        assertEquals(5568, parsed.imagePixWidth.toInt())
        assertEquals(3712, parsed.imagePixHeight.toInt())
    }

    @Test
    fun parsePairingCodeReadsNumberedDigits() {
        val payload = ByteArray(24)
        payload[16] = 4
        payload[20] = 1
        payload[21] = 4
        payload[22] = 7
        payload[23] = 2
        assertEquals("1472", PtpDatasets.parsePairingCode(payload))
        assertEquals("", PtpDatasets.parsePairingCode(ByteArray(10)))
        payload[20] = 10
        assertEquals("", PtpDatasets.parsePairingCode(payload))
    }

    @Test
    fun parseObjectHandlesIsNotClampedAt4096() {
        val count = 6000
        val w = LeWriter().u32(count.toLong())
        for (h in 1..count) w.u32(h.toLong())
        val handles = PtpDatasets.parseObjectHandles(w.toByteArray())
        assertEquals(count, handles.size)
        assertEquals(count, handles.last())
    }
}