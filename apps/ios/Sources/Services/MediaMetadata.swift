import AVFoundation
import CryptoKit
import UIKit

/// 素材类型分类，按扩展名判定。
enum MediaCategory: String, Codable, CaseIterable, Identifiable {
    case video
    case image
    case audio
    case other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .video: return "视频"
        case .image: return "图片"
        case .audio: return "音频"
        case .other: return "其他"
        }
    }
    var systemImage: String {
        switch self {
        case .video: return "film"
        case .image: return "photo"
        case .audio: return "waveform"
        case .other: return "doc"
        }
    }
}

/// 素材元数据工具：分类、时长、缩略图、内容哈希。耗时操作需在后台调用。
enum MediaMetadata {
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "avi", "mkv", "flv", "ts", "webm"]
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "heic", "webp", "bmp"]
    static let audioExtensions: Set<String> = ["mp3", "aac", "m4a", "wav", "flac", "ogg", "caf"]

    static func category(for url: URL) -> MediaCategory {
        let ext = url.pathExtension.lowercased()
        if videoExtensions.contains(ext) { return .video }
        if imageExtensions.contains(ext) { return .image }
        if audioExtensions.contains(ext) { return .audio }
        return .other
    }

    static func durationSeconds(for url: URL) -> Double? {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) { return nil }
        let asset = AVURLAsset(url: url)
        let seconds = CMTimeGetSeconds(asset.duration)
        guard seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }

    static func fileSize(for url: URL) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64 else { return nil }
        return size
    }

    /// 生成缩略图：视频取首帧，图片直接解码，音频返回 nil。
    static func thumbnail(for url: URL, maxPixel: CGFloat = 320) -> UIImage? {
        let cat = category(for: url)
        switch cat {
        case .image:
            return UIImage(contentsOfFile: url.path)
        case .video:
            let asset = AVURLAsset(url: url)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: maxPixel, height: maxPixel)
            if let cg = try? gen.copyCGImage(at: .zero, actualTime: nil) {
                return UIImage(cgImage: cg)
            }
            return nil
        case .audio, .other:
            return nil
        }
    }

    /// 全文件 SHA256，用于重复检测。大文件耗时，应后台调用。
    static func contentHash(for url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = (try? handle.read(upToCount: 1024 * 1024)) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func readableDuration(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "--:--" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    static func readableSize(_ bytes: Int64?) -> String {
        guard let bytes else { return "未知大小" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
