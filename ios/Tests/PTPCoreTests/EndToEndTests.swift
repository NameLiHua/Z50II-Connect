import XCTest
@testable import PTPCore

/// End-to-end expectations against the in-process demo camera, mirroring docs/baseline.md §3.
final class EndToEndTests: XCTestCase {

    private func connect(_ server: DemoPtpServer) throws -> PtpIpClient {
        let client = PtpIpClient(host: server.host, port: server.port, connectTimeoutMs: 3_000, readTimeoutMs: 5_000)
        _ = try client.connect()
        try client.openSession()
        return client
    }

    func testHandshakeIdentityStorageAndInventory() throws {
        let server = try DemoPtpServer(initialObjects: 120)
        defer { server.close() }
        server.start()
        let client = try connect(server)
        defer { client.close() }

        // Handshake identity
        let ack = client.initAck!
        XCTAssertEqual(ack.connectionNumber, 1)
        XCTAssertEqual(ack.cameraName, "NIKON Z 50II")
        let info = try client.getDeviceInfo()
        XCTAssertEqual(info.manufacturer, "NIKON CORPORATION")
        XCTAssertEqual(info.model, "NIKON Z 50II")
        XCTAssertEqual(info.deviceVersion, "C 1.11")
        XCTAssertEqual(info.serialNumber, "DEMO00000001")
        XCTAssertTrue(info.supportsOperation(Ptp.OP_GET_PARTIAL_OBJECT))
        XCTAssertTrue(info.supportsOperation(Ptp.OP_NIKON_LARGE_THUMB))
        XCTAssertTrue(info.supportsOperation(Ptp.OP_NIKON_GET_EVENT))
        XCTAssertTrue(info.supportsEvent(Ptp.EVENT_OBJECT_ADDED_IN_SDRAM))
        XCTAssertTrue(info.supportsEvent(Ptp.EVENT_NIKON_OBJECT_ADDED_VARIANT))

        // Storage
        let ids = try client.getStorageIds()
        XCTAssertEqual(ids, [DemoPtpServer.CARD_STORAGE_ID, DemoPtpServer.SDRAM_STORAGE_ID])
        let card = try client.getStorageInfo(DemoPtpServer.CARD_STORAGE_ID)
        XCTAssertEqual(card.volumeLabel, "Z50II-128G")
        XCTAssertEqual(card.maxCapacity, 128 * 1024 * 1024 * 1024)
        XCTAssertEqual(card.freeSpace, 48 * 1024 * 1024 * 1024)
        XCTAssertTrue(card.isUsableCard)
        let sdram = try client.getStorageInfo(DemoPtpServer.SDRAM_STORAGE_ID)
        XCTAssertTrue(sdram.isSdram)
        XCTAssertFalse(sdram.isUsableCard)

        // Inventory: 120 objects, protection at handle % 17 == 0 (7 of them)
        let handles = try client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID)
        XCTAssertEqual(handles.count, 120)
        XCTAssertEqual(handles, Array(1...120))
        var protectedCount = 0
        for h in handles {
            let obj = try client.getObjectInfo(h)
            if obj.isProtected { protectedCount += 1 }
            if h == 51 {
                XCTAssertEqual(obj.filename, "DSC_0051.JPG")
                XCTAssertEqual(obj.format, Ptp.FORMAT_EXIF_JPEG)
                XCTAssertEqual(obj.compressedSize, 210_000)
                XCTAssertEqual(obj.imagePixWidth, 5568)
                XCTAssertEqual(obj.imagePixHeight, 3712)
            }
        }
        XCTAssertEqual(protectedCount, 7)

        // Spot-check formats across the cycle
        let obj12 = try client.getObjectInfo(12)
        XCTAssertEqual(obj12.ext, "NEF")
        XCTAssertEqual(obj12.format, Ptp.FORMAT_NEF)
        XCTAssertEqual(obj12.compressedSize, 620_000 + (12 % 5) * 30_000)
        let obj18 = try client.getObjectInfo(18)
        XCTAssertEqual(obj18.ext, "MOV")
        XCTAssertEqual(obj18.format, Ptp.FORMAT_MOV)
        let obj20 = try client.getObjectInfo(20)
        XCTAssertEqual(obj20.ext, "MP4")
        XCTAssertEqual(obj20.format, Ptp.FORMAT_MP4)
    }

    func testResumeHandle51AfterForcedDropAt150123Bytes() throws {
        let server = try DemoPtpServer(initialObjects: 120)
        defer { server.close() }
        server.start()
        let target = server.snapshotObjects().first { $0.handle == 51 }!
        XCTAssertEqual(target.name, "DSC_0051.JPG")
        XCTAssertEqual(target.size, 210_000)

        // Attempt 1: arm the drop at byte 150123 and download with a 1 MiB chunk.
        let c1 = try connect(server)
        server.dropNextPartialAfterBytes = 150_123
        var part: [UInt8] = []
        do {
            _ = try c1.getPartialObject(handle: 51, offset: 0, length: 1 << 20, sink: { part.append(contentsOf: $0) })
            XCTFail("expected drop")
        } catch {
            // expected network loss after 150123 bytes
        }
        c1.close()
        XCTAssertEqual(part.count, 150_123)

        // Attempt 2: reconnect and continue from committed offset.
        let c2 = try connect(server)
        defer { c2.close() }
        let remaining = Int(target.size) - part.count
        var tail: [UInt8] = []
        let n = try c2.getPartialObject(handle: 51, offset: Int64(part.count), length: remaining, sink: { tail.append(contentsOf: $0) })
        XCTAssertEqual(n, Int64(remaining))
        part.append(contentsOf: tail)
        XCTAssertEqual(part.count, Int(target.size))
        let expected = DemoMedia.range(target, offset: 0, length: Int(target.size))
        XCTAssertEqual(Sha256.digest(part), Sha256.digest(expected))
        XCTAssertEqual(part.last, 0xD9)
    }

    func testNewCaptureAnnouncedOnAllThreeChannels() throws {
        let server = try DemoPtpServer(initialObjects: 120)
        defer { server.close() }
        server.start()
        let received = DispatchSemaphore(value: 0)
        let eventBox = LockedEvent()
        let client = PtpIpClient(host: server.host, port: server.port, connectTimeoutMs: 3_000, readTimeoutMs: 5_000,
                                 onEvent: { ev in
                                     if ev.code == Ptp.EVENT_OBJECT_ADDED { eventBox.set(ev) }
                                     received.signal()
                                 })
        defer { client.close() }
        _ = try client.connect()
        try client.openSession()

        let handle = try server.simulateCapture()
        XCTAssertEqual(handle, 121)
        XCTAssertEqual(received.wait(timeout: .now() + 3), .success)
        let event = eventBox.get()
        XCTAssertEqual(event?.code, Ptp.EVENT_OBJECT_ADDED)
        XCTAssertEqual(event?.params, [121])

        let queued = try client.getNikonEventQueue()
        XCTAssertEqual(queued.count, 1)
        XCTAssertEqual(queued.first?.code, Ptp.EVENT_OBJECT_ADDED)
        XCTAssertEqual(queued.first?.params, [121])

        let handles = try client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID)
        XCTAssertEqual(handles.count, 121)
        XCTAssertTrue(handles.contains(121))
        let obj = try client.getObjectInfo(121)
        XCTAssertEqual(obj.filename, "DSC_0121.JPG")
    }

    func testSmartDevicePairingFlow() throws {
        let server = try DemoPtpServer(initialObjects: 4)
        defer { server.close() }
        server.start()
        let client = try connect(server)
        defer { client.close() }
        let code = try client.pairAsSmartDevice()
        XCTAssertEqual(code, "1472")
        XCTAssertTrue(server.paired)
        XCTAssertFalse(server.pairingMode)
        XCTAssertEqual(server.pairingCompleteCount, 1)
    }

    func testDeleteProtectedObjectClearsProtectionFirst() throws {
        let server = try DemoPtpServer(initialObjects: 20)
        defer { server.close() }
        server.start()
        let client = try connect(server)
        defer { client.close() }
        let locked = try client.getObjectInfo(17)
        XCTAssertTrue(locked.isProtected)
        try client.deleteObject(handle: 17)
        var handles = try client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID)
        XCTAssertFalse(handles.contains(17))
        XCTAssertEqual(handles.count, 19)
        try client.deleteObject(handle: 1)
        handles = try client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID)
        XCTAssertFalse(handles.contains(1))
        XCTAssertEqual(handles.count, 18)
        let removedEvents = try client.getNikonEventQueue().filter { $0.code == Ptp.EVENT_OBJECT_REMOVED }
        XCTAssertEqual(Set(removedEvents.compactMap { $0.params.first }), Set([17, 1]))
    }
}

private final class LockedEvent {
    private let lock = NSLock()
    private var event: PtpEvent?
    func set(_ e: PtpEvent) { lock.lock(); event = e; lock.unlock() }
    func get() -> PtpEvent? { lock.lock(); defer { lock.unlock() }; return event }
}