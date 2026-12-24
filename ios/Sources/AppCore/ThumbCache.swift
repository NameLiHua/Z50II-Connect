import Foundation
import PTPCore

/// Disk-backed thumbnail cache mirroring Android `ThumbCache.kt`.
/// Directory `Caches/thumbs_v2`; key = first 32 hex chars of SHA-256("cameraKey|storageId|fingerprint").
/// Files: `<key>_s.jpg` (small thumb, ~160px) and `<key>_l.jpg` (large preview, ~1024px).
public final class ThumbCache {
    public static let maxBytes: Int64 = 450 * 1024 * 1024
    public static let pruneTargetBytes: Int64 = 360 * 1024 * 1024
    private static let memoryLimit = 512

    public let directory: URL
    private let lock = NSLock()
    private var memory: [String: URL] = [:]
    private var memoryOrder: [String] = []

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public static func keyFor(cameraKey: String, storageId: Int64, fingerprint: String) -> String {
        String(Sha256.hex("\(cameraKey)|\(storageId)|\(fingerprint)").prefix(32))
    }

    public func fileURL(key: String, large: Bool) -> URL {
        directory.appendingPathComponent("\(key)_\(large ? "l" : "s").jpg")
    }

    /// Returns a cached file (touching its mtime for LRU pruning) or nil.
    public func get(key: String, large: Bool) -> URL? {
        lock.lock(); defer { lock.unlock() }
        let memKey = large ? "l:\(key)" : "s:\(key)"
        if let url = memory[memKey] {
            if let size = fileSize(url), size > 0 {
                touch(memKey, url)
                return url
            }
            memory.removeValue(forKey: memKey)
            memoryOrder.removeAll { $0 == memKey }
        }
        let url = fileURL(key: key, large: large)
        guard let size = fileSize(url), size > 0 else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        remember(memKey, url)
        return url
    }

    /// Writes JPEG bytes atomically (tmp + rename) and returns the final URL.
    @discardableResult
    public func put(key: String, large: Bool, bytes: [UInt8]) -> URL? {
        guard !bytes.isEmpty else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = fileURL(key: key, large: large)
        let tmp = url.appendingPathExtension("tmp")
        do {
            try Data(bytes).write(to: tmp, options: .atomic)
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.moveItem(at: tmp, to: url)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            do {
                try Data(bytes).write(to: url, options: .atomic)
            } catch {
                return nil
            }
        }
        lock.lock()
        remember(large ? "l:\(key)" : "s:\(key)", url)
        lock.unlock()
        return url
    }

    /// Total bytes currently on disk.
    public func totalBytes() -> Int64 {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey], options: []) else {
            return 0
        }
        var total: Int64 = 0
        for item in items {
            if let size = fileSize(item), size > 0 { total += size }
        }
        return total
    }

    /// Drops every cached file and the in-memory index.
    public func clear() {
        lock.lock(); defer { lock.unlock() }
        memory.removeAll()
        memoryOrder.removeAll()
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: []) {
            for item in items { try? fm.removeItem(at: item) }
        }
    }

    /// When the total exceeds 450 MB, removes the least recently used files until the cache is back under 360 MB.
    public func maybePrune() {
        guard totalBytes() > ThumbCache.maxBytes else { return }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: []) else {
            return
        }
        let sorted = items.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
        var remaining = totalBytes()
        for item in sorted {
            if remaining <= ThumbCache.pruneTargetBytes { break }
            let size = fileSize(item) ?? 0
            if (try? fm.removeItem(at: item)) != nil { remaining -= size }
        }
    }

    public func delete(key: String, large: Bool) {
        lock.lock(); defer { lock.unlock() }
        let memKey = large ? "l:\(key)" : "s:\(key)"
        memory.removeValue(forKey: memKey)
        memoryOrder.removeAll { $0 == memKey }
        try? FileManager.default.removeItem(at: fileURL(key: key, large: large))
    }

    // MARK: - private

    private func fileSize(_ url: URL) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return (attrs[.size] as? NSNumber)?.int64Value
    }

    private func touch(_ memKey: String, _ url: URL) {
        memory[memKey] = url
        memoryOrder.removeAll { $0 == memKey }
        memoryOrder.append(memKey)
    }

    private func remember(_ memKey: String, _ url: URL) {
        memory[memKey] = url
        memoryOrder.removeAll { $0 == memKey }
        memoryOrder.append(memKey)
        while memoryOrder.count > ThumbCache.memoryLimit {
            let evicted = memoryOrder.removeFirst()
            memory.removeValue(forKey: evicted)
        }
    }
}