import Foundation
import Combine
import PTPCore

/// Camera thumbnail/preview loader with disk cache + single-flight dedup. Port of Android `ThumbRepository.kt`.
///
/// All methods are synchronous and may block on the PTP channel, so call them from a background queue.
public final class ThumbService {
    public static let tag = "Thumbs"
    private static let maxFailuresPerKey = 2

    private let connection: ConnectionService
    private let scheduler: PtpScheduler
    public let cache: ThumbCache
    private let log: DiagnosticLog

    private let lock = NSLock()
    private var failures: [String: Int] = [:]
    private var inFlight: [String: Gate] = [:]
    private var cancellables = Set<AnyCancellable>()

    public init(connection: ConnectionService, scheduler: PtpScheduler, cache: ThumbCache, log: DiagnosticLog) {
        self.connection = connection
        self.scheduler = scheduler
        self.cache = cache
        self.log = log
        connection.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] st in
                if case .connected = st { self?.clearFailures() }
            }
            .store(in: &cancellables)
    }

    private final class Gate {
        let condition = NSCondition()
        var done = false
        var url: URL?
    }

    public func keyOf(_ obj: CameraObjectRecord) -> String? {
        guard obj.infoLoaded, !obj.fingerprint.isEmpty else { return nil }
        return ThumbCache.keyFor(cameraKey: obj.cameraKey, storageId: obj.storageId, fingerprint: obj.fingerprint)
    }

    public func cachedSmall(_ obj: CameraObjectRecord) -> URL? {
        guard let key = keyOf(obj) else { return nil }
        return cache.get(key: key, large: false)
    }

    public func cachedLarge(_ obj: CameraObjectRecord) -> URL? {
        guard let key = keyOf(obj) else { return nil }
        return cache.get(key: key, large: true)
    }

    /// Small grid thumbnail: cached → `getThumb` → `getLargeThumbnail` → nil (after 2 failures per key).
    public func smallFile(_ obj: CameraObjectRecord) -> URL? {
        guard let key = keyOf(obj) else { return nil }
        if let hit = cache.get(key: key, large: false) { return hit }
        if failureCount(key) >= ThumbService.maxFailuresPerKey { return nil }
        return singleFlight("s:\(key)") { [weak self] in
            guard let self = self else { return nil }
            if let hit = self.cache.get(key: key, large: false) { return hit }
            var firstError: Error?
            do {
                let bytes = try self.scheduler.submit(priority: PtpScheduler.priorityVisibleThumb) { client in
                    try client.getThumb(obj.handle)
                }.wait()
                if !bytes.isEmpty, let url = self.cache.put(key: key, large: false, bytes: bytes) { return url }
            } catch {
                firstError = error
            }
            do {
                let bytes = try self.scheduler.submit(priority: PtpScheduler.priorityVisibleThumb) { client in
                    try client.getLargeThumbnail(obj.handle)
                }.wait()
                if !bytes.isEmpty, let url = self.cache.put(key: key, large: false, bytes: bytes) { return url }
            } catch {
                if firstError == nil { firstError = error }
            }
            self.bumpFailure(key)
            self.log.w(ThumbService.tag, "缩略图获取失败 handle=\(obj.handle) key=\(key) err=\(firstError?.localizedDescription ?? "empty")")
            return nil
        }
    }

    /// Large preview: cached → `getLargeThumbnail` → `getThumb` → nil.
    public func largeFile(_ obj: CameraObjectRecord) -> URL? {
        guard let key = keyOf(obj) else { return nil }
        if let hit = cache.get(key: key, large: true) { return hit }
        if failureCount(key) >= ThumbService.maxFailuresPerKey { return nil }
        return singleFlight("l:\(key)") { [weak self] in
            guard let self = self else { return nil }
            if let hit = self.cache.get(key: key, large: true) { return hit }
            var firstError: Error?
            do {
                let bytes = try self.scheduler.submit(priority: PtpScheduler.priorityPreview) { client in
                    try client.getLargeThumbnail(obj.handle)
                }.wait()
                if !bytes.isEmpty, let url = self.cache.put(key: key, large: true, bytes: bytes) { return url }
            } catch {
                firstError = error
            }
            do {
                let bytes = try self.scheduler.submit(priority: PtpScheduler.priorityPreview) { client in
                    try client.getThumb(obj.handle)
                }.wait()
                if !bytes.isEmpty, let url = self.cache.put(key: key, large: true, bytes: bytes) { return url }
            } catch {
                if firstError == nil { firstError = error }
            }
            self.bumpFailure(key)
            self.log.w(ThumbService.tag, "大预览获取失败 handle=\(obj.handle) key=\(key) err=\(firstError?.localizedDescription ?? "empty")")
            return nil
        }
    }

    public func clearFailures() {
        lock.lock(); failures.removeAll(); lock.unlock()
    }

    // MARK: - private

    private func failureCount(_ key: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return failures[key] ?? 0
    }

    private func bumpFailure(_ key: String) {
        lock.lock()
        failures[key, default: 0] += 1
        lock.unlock()
    }

    private func singleFlight(_ flightKey: String, _ work: @escaping () -> URL?) -> URL? {
        lock.lock()
        if let existing = inFlight[flightKey] {
            lock.unlock()
            existing.condition.lock()
            while !existing.done { existing.condition.wait() }
            let result = existing.url
            existing.condition.unlock()
            return result
        }
        let gate = Gate()
        inFlight[flightKey] = gate
        lock.unlock()

        let result = work()

        lock.lock()
        inFlight.removeValue(forKey: flightKey)
        lock.unlock()
        gate.condition.lock()
        gate.url = result
        gate.done = true
        gate.condition.broadcast()
        gate.condition.unlock()
        return result
    }
}