package com.z50iiconnect.ptp.logic

import java.io.File
import java.io.RandomAccessFile

/**
 * Extracts the largest embedded JPEG preview from a TIFF-based RAW file (Nikon NEF/NRW, DNG).
 * NEF files are TIFF containers; camera vendors store one or more JPEG previews via
 * JPEGInterchangeFormat (0x0201) / JPEGInterchangeFormatLength (0x0202), often in IFD0 or a SubIFD.
 * We scan the IFD chain and SubIFDs, pick the largest valid JPEG (SOI marker), and return it.
 */
object NefEmbeddedJpeg {
    fun extract(file: File): ByteArray? = runCatching {
        if (!file.exists() || file.length() < 16) return@runCatching null
        RandomAccessFile(file, "r").use { raf -> parse(raf) }
    }.getOrNull()

    private data class Candidate(val offset: Long, val length: Long)

    private fun parse(raf: RandomAccessFile): ByteArray? {
        val fileLen = raf.length()
        val b0 = raf.readU8(0)
        val b1 = raf.readU8(1)
        val little = when {
            b0 == 0x49 && b1 == 0x49 -> true   // "II"
            b0 == 0x4D && b1 == 0x4D -> false  // "MM"
            else -> return null
        }
        if (raf.readU16(2, little) != 42) return null
        val firstIfd = raf.readU32(4, little)
        val candidates = ArrayList<Candidate>()
        val visited = HashSet<Long>()

        fun typeSize(type: Int): Int = when (type) {
            1, 2, 6, 7 -> 1
            3, 8 -> 2
            4, 9 -> 4
            5, 10 -> 8
            11, 12 -> 4
            else -> 4
        }

        fun readOffsetValue(entryPos: Long, type: Int, count: Long, little: Boolean): Long? {
            val size = typeSize(type) * count.coerceAtMost(4)
            val inline = size <= 4
            val pos = if (inline) entryPos else raf.readU32(entryPos, little)
            if (pos <= 0 || pos + typeSize(type) > fileLen) return null
            return when (type) {
                3 -> raf.readU16(pos, little).toLong()
                4 -> raf.readU32(pos, little)
                1 -> raf.readU8(pos).toLong()
                else -> raf.readU32(pos, little)
            }
        }

        fun parseIfd(offset: Long, depth: Int) {
            if (depth > 4 || offset <= 0 || offset + 2 > fileLen || !visited.add(offset)) return
            val count = raf.readU16(offset, little)
            if (count !in 1..4096) return
            val entriesEnd = offset + 2 + count * 12L
            if (entriesEnd > fileLen) return
            var jpegOff = -1L
            var jpegLen = -1L
            val subIfds = ArrayList<Long>()
            for (i in 0 until count) {
                val e = offset + 2 + i * 12L
                val tag = raf.readU16(e, little)
                val type = raf.readU16(e + 2, little)
                val cnt = raf.readU32(e + 4, little)
                when (tag) {
                    0x0201 -> jpegOff = readOffsetValue(e + 8, type, cnt, little) ?: -1L
                    0x0202 -> jpegLen = readOffsetValue(e + 8, type, cnt, little) ?: -1L
                    0x014A -> {
                        if (cnt in 1..32) {
                            val size = typeSize(type)
                            val inline = size * cnt <= 4
                            val base = if (inline) e + 8 else raf.readU32(e + 8, little)
                            for (k in 0 until cnt.toInt()) {
                                val p = base + k * size
                                if (p + size > fileLen) break
                                val sub = if (type == 3) raf.readU16(p, little).toLong() else raf.readU32(p, little)
                                if (sub > 0) subIfds += sub
                            }
                        }
                    }
                }
            }
            if (jpegOff > 0 && jpegLen > 128 && jpegOff + jpegLen <= fileLen) {
                candidates += Candidate(jpegOff, jpegLen)
            }
            val next = if (entriesEnd + 4 <= fileLen) raf.readU32(entriesEnd, little) else 0L
            if (next > 0) parseIfd(next, depth)
            for (sub in subIfds) parseIfd(sub, depth + 1)
        }

        parseIfd(firstIfd, 0)
        for (c in candidates.sortedByDescending { it.length }) {
            if (c.length > 32L * 1024 * 1024) continue
            val bytes = ByteArray(c.length.toInt())
            raf.seek(c.offset)
            raf.readFully(bytes)
            if (bytes.size >= 4 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte()) {
                return bytes
            }
        }
        return null
    }

    private fun RandomAccessFile.readU8(pos: Long): Int {
        seek(pos)
        return readUnsignedByte()
    }

    private fun RandomAccessFile.readU16(pos: Long, little: Boolean): Int {
        seek(pos)
        val a = readUnsignedByte()
        val b = readUnsignedByte()
        return if (little) (b shl 8) or a else (a shl 8) or b
    }

    private fun RandomAccessFile.readU32(pos: Long, little: Boolean): Long {
        seek(pos)
        val b = ByteArray(4)
        readFully(b)
        return if (little) {
            (b[0].toLong() and 0xFF) or ((b[1].toLong() and 0xFF) shl 8) or
                ((b[2].toLong() and 0xFF) shl 16) or ((b[3].toLong() and 0xFF) shl 24)
        } else {
            ((b[0].toLong() and 0xFF) shl 24) or ((b[1].toLong() and 0xFF) shl 16) or
                ((b[2].toLong() and 0xFF) shl 8) or (b[3].toLong() and 0xFF)
        }
    }
}