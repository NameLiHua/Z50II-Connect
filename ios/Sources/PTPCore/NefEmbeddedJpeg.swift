import Foundation

/// Extracts the largest embedded JPEG preview from a TIFF-based RAW file (Nikon NEF/NRW, DNG).
/// Port of ptp-core/.../logic/NefEmbeddedJpeg.kt.
public enum NefEmbeddedJpeg {
    public static func extract(fileURL: URL) -> [UInt8]? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return nil }
        let attrs = try? fm.attributesOfItem(atPath: fileURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        if size < 16 { return nil }
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        return (try? parse(handle, fileLen: size)) ?? nil
    }

    private struct Candidate {
        let offset: Int64
        let length: Int64
    }

    private static func parse(_ raf: FileHandle, fileLen: Int64) throws -> [UInt8]? {
        let b0 = try readU8(raf, 0)
        let b1 = try readU8(raf, 1)
        let little: Bool
        if b0 == 0x49 && b1 == 0x49 {
            little = true
        } else if b0 == 0x4D && b1 == 0x4D {
            little = false
        } else {
            return nil
        }
        if try readU16(raf, 2, little) != 42 { return nil }
        let firstIfd = try readU32(raf, 4, little)
        var candidates: [Candidate] = []
        var visited = Set<Int64>()

        func typeSize(_ type: Int) -> Int {
            switch type {
            case 1, 2, 6, 7: return 1
            case 3, 8: return 2
            case 4, 9: return 4
            case 5, 10: return 8
            case 11, 12: return 4
            default: return 4
            }
        }

        func readOffsetValue(_ entryPos: Int64, _ type: Int, _ count: Int64, _ little: Bool) throws -> Int64? {
            let size = Int64(typeSize(type)) * min(count, 4)
            let inline = size <= 4
            let pos: Int64 = inline ? entryPos : try readU32(raf, entryPos, little)
            let ts = Int64(typeSize(type))
            if pos <= 0 || pos + ts > fileLen { return nil }
            switch type {
            case 3: return Int64(try readU16(raf, pos, little))
            case 4: return try readU32(raf, pos, little)
            case 1: return Int64(try readU8(raf, pos))
            default: return try readU32(raf, pos, little)
            }
        }

        func parseIfd(_ offset: Int64, _ depth: Int) throws {
            if depth > 4 || offset <= 0 || offset + 2 > fileLen || visited.contains(offset) { return }
            visited.insert(offset)
            let count = Int(try readU16(raf, offset, little))
            if count < 1 || count > 4096 { return }
            let entriesEnd = offset + 2 + Int64(count) * 12
            if entriesEnd > fileLen { return }
            var jpegOff: Int64 = -1
            var jpegLen: Int64 = -1
            var subIfds: [Int64] = []
            for i in 0..<count {
                let e = offset + 2 + Int64(i) * 12
                let tag = Int(try readU16(raf, e, little))
                let type = Int(try readU16(raf, e + 2, little))
                let cnt = try readU32(raf, e + 4, little)
                switch tag {
                case 0x0201:
                    jpegOff = ((try? readOffsetValue(e + 8, type, cnt, little)) ?? nil) ?? -1
                case 0x0202:
                    jpegLen = ((try? readOffsetValue(e + 8, type, cnt, little)) ?? nil) ?? -1
                case 0x014A:
                    if cnt >= 1 && cnt <= 32 {
                        let size = Int64(typeSize(type))
                        let inline = size * cnt <= 4
                        let base: Int64 = inline ? e + 8 : try readU32(raf, e + 8, little)
                        for k in 0..<Int(cnt) {
                            let p = base + Int64(k) * size
                            if p + size > fileLen { break }
                            let sub: Int64 = type == 3 ? Int64(try readU16(raf, p, little)) : try readU32(raf, p, little)
                            if sub > 0 { subIfds.append(sub) }
                        }
                    }
                default:
                    break
                }
            }
            if jpegOff > 0 && jpegLen > 128 && jpegOff + jpegLen <= fileLen {
                candidates.append(Candidate(offset: jpegOff, length: jpegLen))
            }
            let next: Int64 = entriesEnd + 4 <= fileLen ? try readU32(raf, entriesEnd, little) : 0
            if next > 0 { try parseIfd(next, depth) }
            for sub in subIfds { try parseIfd(sub, depth + 1) }
        }

        try parseIfd(firstIfd, 0)
        for c in candidates.sorted(by: { $0.length > $1.length }) {
            if c.length > 32 * 1024 * 1024 { continue }
            try raf.seek(toOffset: UInt64(c.offset))
            let data = try raf.read(upToCount: Int(c.length)) ?? Data()
            let bytes = Array(data)
            if bytes.count >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8 {
                return bytes
            }
        }
        return nil
    }

    private static func readU8(_ raf: FileHandle, _ pos: Int64) throws -> Int {
        try raf.seek(toOffset: UInt64(pos))
        let d = try raf.read(upToCount: 1) ?? Data()
        guard let b = d.first else { throw PtpIOError("Unexpected EOF") }
        return Int(b)
    }

    private static func readU16(_ raf: FileHandle, _ pos: Int64, _ little: Bool) throws -> Int {
        try raf.seek(toOffset: UInt64(pos))
        let d = try raf.read(upToCount: 2) ?? Data()
        let a = Array(d)
        guard a.count == 2 else { throw PtpIOError("Unexpected EOF") }
        return little ? ((Int(a[1]) << 8) | Int(a[0])) : ((Int(a[0]) << 8) | Int(a[1]))
    }

    private static func readU32(_ raf: FileHandle, _ pos: Int64, _ little: Bool) throws -> Int64 {
        try raf.seek(toOffset: UInt64(pos))
        let d = try raf.read(upToCount: 4) ?? Data()
        let b = Array(d)
        guard b.count == 4 else { throw PtpIOError("Unexpected EOF") }
        if little {
            return Int64(b[0]) | (Int64(b[1]) << 8) | (Int64(b[2]) << 16) | (Int64(b[3]) << 24)
        } else {
            return (Int64(b[0]) << 24) | (Int64(b[1]) << 16) | (Int64(b[2]) << 8) | Int64(b[3])
        }
    }
}