import XCTest
import PTPCore
@testable import AppCore

final class DiagnosticLogTests: XCTestCase {
    func testWriteReadTailAndClear() {
        let dir = makeTempDirectory()
        let log = DiagnosticLog(fileURL: dir.appendingPathComponent("diagnostics.log"))
        XCTAssertEqual(log.readTail(), "暂无诊断日志")
        log.i("Connection", "hello")
        log.w("Scan", "warn-line")
        log.e("PTP", "boom", PtpIOError("socket closed"))
        let tail = log.readTail()
        XCTAssertTrue(tail.contains("I/Connection hello"))
        XCTAssertTrue(tail.contains("W/Scan warn-line"))
        XCTAssertTrue(tail.contains("E/PTP boom"))
        XCTAssertTrue(tail.contains("PtpIOError"))
        XCTAssertGreaterThan(log.sizeBytes, 0)
        log.clear()
        XCTAssertEqual(log.readTail(), "暂无诊断日志")
        XCTAssertEqual(log.sizeBytes, 0)
    }

    func testDisabledLogWritesNothing() {
        let dir = makeTempDirectory()
        let log = DiagnosticLog(fileURL: dir.appendingPathComponent("diagnostics.log"), enabled: { false })
        log.i("Connection", "hidden")
        XCTAssertEqual(log.readTail(), "暂无诊断日志")
        XCTAssertEqual(log.sizeBytes, 0)
    }

    func testRollingTruncatesLargeLog() {
        let dir = makeTempDirectory()
        let url = dir.appendingPathComponent("diagnostics.log")
        let log = DiagnosticLog(fileURL: url)
        // ~170-byte lines: 1500 of them stay under the 300KB limit, matching Android's takeLast(1500) rollover.
        let padding = String(repeating: "x", count: 140)
        for i in 0..<2200 {
            log.i("Roll", "\(i) \(padding)")
        }
        let size = log.sizeBytes
        XCTAssertLessThanOrEqual(size, 300_000, "log should roll over near 300KB, got \(size)")
        XCTAssertGreaterThan(size, 150_000)
        let tail = log.readTail(maxLines: 10)
        XCTAssertTrue(tail.contains("2199"))
        XCTAssertEqual(tail.split(separator: "\n").count, 10)
    }
}