import XCTest
@testable import AppCore

final class AppDatabaseTests: XCTestCase {
    func testCreatesAllSevenTables() throws {
        let db = try AppDatabase.inMemory()
        XCTAssertEqual(try db.tableNames(), [
            "camera_objects", "cameras", "import_ledger", "live_seen",
            "locked_baseline", "locked_card_state", "transfer_tasks",
        ])
        XCTAssertEqual(try db.userVersion(), 2)
    }

    func testColumnsMatchAndroidSchema() throws {
        let db = try AppDatabase.inMemory()
        XCTAssertEqual(try db.columnNames("cameras"),
                       ["cameraKey", "name", "lastHost", "lastPort", "lastTopology", "lastConnectedAt"])
        XCTAssertEqual(try db.columnNames("camera_objects"), [
            "cameraKey", "storageId", "handle", "filename", "ext", "format", "kind", "size",
            "width", "height", "protection", "captureTimeMs", "captureDate", "thumbSize",
            "infoLoaded", "fingerprint", "imported", "importedSha256", "updatedAt",
        ])
        XCTAssertEqual(try db.columnNames("locked_baseline"),
                       ["cameraKey", "cardKey", "fingerprint", "createdAt"])
        XCTAssertEqual(try db.columnNames("locked_card_state"),
                       ["cameraKey", "cardKey", "initialized", "updatedAt"])
        XCTAssertEqual(try db.columnNames("import_ledger"),
                       ["cameraKey", "fingerprint", "sha256", "filename", "size", "mediaUri", "importedAt"])
        XCTAssertEqual(try db.columnNames("live_seen"),
                       ["cameraKey", "storageId", "handle", "seenAt"])
        XCTAssertEqual(try db.columnNames("transfer_tasks"), [
            "id", "cameraKey", "storageId", "handle", "filename", "ext", "kind", "format",
            "totalBytes", "committedOffset", "chunkBytes", "status", "attempts", "error",
            "remoteFingerprint", "priority", "mode", "mediaUri", "deleteAfterTransfer",
            "deleteDone", "deleteError", "createdAt", "updatedAt",
        ])
    }

    func testTransferTaskDefaults() throws {
        let db = try AppDatabase.inMemory()
        try db.execute("""
            INSERT INTO transfer_tasks (cameraKey, storageId, handle, filename, ext, kind, format,
                                        totalBytes, remoteFingerprint, createdAt, updatedAt)
            VALUES ('z50ii-A', 65537, 51, 'DSC_0051.JPG', 'JPG', 'IMAGE', 14337, 210000, 'fp', 1, 1)
            """)
        XCTAssertEqual(try db.scalarString("SELECT status FROM transfer_tasks WHERE handle = 51"), "QUEUED")
        XCTAssertEqual(try db.scalarInt("SELECT chunkBytes FROM transfer_tasks WHERE handle = 51"), 1048576)
        XCTAssertEqual(try db.scalarInt("SELECT committedOffset FROM transfer_tasks WHERE handle = 51"), 0)
        XCTAssertEqual(try db.scalarString("SELECT mode FROM transfer_tasks WHERE handle = 51"), "BROWSE")
        XCTAssertEqual(try db.scalarInt("SELECT COUNT(*) FROM transfer_tasks WHERE status IN ('QUEUED','PARTIAL','WAITING_RETRY','VERIFYING')"), 1)
    }

    func testCameraUpsertAndOrder() throws {
        let db = try AppDatabase.inMemory()
        try db.upsertCamera(CameraRecord(cameraKey: "z50ii-A", name: "NIKON Z 50II", lastHost: "192.168.43.100",
                                         lastPort: 15740, lastTopology: "HOTSPOT", lastConnectedAt: 100))
        try db.upsertCamera(CameraRecord(cameraKey: "z50ii-B", name: "NIKON Z 50II", lastHost: "192.168.1.1",
                                         lastPort: 15740, lastTopology: "AP", lastConnectedAt: 200))
        var all = try db.allCameras()
        XCTAssertEqual(all.map { $0.cameraKey }, ["z50ii-B", "z50ii-A"])

        try db.upsertCamera(CameraRecord(cameraKey: "z50ii-A", name: "NIKON Z 50II", lastHost: "10.0.0.5",
                                         lastPort: 15740, lastTopology: "HOTSPOT", lastConnectedAt: 300))
        all = try db.allCameras()
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all.first?.cameraKey, "z50ii-A")
        XCTAssertEqual(all.first?.lastHost, "10.0.0.5")
        XCTAssertEqual(try db.camera(key: "z50ii-B")?.lastTopology, "AP")
        XCTAssertNil(try db.camera(key: "missing"))
    }

    func testObjectUpsertRoundTrip() throws {
        let db = try AppDatabase.inMemory()
        try db.upsertObject(CameraObjectRecord(
            cameraKey: "z50ii-A", storageId: 65537, handle: 51, filename: "DSC_0051.JPG", ext: "JPG",
            format: 14337, kind: "IMAGE", size: 210000, width: 5568, height: 3712, protection: 0,
            captureTimeMs: 1_700_000_000_000, captureDate: "20261124T101010", thumbSize: 8200,
            infoLoaded: true, fingerprint: "DSC_0051.JPG|210000", imported: false, importedSha256: nil, updatedAt: 10
        ))
        try db.upsertObject(CameraObjectRecord(
            cameraKey: "z50ii-A", storageId: 65537, handle: 12, filename: "DSC_0012.NEF", ext: "NEF",
            format: 14338, kind: "IMAGE", size: 680000, protection: 1, captureTimeMs: nil,
            infoLoaded: true, fingerprint: "DSC_0012.NEF|680000", imported: true, importedSha256: "abc123", updatedAt: 11
        ))
        let objects = try db.cameraObjects(cameraKey: "z50ii-A")
        XCTAssertEqual(objects.map { $0.handle }, [12, 51])
        let nef = objects[0]
        XCTAssertEqual(nef.kind, "IMAGE")
        XCTAssertNil(nef.captureTimeMs)
        XCTAssertTrue(nef.imported)
        XCTAssertEqual(nef.importedSha256, "abc123")
        XCTAssertEqual(nef.protection, 1)
        let jpg = objects[1]
        XCTAssertEqual(jpg.captureTimeMs, 1_700_000_000_000)
        XCTAssertFalse(jpg.imported)
        XCTAssertNil(jpg.importedSha256)
        XCTAssertEqual(try db.objectCount(cameraKey: "z50ii-A"), 2)
        XCTAssertEqual(try db.objectCount(cameraKey: "other"), 0)
    }

    func testFileBackedDatabasePersists() throws {
        let dir = makeTempDirectory()
        let path = dir.appendingPathComponent("z50ii.sqlite").path
        do {
            let db = try AppDatabase(path: path)
            try db.upsertCamera(CameraRecord(cameraKey: "z50ii-A", name: "N", lastConnectedAt: 1))
        }
        let reopened = try AppDatabase(path: path)
        XCTAssertEqual(try reopened.allCameras().count, 1)
        XCTAssertEqual(try reopened.tableNames().count, 7)
    }
}