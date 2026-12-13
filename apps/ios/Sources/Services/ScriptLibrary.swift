import Foundation

/// 话术条目：可手动朗读，也可作为开播欢迎语。
struct ScriptItem: Codable, Identifiable, Hashable {
    var id: UUID
    var title: String
    var content: String
    var createdAt: Int64
    var keywords: [String]
    var isWelcome: Bool

    init(
        id: UUID = UUID(),
        title: String,
        content: String,
        createdAt: Int64 = Date().unixMilliseconds,
        keywords: [String] = [],
        isWelcome: Bool = false
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.createdAt = createdAt
        self.keywords = keywords
        self.isWelcome = isWelcome
    }
}

/// 话术库：持久化 JSON 到 Documents，增删改查。
@MainActor
final class ScriptLibrary: ObservableObject {
    static let shared = ScriptLibrary()

    @Published private(set) var scripts: [ScriptItem] = []

    private let storeURL: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        storeURL = docs.appendingPathComponent("script-library.json")
        load()
    }

    var welcomeScript: ScriptItem? { scripts.first(where: { $0.isWelcome }) }

    func scripts(matchingKeyword keyword: String) -> [ScriptItem] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        return scripts.filter { $0.keywords.contains { $0.localizedCaseInsensitiveContains(kw) } }
    }

    func add(title: String, content: String, keywords: [String] = [], isWelcome: Bool = false) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, !trimmedContent.isEmpty else { return }
        if isWelcome {
            scripts = scripts.map { var c = $0; c.isWelcome = false; return c }
        }
        scripts.insert(ScriptItem(title: trimmedTitle, content: trimmedContent, keywords: keywords, isWelcome: isWelcome), at: 0)
        save()
    }

    func update(_ item: ScriptItem, title: String, content: String, keywords: [String], isWelcome: Bool) {
        guard let index = scripts.firstIndex(where: { $0.id == item.id }) else { return }
        if isWelcome {
            for i in scripts.indices { scripts[i].isWelcome = false }
        }
        scripts[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        scripts[index].content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        scripts[index].keywords = keywords
        scripts[index].isWelcome = isWelcome
        save()
    }

    func setWelcome(_ item: ScriptItem) {
        for i in scripts.indices { scripts[i].isWelcome = (scripts[i].id == item.id) }
        save()
    }

    func delete(_ item: ScriptItem) {
        scripts.removeAll { $0.id == item.id }
        save()
    }

    func delete(atOffsets offsets: IndexSet) {
        scripts.remove(atOffsets: offsets)
        save()
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([ScriptItem].self, from: data) else {
            scripts = defaultScripts()
            save()
            return
        }
        scripts = decoded
        if scripts.isEmpty { scripts = defaultScripts(); save() }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(scripts) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    private func defaultScripts() -> [ScriptItem] {
        [
            ScriptItem(title: "开播欢迎语", content: "欢迎大家来到直播间，喜欢的朋友点个关注，主播马上开始今天的内容。", keywords: ["欢迎", "开播", "大家好"], isWelcome: true),
            ScriptItem(title: "引导关注", content: "还没关注的朋友点一下左上角的关注，开播提醒第一时间送达。", keywords: ["关注", "订阅"], isWelcome: false),
            ScriptItem(title: "感谢互动", content: "感谢大家的点赞和评论，主播都看到了，稍后会一一回复。", keywords: ["感谢", "点赞", "谢谢"], isWelcome: false)
        ]
    }
}
