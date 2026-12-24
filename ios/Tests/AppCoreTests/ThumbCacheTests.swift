import XCTest
import PTPCore
@testable import AppCore

final class ThumbCacheTests: XCTestCase {
    func testKeyMatchesAndroidFormula() {
        let key = ThumbCache.keyFor(cameraKey: "z50ii-ABC", storageId: 0x00010001, fingerprint: "fp1")
        XCTAssertEqual(key.count, 32)
        XCTAssertEqual(key, String(Sha256.hex("z50ii-ABC|65537|fp1").prefix(32)))
    }

    func testPutGetAndTotalBytes() throws {
        let dir = makeTempDirectory("thumbs")
        let cache = ThumbCache(directory: dir)
        let key = ThumbCache.keyFor(cameraKey: "z50ii-ABC", storageId: 1, fingerprint: "fp")
        XCTAssertNil(cache.get(key: key, large: false))
        XCTAssertNil(cache.get(key: key, large: true))

        let small = cache.put(key: key, large: false, bytes: [0xFF, 0xD8, 0x01, 0x02])
        XCTAssertNotNil(small)
        XCTAssertEqual(small?.lastPathComponent, "\(key)_s.jpg")
        XCTAssertNotNil(cache.get(key: key, large: false))
        XCTAssertNil(cache.get(key: key, large: true))
        XCTAssertEqual(cache.totalBytes(), 4)

        XCTAssertNotNil(cache.put(key: key, large: true, bytes: [0xFF, 0xD8, 0x03]))
        XCTAssertEqual(cache.totalBytes(), 7)
        XCTAssertNotNil(cache.get(key: key, large: true))

        cache.clear()
        XCTAssertEqual(cache.totalBytes(), 0)
        XCTAssertNil(cache.get(key: key, large: false))
        XCTAssertNil(cache.get(key: key, large: true))
    }

    func testEmptyBytesIgnored() {
        let dir = makeTempDirectory("thumbs-empty")
        let cache = ThumbCache(directory: dir)
        XCTAssertNil(cache.put(key: "k", large: false, bytes: []))
        XCTAssertEqual(cache.totalBytes(), 0)
    }
}