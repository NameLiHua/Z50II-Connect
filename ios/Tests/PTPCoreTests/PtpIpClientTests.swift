import XCTest
@testable import PTPCore

private final class Locked<T> {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func set(_ v: T) { lock.lock(); value = v; lock.unlock() }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
}

final class PtpIpClientTests: XCTestCase {

    private func newClient(
        _ server: DemoPtpServer,
        guid: [UInt8] = PtpIpClient.DEFAULT_GUID,
        onEvent: @escaping (PtpEvent) -> Void = { _ in },
        onDisconnect: @escaping (Error?) -> Void = { _ in }
    ) -> PtpIpClient {
        PtpIpClient(
            host: server.host,
            port: server.port,
            guid: guid,
            connectTimeoutMs: 3_000,
            readTimeoutMs: 5_000,
            onEvent: onEvent,
            onDisconnect: onDisconnect
        )
    }

    func testHandshakeEnumerationAndThumbnails() throws {
        let server = try DemoPtpServer(initialObjects: 20)
        defer { server.close() }
        server.start()
        let client = newClient(server)
        defer { client.close() }
        let ack = try client.connect()
        XCTAssertEqual(ack.cameraName, "NIKON Z 50II")
        XCTAssertTrue(ack.connectionNumber >= 1)
        XCTAssertEqual(ack.cameraGuid.count, 16)
        XCTAssertTrue(client.eventsAvailable)
        try client.openSession()

        let info = try client.getDeviceInfo()
        XCTAssertEqual(info.model, "NIKON Z 50II")
        XCTAssertEqual(info.deviceVersion, "C 1.11")
        XCTAssertTrue(info.supportsOperation(Ptp.OP_GET_PARTIAL_OBJECT))
        XCTAssertTrue(info.supportsOperation(Ptp.OP_NIKON_LARGE_THUMB))
        XCTAssertTrue(info.supportsEvent(Ptp.EVENT_OBJECT_ADDED))

        let storageIds = try client.getStorageIds()
        XCTAssertTrue(storageIds.contains(DemoPtpServer.CARD_STORAGE_ID))
        XCTAssertEqual(try client.getNikonStorageIds(), [DemoPtpServer.CARD_STORAGE_ID])

        let card = try client.getStorageInfo(DemoPtpServer.CARD_STORAGE_ID)
        XCTAssertEqual(card.volumeLabel, "Z50II-128G")
        XCTAssertTrue(card.isUsableCard)
        XCTAssertTrue(try client.getStorageInfo(0xFFFFFFFF).isSdram)

        let handles = try client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID, format: 0, parent: 0)
        XCTAssertEqual(handles.count, 20)
        XCTAssertEqual(handles.sorted(), Array(1...20))

        let locked = try client.getObjectInfo(17)
        XCTAssertTrue(locked.isProtected)
        XCTAssertEqual(locked.filename, "DSC_0017.HEIF")
        XCTAssertEqual(locked.format, Ptp.FORMAT_HEIF)
        XCTAssertTrue(locked.compressedSize > 100_000)

        let thumb = try client.getThumb(17)
        XCTAssertEqual(thumb[0], 0xFF)
        XCTAssertEqual(thumb[1], 0xD8)
        let large = try client.getLargeThumbnail(17)
        XCTAssertTrue(large.count > thumb.count)

        var sink: [UInt8] = []
        let written = try client.getObject(handle: 17, sink: { sink.append(contentsOf: $0) })
        let obj = server.snapshotObjects().first { $0.handle == 17 }!
        XCTAssertEqual(obj.size, written)
        XCTAssertEqual(DemoMedia.range(obj, offset: 0, length: Int(obj.size)), sink)
    }

    func testDeleteObjectClearsProtectionBeforeDeletingWhenNeeded() throws {
        let server = try DemoPtpServer(initialObjects: 0)
        defer { server.close() }
        let plain = try server.addPhoto(ext: "JPG", forceProtected: false)
        let locked = try server.addPhoto(ext: "NEF", forceProtected: true)
        server.start()
        let client = newClient(server)
        defer { client.close() }
        try client.connect()
        try client.openSession()
        try client.deleteObject(handle: plain)
        XCTAssertFalse(server.snapshotHandles().contains(plain))
        try client.deleteObject(handle: locked)
        XCTAssertFalse(server.snapshotHandles().contains(locked))
    }

    func testSmartDevicePairingRegistersThisPhone() throws {
        let server = try DemoPtpServer(initialObjects: 4)
        defer { server.close() }
        server.start()
        let client = newClient(server)
        defer { client.close() }
        try client.connect()
        try client.openSession()
        let info = try client.getDeviceInfo()
        XCTAssertTrue(info.supportsOperation(Ptp.OP_NIKON_PAIRING_MODE))
        XCTAssertTrue(!server.paired)
        XCTAssertEqual(try client.pairAsSmartDevice(), "1472")
        XCTAssertTrue(server.paired)
        XCTAssertTrue(!server.pairingMode)
        XCTAssertEqual(server.pairingCompleteCount, 1)
    }

    func testPartialDownloadResumesAfterForcedDrop() throws {
        let server = try DemoPtpServer(initialObjects: 20)
        defer { server.close() }
        server.start()
        let target = server.snapshotObjects().first { $0.handle == 12 }!
        XCTAssertEqual(target.ext, "NEF")
        var part: [UInt8] = []
        var committed: Int64 = 0

        let client1 = newClient(server)
        defer { client1.close() }
        try client1.connect()
        try client1.openSession()
        var firstSink: [UInt8] = []
        let n = try client1.getPartialObject(handle: 12, offset: 0, length: 65_536, sink: { firstSink.append(contentsOf: $0) })
        XCTAssertEqual(n, 65_536)
        committed = n
        part.append(contentsOf: firstSink)
        XCTAssertEqual(DemoMedia.range(target, offset: 0, length: 65_536), firstSink)

        server.dropNextPartialAfterBytes = 100_000
        var broken: [UInt8] = []
        do {
            _ = try client1.getPartialObject(handle: 12, offset: committed, length: 300_000, sink: { broken.append(contentsOf: $0) })
            XCTFail("expected IOException after forced drop")
        } catch is PtpIOError {
            // expected
        } catch {
            XCTFail("expected PtpIOError, got \(error)")
        }
        // The partial fragments that arrived before the drop are intentionally not committed.
        XCTAssertTrue(broken.count <= 100_000)
        client1.close()

        // Reconnect to the same camera and resume from the last committed offset.
        let client2 = newClient(server)
        defer { client2.close() }
        try client2.connect()
        // Simulate a stale session left by the previous crash: server forces SessionAlreadyOpen once.
        server.sessionAlreadyOpenOnce = true
        try client2.openSession()
        while committed < target.size {
            let want = Int(min(Int64(1 << 16), target.size - committed))
            var sink: [UInt8] = []
            let n = try client2.getPartialObject(handle: 12, offset: committed, length: want, sink: { sink.append(contentsOf: $0) })
            XCTAssertTrue(n >= 1 && n <= Int64(want))
            part.append(contentsOf: sink)
            committed += n
        }
        XCTAssertEqual(committed, target.size)
        let expectedSha = Sha256.digest(DemoMedia.range(target, offset: 0, length: Int(target.size)))
        XCTAssertEqual(expectedSha, Sha256.digest(part))
    }

    func testStrictPartialLimitStillCompletes() throws {
        let server = try DemoPtpServer(initialObjects: 5)
        defer { server.close() }
        server.start()
        server.strictPartialLimit = true
        let target = server.snapshotObjects().first { $0.handle == 12 || $0.handle == 5 }!
        let client = newClient(server)
        defer { client.close() }
        try client.connect()
        try client.openSession()
        var out: [UInt8] = []
        var off: Int64 = 0
        while off < target.size {
            var sink: [UInt8] = []
            let n = try client.getPartialObject(handle: target.handle, offset: off, length: 200_000, sink: { sink.append(contentsOf: $0) })
            out.append(contentsOf: sink)
            off += n
        }
        XCTAssertEqual(DemoMedia.range(target, offset: 0, length: Int(target.size)), out)
    }

    func testRejectedInitAndRetry() throws {
        let otherGuid = [UInt8](repeating: 0x42, count: 16)
        let server = try DemoPtpServer(initialObjects: 2, rejectGuid: otherGuid)
        defer { server.close() }
        server.start()
        let badClient = newClient(server)
        defer { badClient.close() }
        do {
            _ = try badClient.connect()
            XCTFail("expected PtpIpException")
        } catch let e as PtpIpException {
            XCTAssertEqual(Ptp.PACKET_INIT_FAIL, e.packetType)
        } catch {
            XCTFail("expected PtpIpException, got \(error)")
        }
        badClient.close()
        let goodClient = newClient(server, guid: otherGuid)
        defer { goodClient.close() }
        try goodClient.connect()
        try goodClient.openSession()
        XCTAssertEqual(try goodClient.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID).count, 2)
    }

    func testInitFailureIsRetryable() throws {
        let server = try DemoPtpServer(initialObjects: 2)
        defer { server.close() }
        server.start()
        server.failNextInit = true
        let first = newClient(server)
        do {
            _ = try first.connect()
            XCTFail("expected PtpIpException")
        } catch is PtpIpException {
            // expected
        }
        first.close()
        let second = newClient(server)
        defer { second.close() }
        let ack = try second.connect()
        XCTAssertTrue(ack.connectionNumber >= 1)
        try second.openSession()
        XCTAssertEqual(try second.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID).count, 2)
    }

    func testDeviceBusyIsReportedAndRecoverable() throws {
        let server = try DemoPtpServer(initialObjects: 2)
        defer { server.close() }
        server.start()
        let client = newClient(server)
        defer { client.close() }
        try client.connect()
        try client.openSession()
        server.busyNextCommand = true
        do {
            _ = try client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID)
            XCTFail("expected PtpException")
        } catch let e as PtpException {
            XCTAssertEqual(Ptp.RESP_DEVICE_BUSY, e.code)
        } catch {
            XCTFail("expected PtpException, got \(error)")
        }
        XCTAssertEqual(try client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID).count, 2)
    }

    func testEventsAndVendorQueueAnnounceNewCapture() throws {
        let server = try DemoPtpServer(initialObjects: 4)
        defer { server.close() }
        server.start()
        let received = Locked<PtpEvent?>(nil)
        let semaphore = DispatchSemaphore(value: 0)
        let client = newClient(server, onEvent: { ev in
            received.set(ev)
            semaphore.signal()
        })
        defer { client.close() }
        try client.connect()
        try client.openSession()
        let newHandle = try server.simulateCapture()
        XCTAssertEqual(semaphore.wait(timeout: .now() + 3), .success, "camera event not delivered")
        guard let event = received.get() else {
            XCTFail("no event")
            return
        }
        XCTAssertEqual(event.code, Ptp.EVENT_OBJECT_ADDED)
        XCTAssertEqual(event.params, [Int64(newHandle)])

        let queued = try client.getNikonEventQueue()
        XCTAssertTrue(queued.contains { $0.code == Ptp.EVENT_OBJECT_ADDED && $0.params.first == Int64(newHandle) })
        let handles = try client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID)
        XCTAssertTrue(handles.contains(newHandle))
        XCTAssertEqual(handles.count, 4 + 1)
    }

    func testEventSocketDropNotifiesListener() throws {
        let server = try DemoPtpServer(initialObjects: 2)
        defer { server.close() }
        server.start()
        let dropped = DispatchSemaphore(value: 0)
        let client = newClient(server, onDisconnect: { _ in dropped.signal() })
        defer { client.close() }
        try client.connect()
        try client.openSession()
        server.forceDisconnectClients()
        XCTAssertEqual(dropped.wait(timeout: .now() + 3), .success, "disconnect not reported")
        do {
            _ = try client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID)
            XCTFail("expected IO error after disconnect")
        } catch {
            // expected
        }
    }
}