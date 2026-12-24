import XCTest
@testable import PTPCore

final class PtpProtocolTests: XCTestCase {

    private func objectInfo(parent: Int64, bitDepth: Int64, filename: String) -> [UInt8] {
        LeWriter()
            .u32(0x00010001) // storage id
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
            .toBytes()
    }

    func testParseObjectInfoSkipsImageBitDepthBeforeParent() throws {
        let parsed = try PtpDatasets.parseObjectInfo(
            handle: 42, storageId: 0,
            objectInfo(parent: 7, bitDepth: 14, filename: "DSC_0042.JPG")
        )
        XCTAssertEqual(parsed.parentObject, 7)
        XCTAssertEqual(parsed.sequenceNumber, 42)
        XCTAssertEqual(parsed.filename, "DSC_0042.JPG")
        XCTAssertEqual(parsed.imagePixWidth, 5568)
        XCTAssertEqual(parsed.imagePixHeight, 3712)
    }

    func testParsePairingCodeReadsNumberedDigits() {
        var payload = [UInt8](repeating: 0, count: 24)
        payload[16] = 4
        payload[20] = 1
        payload[21] = 4
        payload[22] = 7
        payload[23] = 2
        XCTAssertEqual(PtpDatasets.parsePairingCode(payload), "1472")
        XCTAssertEqual(PtpDatasets.parsePairingCode([UInt8](repeating: 0, count: 10)), "")
        payload[20] = 10
        XCTAssertEqual(PtpDatasets.parsePairingCode(payload), "")
    }

    func testParseObjectHandlesIsNotClampedAt4096() throws {
        let count = 6000
        let w = LeWriter().u32(Int64(count))
        for h in 1...count { w.u32(Int64(h)) }
        let handles = try PtpDatasets.parseObjectHandles(w.toBytes())
        XCTAssertEqual(handles.count, count)
        XCTAssertEqual(handles.last, count)
    }
}