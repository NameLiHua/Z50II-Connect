import XCTest
@testable import PTPCore

final class NefEmbeddedJpegTests: XCTestCase {

    private func le16(_ v: Int) -> [UInt8] {
        [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]
    }

    private func le32(_ v: Int) -> [UInt8] {
        [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]
    }

    private func tempFile(_ name: String, _ bytes: [UInt8]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)")
        try Data(bytes).write(to: url)
        return url
    }

    func testExtractsLargestEmbeddedJpegAcrossIfdChain() throws {
        let small: [UInt8] = [0xFF, 0xD8, 1, 2, 0xFF, 0xD9]
        let big: [UInt8] = (0..<500).map { i in
            if i == 0 { return 0xFF }
            if i == 1 { return 0xD8 }
            return UInt8(i % 251)
        }
        var out: [UInt8] = []
        // IFD0 @8 (2 entries + next = 30 bytes) -> IFD1 @38 (2 entries + next = 30 bytes) -> data @68
        out += Array("II".utf8); out += le16(42); out += le32(8)
        out += le16(2)
        out += le16(0x0201); out += le16(4); out += le32(1); out += le32(68)
        out += le16(0x0202); out += le16(4); out += le32(1); out += le32(big.count)
        out += le32(38) // next IFD
        out += le16(2)
        out += le16(0x0201); out += le16(4); out += le32(1); out += le32(68 + big.count)
        out += le16(0x0202); out += le16(4); out += le32(1); out += le32(small.count)
        out += le32(0)
        out += big
        out += small
        let f = try tempFile("nef_test.nef", out)
        defer { try? FileManager.default.removeItem(at: f) }
        let extracted = NefEmbeddedJpeg.extract(fileURL: f)
        XCTAssertEqual(extracted, big)
    }

    func testReturnsNullWhenNoEmbeddedJpeg() throws {
        let f = try tempFile("not_nef.bin", Array("not a tiff".utf8))
        defer { try? FileManager.default.removeItem(at: f) }
        XCTAssertNil(NefEmbeddedJpeg.extract(fileURL: f))
    }

    func testExtractsFromSubIfd() throws {
        let jpeg: [UInt8] = (0..<200).map { i in
            if i == 0 { return 0xFF }
            if i == 1 { return 0xD8 }
            return 7
        }
        var out: [UInt8] = []
        let ifd0 = 8
        let subIfdOff = ifd0 + 2 + 1 * 12 + 4
        let jpegOff = subIfdOff + 2 + 2 * 12 + 4
        out += Array("II".utf8); out += le16(42); out += le32(ifd0)
        out += le16(1)
        out += le16(0x014A); out += le16(4); out += le32(1); out += le32(subIfdOff)
        out += le32(0)
        out += le16(2)
        out += le16(0x0201); out += le16(4); out += le32(1); out += le32(jpegOff)
        out += le16(0x0202); out += le16(4); out += le32(1); out += le32(jpeg.count)
        out += le32(0)
        out += jpeg
        let f = try tempFile("nef_sub.nef", out)
        defer { try? FileManager.default.removeItem(at: f) }
        let extracted = NefEmbeddedJpeg.extract(fileURL: f)
        XCTAssertEqual(extracted?.count, jpeg.count)
        XCTAssertEqual(extracted, jpeg)
    }
}