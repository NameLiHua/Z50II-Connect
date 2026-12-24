import XCTest
@testable import PTPCore

final class TransferLogicTests: XCTestCase {

    private func meta(
        _ handle: Int,
        _ name: String,
        size: Int64 = 1_000,
        protected: Bool = true,
        format: Int = 0
    ) -> ObjectMeta {
        ObjectMeta(
            storageId: 1,
            handle: handle,
            filename: name,
            formatCode: format,
            size: size,
            protection: protected ? 1 : 0
        )
    }

    func testKindsAndFilters() {
        XCTAssertEqual(MediaKinds.kindOf("JPG"), .image)
        XCTAssertEqual(MediaKinds.kindOf("HEIF"), .image)
        XCTAssertEqual(MediaKinds.kindOf("NEF"), .image)
        XCTAssertEqual(MediaKinds.kindOf("MOV"), .video)
        XCTAssertEqual(MediaKinds.kindOf("MP4"), .video)
        XCTAssertEqual(MediaKinds.extensionOf("clip", 0x300B), "MOV")
        XCTAssertTrue(TransferFormat.jpeg.accepts(.image, "JPG"))
        XCTAssertTrue(TransferFormat.jpeg.accepts(.image, "HEIF"))
        XCTAssertFalse(TransferFormat.jpeg.accepts(.image, "NEF"))
        XCTAssertTrue(TransferFormat.raw.accepts(.image, "NEF"))
        XCTAssertFalse(TransferFormat.raw.accepts(.image, "JPG"))
        XCTAssertTrue(TransferFormat.all.accepts(.image, "JPG"))
        // Videos are never auto-transferred by the photo format filter.
        XCTAssertFalse(TransferFormat.all.accepts(.video, "MOV"))
        XCTAssertEqual(MediaKinds.relativeDir("MOV"), "Movies/Z50II Connect")
        XCTAssertEqual(MediaKinds.relativeDir("JPG"), "Pictures/Z50II Connect")
        XCTAssertEqual(MediaKinds.relativeDir("NEF"), "Download/Z50II Connect/RAW")
        XCTAssertEqual(MediaKinds.mediaStoreCollection("MOV"), .video)
        XCTAssertEqual(MediaKinds.mimeType("MOV"), "video/quicktime")
    }

    func testFingerprintsIgnoreHandleButDetectRenameOrResize() {
        let a = meta(1, "DSC_0001.JPG", size: 500)
        let b = meta(99, "DSC_0001.JPG", size: 500)
        let renamed = meta(1, "DSC_0002.JPG", size: 500)
        let resized = meta(1, "DSC_0001.JPG", size: 501)
        XCTAssertEqual(a.fingerprint, b.fingerprint)
        XCTAssertNotEqual(a.fingerprint, renamed.fingerprint)
        XCTAssertNotEqual(a.fingerprint, resized.fingerprint)
        XCTAssertEqual(a.fingerprint.count, 32)
    }

    func testLockedPlannerBaselineAndImportModes() {
        let p1 = meta(1, "DSC_0001.JPG", size: 100)
        let p2 = meta(2, "DSC_0002.NEF", size: 200)
        let p3 = meta(3, "DSC_0003.MOV", size: 300)
        let unprotected = meta(4, "DSC_0004.JPG", size: 400, protected: false)
        let protectedList = [p1, p2, p3]

        // First run with switch OFF: record baseline, transfer nothing.
        let first = LockedPlanner.plan(
            protectedObjects: protectedList,
            existingBaseline: [],
            baselineInitialized: false,
            importPreviouslyLocked: false,
            importedFingerprints: [],
            format: .all
        )
        XCTAssertEqual(Set(first.baselineToRecord), Set([p1.fingerprint, p2.fingerprint, p3.fingerprint]))
        XCTAssertTrue(first.toTransfer.isEmpty)
        XCTAssertTrue(first.baselineApplied)
        XCTAssertEqual(!first.baselineToRecord.contains(unprotected.fingerprint), true)

        // Second run with switch OFF: baseline items skipped, only new protected item transferred.
        let p4 = meta(5, "DSC_0005.JPG", size: 500)
        let second = LockedPlanner.plan(
            protectedObjects: protectedList + [p4],
            existingBaseline: Set(first.baselineToRecord),
            baselineInitialized: true,
            importPreviouslyLocked: false,
            importedFingerprints: [],
            format: .all
        )
        XCTAssertEqual(second.toTransfer, [p4])
        XCTAssertEqual(second.skippedByBaseline, 2)
        XCTAssertEqual(second.skippedByFormat, 1)
        XCTAssertTrue(second.baselineToRecord.isEmpty)

        // Switch ON: ignore baseline, transfer everything not imported (photos only by default).
        let imported: Set<String> = [p1.fingerprint]
        let on = LockedPlanner.plan(
            protectedObjects: protectedList + [p4],
            existingBaseline: Set(first.baselineToRecord),
            baselineInitialized: true,
            importPreviouslyLocked: true,
            importedFingerprints: imported,
            format: .all
        )
        XCTAssertEqual(Set(on.toTransfer), Set([p2, p4]))
        XCTAssertEqual(on.skippedImported, 1)
        XCTAssertEqual(on.skippedByFormat, 1) // MOV skipped while includeVideos=false

        // include locked videos when format is ALL.
        let onVideo = LockedPlanner.plan(
            protectedObjects: protectedList + [p4],
            existingBaseline: [],
            baselineInitialized: false,
            importPreviouslyLocked: true,
            importedFingerprints: imported,
            format: .all,
            includeVideos: true
        )
        XCTAssertEqual(Set(onVideo.toTransfer), Set([p2, p3, p4]))
        XCTAssertTrue(onVideo.baselineToRecord.isEmpty)

        // Locked videos are treated like photos: a photo-only format (JPEG) must not block them.
        let onJpeg = LockedPlanner.plan(
            protectedObjects: protectedList + [p4],
            existingBaseline: [],
            baselineInitialized: true,
            importPreviouslyLocked: true,
            importedFingerprints: [],
            format: .jpeg,
            includeVideos: true
        )
        XCTAssertEqual(Set(onJpeg.toTransfer), Set([p1, p3, p4]))
        XCTAssertEqual(onJpeg.skippedByFormat, 1)

        // Already queued fingerprint is not queued twice.
        let dedup = LockedPlanner.plan(
            protectedObjects: protectedList,
            existingBaseline: [],
            baselineInitialized: true,
            importPreviouslyLocked: true,
            importedFingerprints: [],
            format: .all,
            alreadyQueuedFingerprints: [p1.fingerprint]
        )
        XCTAssertFalse(dedup.toTransfer.contains(where: { $0.fingerprint == p1.fingerprint }))
        XCTAssertTrue(dedup.toTransfer.contains(where: { $0.fingerprint == p2.fingerprint }))
    }

    func testChunkPolicyGrowsAndShrinksWithinBounds() {
        let p = ChunkPolicy()
        XCTAssertEqual(p.currentBytes, 1 << 20)
        p.onNetworkFailure()
        XCTAssertEqual(p.currentBytes, 512 << 10)
        p.onNetworkFailure()
        XCTAssertEqual(p.currentBytes, 256 << 10)
        for _ in 0..<20 { p.onNetworkFailure() }
        XCTAssertTrue(p.currentBytes >= 64 << 10)
        for _ in 0..<3 { p.onChunkSuccess() }
        XCTAssertTrue(p.currentBytes >= 128 << 10)
        for _ in 0..<30 { for _ in 0..<3 { p.onChunkSuccess() } }
        XCTAssertEqual(p.currentBytes, 4 << 20)
    }

    func testRetryPolicyIsBounded() {
        XCTAssertTrue(RetryPolicy.canRetry(0))
        XCTAssertTrue(RetryPolicy.canRetry(4))
        XCTAssertFalse(RetryPolicy.canRetry(5))
        XCTAssertEqual(RetryPolicy.backoffMs(1), 1_000)
        XCTAssertEqual(RetryPolicy.backoffMs(9), 8_000)
    }

    func testValidatorChecksSignaturesAndSize() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("z50ii-validator-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        func write(_ name: String, _ bytes: [UInt8]) throws -> URL {
            let url = dir.appendingPathComponent(name)
            try Data(bytes).write(to: url)
            return url
        }
        func size(_ url: URL) -> Int64 {
            ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        }

        let jpg = try write("ok.jpg", [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 0xFF, 0xD9])
        XCTAssertTrue(MediaValidator.validate(fileURL: jpg, ext: "JPG", expectedSize: size(jpg)).ok)
        XCTAssertFalse(MediaValidator.validate(fileURL: jpg, ext: "JPG", expectedSize: size(jpg) + 1).ok)
        let badJpg = try write("bad.jpg", [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])
        let v = MediaValidator.validate(fileURL: badJpg, ext: "JPG", expectedSize: size(badJpg))
        XCTAssertTrue(v.sizeOk)
        XCTAssertFalse(v.headerOk) // missing EOI
        let badHeader = try write("bad2.jpg", [1, 2, 3, 4, 0xFF, 0xD9])
        XCTAssertFalse(MediaValidator.validate(fileURL: badHeader, ext: "JPG", expectedSize: size(badHeader)).ok)

        let nef = try write("a.nef", [0x49, 0x49, 0x2A, 0x00, 8, 0, 0, 0, 1, 2])
        XCTAssertTrue(MediaValidator.validate(fileURL: nef, ext: "NEF", expectedSize: size(nef)).ok)
        let nefBad = try write("b.nef", [0x4D, 0x4D, 0x00, 0x2A, 0, 0, 0, 8])
        XCTAssertTrue(MediaValidator.validate(fileURL: nefBad, ext: "NEF", expectedSize: size(nefBad)).ok)

        let heif = try write("a.heif", [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63, 1, 2])
        XCTAssertTrue(MediaValidator.validate(fileURL: heif, ext: "HEIF", expectedSize: size(heif)).ok)

        let mov = try write("a.mov", [0, 0, 0, 0x14, 0x66, 0x74, 0x79, 0x70, 0x71, 0x74, 0x20, 0x20, 1])
        XCTAssertTrue(MediaValidator.validate(fileURL: mov, ext: "MOV", expectedSize: size(mov)).ok)
        let empty = try write("empty.mov", [])
        XCTAssertFalse(MediaValidator.validate(fileURL: empty, ext: "MOV", expectedSize: 0).ok)

        let text = "hello-z50ii"
        let hashURL = try write("hash.txt", Array(text.utf8))
        XCTAssertEqual(Sha256.hex(text), try Sha256.ofFile(hashURL))
    }
}