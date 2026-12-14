import Foundation

/// 设置模板 / 场景预设：把当前所有 UserDefaults 持久化的设置打包成可保存、切换、导入导出的快照。
/// 密钥（Keychain）不会进入快照，导出文件不包含任何密码。
struct SettingsTemplate: Identifiable, Codable, Equatable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case template
        case scene
        var id: String { rawValue }
        var title: String {
            switch self {
            case .template: return "设置模板"
            case .scene: return "场景预设"
            }
        }
    }

    var id: UUID
    var name: String
    var kind: Kind
    var createdAt: Date
    /// plist 序列化后的键值对二进制数据。
    var data: Data
}

final class SettingsTemplateStore: ObservableObject {
    static let shared = SettingsTemplateStore()

    @Published private(set) var templates: [SettingsTemplate] = []

    private let listKey = "settings.templates.list"
    /// 快照只取这些前缀；排除模板列表自身，避免应用模板时把列表覆盖掉。
    private let includedPrefixes = ["live.", "settings.", "app.pref."]

    private init() { load() }

    // MARK: - 读写列表

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: listKey),
              let decoded = try? JSONDecoder().decode([SettingsTemplate].self, from: data) else {
            return
        }
        templates = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(templates) {
            UserDefaults.standard.set(data, forKey: listKey)
        }
    }

    // MARK: - 快照

    func snapshot(name: String, kind: SettingsTemplate.Kind) -> SettingsTemplate {
        let all = UserDefaults.standard.dictionaryRepresentation()
        let filtered = all.filter { key, _ in
            guard includedPrefixes.contains(where: { key.hasPrefix($0) }) else { return false }
            return key != listKey
        }
        let data = (try? PropertyListSerialization.data(
            fromPropertyList: filtered, format: .binary, options: 0
        )) ?? Data()
        let template = SettingsTemplate(
            id: UUID(), name: name, kind: kind, createdAt: Date(), data: data
        )
        templates.insert(template, at: 0)
        persist()
        return template
    }

    func delete(_ template: SettingsTemplate) {
        templates.removeAll { $0.id == template.id }
        persist()
    }

    func rename(_ template: SettingsTemplate, to newName: String) {
        guard let index = templates.firstIndex(where: { $0.id == template.id }) else { return }
        templates[index].name = newName
        persist()
    }

    /// 把快照写回 UserDefaults，并广播通知各 ViewModel 重新读取。
    func apply(_ template: SettingsTemplate) {
        guard let plist = try? PropertyListSerialization.propertyList(
            from: template.data, options: [], format: nil
        ), let dict = plist as? [String: Any] else { return }
        let d = UserDefaults.standard
        for (key, value) in dict {
            d.set(value, forKey: key)
        }
        d.synchronize()
        NotificationCenter.default.post(name: .settingsTemplateApplied, object: nil)
    }

    // MARK: - 导入导出

    func exportData(_ template: SettingsTemplate) -> Data? {
        try? JSONEncoder().encode(template)
    }

    @discardableResult
    func importData(_ data: Data) -> SettingsTemplate? {
        guard let template = try? JSONDecoder().decode(SettingsTemplate.self, from: data) else {
            return nil
        }
        templates.insert(template, at: 0)
        persist()
        return template
    }

    /// 生成可供分享的 JSON 文件 URL（位于 tmp，分享后可清理）。
    func exportFileURL(for template: SettingsTemplate) -> URL? {
        guard let data = exportData(template) else { return nil }
        let safeName = template.name.replacingOccurrences(of: "/", with: "-")
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("知栖智播-\(template.kind.title)-\(safeName).json")
        try? data.write(to: url, options: .atomic)
        return url
    }
}
