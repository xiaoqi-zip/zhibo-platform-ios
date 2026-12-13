import Foundation

struct MediaLibrary {
    static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ImportedVideos", isDirectory: true)
    }()

    static func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = directory
        try? target.setResourceValues(values)
    }

    static func importVideo(from sourceURL: URL, suggestedName: String) throws -> PlaylistItem {
        try prepare()
        let id = UUID()
        let pathExtension = sourceURL.pathExtension.isEmpty ? "mov" : sourceURL.pathExtension.lowercased()
        let fileName = "\(id.uuidString).\(pathExtension)"
        let destination = directory.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: sourceURL, to: destination)
        let size = MediaMetadata.fileSize(for: destination)
        let duration = MediaMetadata.durationSeconds(for: destination)
        let category = MediaMetadata.category(for: destination)
        return PlaylistItem(
            id: id, displayName: suggestedName, fileName: fileName,
            fileSize: size, durationSeconds: duration, category: category
        )
    }

    /// 通用素材导入（视频/图片/音频），自动填充分类、大小、时长。
    static func importMedia(from sourceURL: URL, suggestedName: String) throws -> PlaylistItem {
        try prepare()
        let id = UUID()
        let pathExtension = sourceURL.pathExtension.isEmpty ? "bin" : sourceURL.pathExtension.lowercased()
        let fileName = "\(id.uuidString).\(pathExtension)"
        let destination = directory.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: sourceURL, to: destination)
        let size = MediaMetadata.fileSize(for: destination)
        let duration = MediaMetadata.durationSeconds(for: destination)
        let category = MediaMetadata.category(for: destination)
        return PlaylistItem(
            id: id, displayName: suggestedName, fileName: fileName,
            fileSize: size, durationSeconds: duration, category: category
        )
    }

    static func contentHash(for item: PlaylistItem) -> String? {
        MediaMetadata.contentHash(for: item.localURL)
    }

    static func remove(_ item: PlaylistItem) throws {
        let url = item.localURL
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
