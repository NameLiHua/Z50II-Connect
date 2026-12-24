import Foundation

/// Owns the app's visible "文件" directory: Documents/Z50II Connect (excluded from iCloud backup).
final class FileStore {
    let mediaDirectory: URL
    let downloadsDirectory: URL

    init(documentsBase: URL, cachesBase: URL) {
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
}