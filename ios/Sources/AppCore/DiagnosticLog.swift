import Foundation

/// Rolling on-device diagnostic log. Port of app/.../data/DiagnosticLog.kt.
/// Redacted by construction: callers only pass event summaries, errors and addresses.
public final class DiagnosticLog {
    private let fileURL: URL
    private let lock = NSLock()
    private let enabled: () -> Bool
    private let formatter: DateFormatter

    public init(fileURL: URL, enabled: @escaping () -> Bool = { true }) {
        self.fileURL = fileURL
        self.enabled = enabled
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM-dd HH:mm:ss.SSS"
        self.formatter = f
    }

    public func i(_ tag: String, _ message: String) { write("I", tag, message) }
    public func w(_ tag: String, _ message: String) { write("W", tag, message) }

    public func e(_ tag: String, _ message: String, _ error: Error? = nil) {
        let detail: String
        if let error = error {
            detail = "\(message) | \(String(describing: type(of: error))): \(error.localizedDescription)"
        } else {
            detail = message
        }
        write("E", tag, detail)
    }

    private func write(_ level: String, _ tag: String, _ message: String) {
        guard enabled() else { return }
        lock.lock()
        defer { lock.unlock() }
        do {
            let line = "\(formatter.string(from: Date())) \(level)/\(tag) \(message)\n"
            let fm = FileManager.default
            if !fm.fileExists(atPath: fileURL.path) {
                try line.write(to: fileURL, atomically: true, encoding: .utf8)
                return
            }
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            _ = try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
            let size = (try? fm.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
            if size > 300_000 {
                let content = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
                let lines = content.components(separatedBy: "\n").filter { !$0.isEmpty }
                let kept = Array(lines.suffix(1500)).joined(separator: "\n") + "\n"
                try kept.write(to: fileURL, atomically: true, encoding: .utf8)
            }
        } catch {
            // Best effort: never let diagnostics break the app.
        }
    }

    public func readTail(maxLines: Int = 300) -> String {
        lock.lock()
        defer { lock.unlock() }
        do {
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return "暂无诊断日志" }
            let content = try String(contentsOf: fileURL, encoding: .utf8)
            let lines = content.components(separatedBy: "\n").filter { !$0.isEmpty }
            let tail = Array(lines.suffix(maxLines)).joined(separator: "\n")
            return tail.isEmpty ? "暂无诊断日志" : tail
        } catch {
            return "读取日志失败：\(error.localizedDescription)"
        }
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? "".write(to: fileURL, atomically: true, encoding: .utf8)
    }

    public var sizeBytes: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
    }
}