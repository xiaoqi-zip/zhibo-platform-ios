import Combine
import Foundation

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
    }

    func importVideo(from url: URL, suggestedName: String) async throws {
        let item = try await Task.detached(priority: .userInitiated) {
            try MediaLibrary.importVideo(from: url, suggestedName: suggestedName)
        }.value
        items.append(item)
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
