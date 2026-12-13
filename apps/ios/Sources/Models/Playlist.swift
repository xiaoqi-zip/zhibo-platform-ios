import Foundation

struct PlaylistItem: Codable, Identifiable, Hashable {
    let id: UUID
    var displayName: String
    let fileName: String
    let createdAt: Int64
    var fileSize: Int64?
    var durationSeconds: Double?
    var category: MediaCategory?
    var contentHash: String?

    init(
        id: UUID = UUID(),
        displayName: String,
        fileName: String,
        createdAt: Int64 = Date().unixMilliseconds,
        fileSize: Int64? = nil,
        durationSeconds: Double? = nil,
        category: MediaCategory? = nil,
        contentHash: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.fileName = fileName
        self.createdAt = createdAt
        self.fileSize = fileSize
        self.durationSeconds = durationSeconds
        self.category = category
        self.contentHash = contentHash
    }

    var localURL: URL {
        MediaLibrary.directory.appendingPathComponent(fileName)
    }

    /// 优先用已存分类，缺失则按扩展名现算。
    var resolvedCategory: MediaCategory {
        category ?? MediaMetadata.category(for: localURL)
    }

    var readableDuration: String { MediaMetadata.readableDuration(durationSeconds) }
    var readableSize: String { MediaMetadata.readableSize(fileSize) }
}

enum PlaybackMode: String, Codable, CaseIterable, Identifiable {
    case sequential
    case random

    var id: String { rawValue }
    var title: String { self == .sequential ? "顺序播放" : "随机播放" }
}

enum UnattendedAudioMode: String, Codable, CaseIterable, Identifiable {
    case original
    case ttsPriority

    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "视频原声"
        case .ttsPriority: return "TTS 优先替换"
        }
    }

    var detail: String {
        switch self {
        case .original: return "推送视频原声；收到 TTS 时不混入，避免虚假声称混音。"
        case .ttsPriority: return "TTS 解码期间丢弃原声 PCM 帧，改推 TTS；结束后恢复原声。"
        }
    }
}

struct PlaylistSequencer {
    private var hasStarted = false
    private var currentIndex: Int?
    private var pendingRandomIndices: [Int] = []

    mutating func nextIndex(
        itemCount: Int,
        mode: PlaybackMode,
        loop: Bool,
        randomPick: (Int) -> Int = { upperBound in Int.random(in: 0..<upperBound) }
    ) -> Int? {
        guard itemCount > 0 else {
            reset()
            return nil
        }
        switch mode {
        case .sequential:
            if !hasStarted {
                hasStarted = true
                currentIndex = 0
                return 0
            }
            let next = (currentIndex ?? -1) + 1
            if next < itemCount {
                currentIndex = next
                return next
            }
            guard loop else { return nil }
            currentIndex = 0
            return 0
        case .random:
            if pendingRandomIndices.isEmpty {
                guard loop || !hasStarted else { return nil }
                pendingRandomIndices = Array(0..<itemCount)
                if let currentIndex, pendingRandomIndices.count > 1 {
                    pendingRandomIndices.removeAll(where: { $0 == currentIndex })
                }
            }
            let pick = min(max(randomPick(pendingRandomIndices.count), 0), pendingRandomIndices.count - 1)
            let next = pendingRandomIndices.remove(at: pick)
            currentIndex = next
            hasStarted = true
            return next
        }
    }

    mutating func reset() {
        hasStarted = false
        currentIndex = nil
        pendingRandomIndices = []
    }
}
