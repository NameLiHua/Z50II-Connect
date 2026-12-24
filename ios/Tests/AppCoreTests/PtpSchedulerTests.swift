import XCTest
import PTPCore
@testable import AppCore

final class PtpSchedulerTests: XCTestCase {
    func testRunsByPriorityThenFifo() throws {
        let server = try DemoPtpServer().start()
        defer { server.close() }
        let client = PtpIpClient(host: "127.0.0.1", port: server.port)
        try client.connect()
        try client.openSession()
        defer { client.close() }
        let scheduler = PtpScheduler { client }

        let order = NSMutableArray()
        let lock = NSLock()
        func record(_ v: Int) {
            lock.lock(); order.add(v); lock.unlock()
        }
        let blocker = scheduler.submit(priority: PtpScheduler.priorityTransfer) { _ -> Int in
            record(0)
            Thread.sleep(forTimeInterval: 0.25)
            return 0
        }
        Thread.sleep(forTimeInterval: 0.05)
        let j3 = scheduler.submit(priority: PtpScheduler.priorityIndex) { c -> Int in
            _ = try c.getDeviceInfo(); record(3); return 3
        }
        let j1 = scheduler.submit(priority: PtpScheduler.priorityVisibleThumb) { c -> Int in
            _ = try c.getStorageIds(); record(1); return 1
        }
        let j2 = scheduler.submit(priority: PtpScheduler.priorityPreview) { c -> Int in
            _ = try c.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID); record(2); return 2
        }
        XCTAssertEqual(try blocker.wait(), 0)
        XCTAssertEqual(try j1.wait(), 1)
        XCTAssertEqual(try j2.wait(), 2)
        XCTAssertEqual(try j3.wait(), 3)
        XCTAssertEqual((order as? [Int]) ?? [], [0, 1, 2, 3])
    }

    func testNilClientFailsFast() {
        let scheduler = PtpScheduler { nil }
        let job = scheduler.submit(priority: 1) { _ in 1 }
        XCTAssertThrowsError(try job.wait())
    }

    func testCancelledQueuedJobIsSkipped() throws {
        let server = try DemoPtpServer().start()
        defer { server.close() }
        let client = PtpIpClient(host: "127.0.0.1", port: server.port)
        try client.connect()
        try client.openSession()
        defer { client.close() }
        let scheduler = PtpScheduler { client }
        let ran = NSMutableArray()
        let lock = NSLock()
        let blocker = scheduler.submit(priority: 0) { _ -> Int in
            Thread.sleep(forTimeInterval: 0.2)
            return 0
        }
        Thread.sleep(forTimeInterval: 0.05)
        let queued = scheduler.submit(priority: 1) { _ -> Int in
            lock.lock(); ran.add(1); lock.unlock()
            return 42
        }
        queued.cancel()
        XCTAssertEqual(try blocker.wait(), 0)
        XCTAssertThrowsError(try queued.wait())
        XCTAssertEqual(ran.count, 0)
    }
}