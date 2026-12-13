import Foundation

/// 清理应用缓存：tmp 目录、Library/Caches、URLCache。不影响 Documents（含日志与录制）。
enum CacheCleaner {
    static func currentSizeBytes() -> Int64 {
        var total: Int64 = 0
        let fm = FileManager.default
        let targets = cacheDirectories()
        for url in targets {
            total += sizeOfDirectory(at: url)
        }
        total += Int64(URLCache.shared.currentDiskUsage)
        return total
    }

    /// 清理缓存并返回清理前的字节数。
    @discardableResult
    static func clear() -> Int64 {
        let before = currentSizeBytes()
        let fm = FileManager.default
        for url in cacheDirectories() {
            guard let names = try? fm.contentsOfDirectory(atPath: url.path) else { continue }
            for name in names {
                let item = url.appendingPathComponent(name)
                try? fm.removeItem(at: item)
            }
        }
        URLCache.shared.removeAllCachedResponses()
        return before
    }

    static var humanReadableSize: String {
        let bytes = currentSizeBytes()
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - Private

    private static func cacheDirectories() -> [URL] {
        let fm = FileManager.default
        var urls: [URL] = []
        if let cache = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            urls.append(cache)
        }
        urls.append(URL(fileURLWithPath: NSTemporaryDirectory()))
        return urls
    }

    private static func sizeOfDirectory(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
