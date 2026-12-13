import Foundation

/// 已保存的 RTMP 推流目标（密钥单独存 Keychain，不进 UserDefaults）。
struct SavedRTMPTarget: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var name: String
    var server: String
    var note: String
    var group: String
    var updatedAt: Date
}

/// 多目标管理：保存多个平台的推流地址与密钥，支持一键切换。
final class RTMPTargetStore: ObservableObject {
    static let shared = RTMPTargetStore()

    @Published private(set) var targets: [SavedRTMPTarget] = []
    private let defaultsKey = "rtmp.saved-targets"

    private init() { load() }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([SavedRTMPTarget].self, from: data) else {
            return
        }
        targets = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(targets) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    private func keychainAccount(for id: UUID) -> String {
        "rtmp.key.\(id.uuidString)"
    }

    func streamKey(for id: UUID) -> String? {
        KeychainStore.string(for: keychainAccount(for: id))
    }

    func add(name: String, server: String, streamKey: String, note: String = "", group: String = "自定义") -> SavedRTMPTarget {
        let target = SavedRTMPTarget(
            id: UUID(),
            name: name,
            server: server,
            note: note,
            group: group,
            updatedAt: Date()
        )
        targets.insert(target, at: 0)
        saveKey(streamKey, for: target.id)
        persist()
        return target
    }

    func update(_ target: SavedRTMPTarget, name: String, server: String, streamKey: String, note: String, group: String) {
        guard let index = targets.firstIndex(where: { $0.id == target.id }) else { return }
        var updated = target
        updated.name = name
        updated.server = server
        updated.note = note
        updated.group = group
        updated.updatedAt = Date()
        targets[index] = updated
        // 留空表示不修改原密钥。
        if !streamKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            saveKey(streamKey, for: updated.id)
        }
        persist()
    }

    func delete(_ target: SavedRTMPTarget) {
        targets.removeAll { $0.id == target.id }
        try? KeychainStore.delete(keychainAccount(for: target.id))
        persist()
    }

    private func saveKey(_ key: String, for id: UUID) {
        do {
            try KeychainStore.set(key, for: keychainAccount(for: id))
        } catch {
            // Keychain 写入失败不阻塞列表保存，上层会提示。
        }
    }
}
