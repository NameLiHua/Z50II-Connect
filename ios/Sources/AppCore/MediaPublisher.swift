import Foundation
import PTPCore

/// Publishes a verified `.part` file into `Documents/Z50II Connect/<Pictures|Movies|Downloads>/`.
/// iOS counterpart of Android `MediaPublisher` (which targets MediaStore): files are written atomically
/// and the stored URIs are Documents-relative so "Files" app sees them and container path changes are safe.
public enum MediaPublisher {
    public static func topDirectory(ext: String) -> String {
        let relative = MediaKinds.relativeDir(ext)
        let top = relative.split(separator: "/").first.map(String.init) ?? "Downloads"
        return top.isEmpty ? "Downloads" : top
    }

    public static func publish(partFile: URL, filename: String, ext: String,
                               documentsBase: URL, mediaRoot: URL, nowMs: Int64) throws -> String {
        let fm = FileManager.default
        let dir = mediaRoot.appendingPathComponent(topDirectory(ext: ext), isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeName = uniqueName(dir: dir, filename: filename, ext: ext, nowMs: nowMs)
        let dest = dir.appendingPathComponent(safeName)
        let tmp = dir.appendingPathComponent(".\(UUID().uuidString).tmp")
        do {
            try fm.copyItem(at: partFile, to: tmp)
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.moveItem(at: tmp, to: dest)
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
        let base = documentsBase.standardizedFileURL.path
        let p = dest.standardizedFileURL.path
        if p.hasPrefix(base + "/") { return String(p.dropFirst(base.count + 1)) }
        return p
    }

    private static func uniqueName(dir: URL, filename: String, ext: String, nowMs: Int64) -> String {
        let fm = FileManager.default
        let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackExt = ext.isEmpty ? "bin" : ext.lowercased()
        let baseName = trimmed.isEmpty ? "Z50II_\(nowMs)" : trimmed
        if !fm.fileExists(atPath: dir.appendingPathComponent(baseName).path) { return baseName }
        let ns = baseName as NSString
        let stem = ns.deletingPathExtension
        let suffix = ns.pathExtension.isEmpty ? fallbackExt : ns.pathExtension
        var i = 1
        while i < 10_000 {
            let candidate = "\(stem) (\(i)).\(suffix)"
            if !fm.fileExists(atPath: dir.appendingPathComponent(candidate).path) { return candidate }
            i += 1
        }
        return "\(stem)_\(nowMs).\(suffix)"
    }
}