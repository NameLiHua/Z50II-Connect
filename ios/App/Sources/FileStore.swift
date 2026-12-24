import Foundation

/// Owns the app's visible "文件" directory: Documents/Z50II Connect (excluded from iCloud backup).
/// Media URIs stored in SQLite are paths relative to the Documents container so they survive
/// container path changes between installs/updates.
final class FileStore {
    let documentsBase: URL
    let mediaDirectory: URL
    let downloadsDirectory: URL

    init(documentsBase: URL, cachesBase: URL) {
        self.documentsBase = documentsBase
        let fm = FileManager.default
        var media = documentsBase.appendingPathComponent("Z50II Connect", isDirectory: true)
        try? fm.createDirectory(at: media, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? media.setResourceValues(values)
        mediaDirectory = media

        let downloads = cachesBase.appendingPathComponent("downloads", isDirectory: true)
        try? fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        downloadsDirectory = downloads
    }

    /// Path relative to Documents (e.g. "Z50II Connect/Pictures/DSC_0051.JPG").
    func relativePath(of url: URL) -> String {
        let base = documentsBase.standardizedFileURL.path
        let p = url.standardizedFileURL.path
        if p.hasPrefix(base + "/") { return String(p.dropFirst(base.count + 1)) }
        return p
    }

    /// Resolves a stored media URI (Documents-relative path; tolerates legacy absolute/file:// values).
    func resolve(mediaUri: String) -> URL {
        if mediaUri.hasPrefix("file://"), let url = URL(string: mediaUri) {
            return url
        }
        if mediaUri.hasPrefix("/") {
            return URL(fileURLWithPath: mediaUri)
        }
        return documentsBase.appendingPathComponent(mediaUri)
    }
}