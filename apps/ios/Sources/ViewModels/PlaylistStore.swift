import Combine
import Foundation

enum MediaLibraryError: LocalizedError {
    case duplicate(PlaylistItem)
    var errorDescription: String? {
        switch self {
        case .duplicate(let item): return "素材库中已存在相同内容：\(item.displayName)"
        }
    }
}

@MainActor
final class PlaylistStore: ObservableObject {
    @Published private(set) var items: [PlaylistItem] = [] {
        didSet { persistItems() }
    }
    @Published var playbackMode: PlaybackMode = .sequential {
        didSet { UserDefaults.standard.set(playbackMode.rawValue, forKey: Keys.mode) }
    }
    @Published var loops = true {
        didSet { UserDefaults.standard.set(loops, forKey: Keys.loops) }
    }
    @Published var audioMode: UnattendedAudioMode = .original {
        didSet { UserDefaults.standard.set(audioMode.rawValue, forKey: Keys.audioMode) }
    }

    private enum Keys {
        static let items = "unattended.playlist.items"
        static let mode = "unattended.playlist.mode"
        static let loops = "unattended.playlist.loops"
        static let audioMode = "unattended.audio.mode"
    }

    init() {
        try? MediaLibrary.prepare()
        if let data = UserDefaults.standard.data(forKey: Keys.items),
           let saved = try? JSONDecoder().decode([PlaylistItem].self, from: data) {
            items = saved.filter { FileManager.default.fileExists(atPath: $0.localURL.path) }
        }
        if let raw = UserDefaults.standard.string(forKey: Keys.mode), let saved = PlaybackMode(rawValue: raw) {
            playbackMode = saved
        }
        if UserDefaults.standard.object(forKey: Keys.loops) != nil {
            loops = UserDefaults.standard.bool(forKey: Keys.loops)
        }
        if let raw = UserDefaults.standard.string(forKey: Keys.audioMode), let saved = UnattendedAudioMode(rawValue: raw) {
            audioMode = saved
        }
        Task { await backfillMetadata() }
    }

    func importVideo(from url: URL, suggestedName: String) async throws {
        // 走统一入口以同时记录内容指纹，否则这些素材永远无法参与后续的重复检测。
        try await importMedia(from: url, suggestedName: suggestedName, detectDuplicates: true)
    }

    /// 导入通用素材（视频/图片/音频）。detectDuplicates 为真时，哈希命中已有素材则抛错拒绝导入。
    func importMedia(from url: URL, suggestedName: String, detectDuplicates: Bool = true) async throws {
        let hash: String?
        if detectDuplicates {
            hash = await Task.detached(priority: .userInitiated) {
                MediaMetadata.contentHash(for: url)
            }.value
            if let hash, let existing = item(withHash: hash) {
                throw MediaLibraryError.duplicate(existing)
            }
        } else {
            hash = nil
        }
        var item = try await Task.detached(priority: .userInitiated) {
            try MediaLibrary.importMedia(from: url, suggestedName: suggestedName)
        }.value
        if detectDuplicates {
            item.contentHash = hash
        }
        items.append(item)
    }

    func rename(_ item: PlaylistItem, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].displayName = name
    }

    var totalDurationSeconds: Double {
        items.compactMap(\.durationSeconds).reduce(0, +)
    }

    /// 内容哈希相同的重复素材分组（每组 ≥2）。
    var duplicateGroups: [[PlaylistItem]] {
        let groups = Dictionary(grouping: items) { $0.contentHash ?? "" }
        return groups.values.filter { $0.count > 1 && !($0.first?.contentHash?.isEmpty ?? true) }
    }

    func item(withHash hash: String) -> PlaylistItem? {
        items.first { $0.contentHash == hash }
    }

    /// 后台补齐旧素材缺失的分类、时长、大小、哈希（不阻塞界面）。
    func backfillMetadata() async {
        let snapshot = items
        for item in snapshot {
            guard item.fileSize == nil || item.durationSeconds == nil || item.category == nil || item.contentHash == nil else { continue }
            let updated = await Task.detached(priority: .utility) { () -> PlaylistItem in
                var copy = item
                let url = item.localURL
                if copy.category == nil { copy.category = MediaMetadata.category(for: url) }
                if copy.fileSize == nil { copy.fileSize = MediaMetadata.fileSize(for: url) }
                if copy.durationSeconds == nil { copy.durationSeconds = MediaMetadata.durationSeconds(for: url) }
                // 超过 200MB 的素材不在启动时算全文件指纹，避免长时间读盘、发热和掉电。
                if copy.contentHash == nil, let size = copy.fileSize, size <= 200 * 1024 * 1024 {
                    copy.contentHash = MediaMetadata.contentHash(for: url)
                }
                return copy
            }.value
            if let index = items.firstIndex(where: { $0.id == item.id }) {
                items[index] = updated
            }
        }
    }

    func move(fromOffsets: IndexSet, toOffset: Int) {
        items.move(fromOffsets: fromOffsets, toOffset: toOffset)
    }

    func delete(atOffsets: IndexSet) throws {
        let targets = atOffsets.map { items[$0] }
        for item in targets {
            try MediaLibrary.remove(item)
            items.removeAll(where: { $0.id == item.id })
        }
    }

    private func persistItems() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: Keys.items)
    }
}
