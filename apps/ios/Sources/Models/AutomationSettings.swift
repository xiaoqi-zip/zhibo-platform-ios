import Foundation

struct AutomationSettings: Codable, Hashable {
    var enabled: Bool
    var autoTextReply: Bool
    var autoTTS: Bool
    var semanticEnabled: Bool
    var blockedWords: [String]
    var sensitiveWords: [String]
    var roomCooldownSeconds: Int
    var userCooldownSeconds: Int
    var hourlyReplyLimit: Int
    var minReplyLength: Int
    var maxReplyLength: Int
    var selectedProductId: String?

    private enum CodingKeys: String, CodingKey {
        case enabled, autoTextReply, autoTTS, semanticEnabled, blockedWords, sensitiveWords
        case roomCooldownSeconds, userCooldownSeconds, hourlyReplyLimit, minReplyLength, maxReplyLength, selectedProductId
    }

    static let empty = AutomationSettings(
        enabled: false,
        autoTextReply: false,
        autoTTS: false,
        semanticEnabled: false,
        blockedWords: [],
        sensitiveWords: [],
        roomCooldownSeconds: 5,
        userCooldownSeconds: 30,
        hourlyReplyLimit: 60,
        minReplyLength: 4,
        maxReplyLength: 120,
        selectedProductId: nil
    )

    init(
        enabled: Bool,
        autoTextReply: Bool,
        autoTTS: Bool,
        semanticEnabled: Bool,
        blockedWords: [String],
        sensitiveWords: [String],
        roomCooldownSeconds: Int,
        userCooldownSeconds: Int,
        hourlyReplyLimit: Int,
        minReplyLength: Int,
        maxReplyLength: Int,
        selectedProductId: String?
    ) {
        self.enabled = enabled
        self.autoTextReply = autoTextReply
        self.autoTTS = autoTTS
        self.semanticEnabled = semanticEnabled
        self.blockedWords = blockedWords
        self.sensitiveWords = sensitiveWords
        self.roomCooldownSeconds = roomCooldownSeconds
        self.userCooldownSeconds = userCooldownSeconds
        self.hourlyReplyLimit = hourlyReplyLimit
        self.minReplyLength = minReplyLength
        self.maxReplyLength = maxReplyLength
        self.selectedProductId = selectedProductId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AutomationSettings.empty
        enabled = (try? container.decode(Bool.self, forKey: .enabled)) ?? fallback.enabled
        autoTextReply = (try? container.decode(Bool.self, forKey: .autoTextReply)) ?? fallback.autoTextReply
        autoTTS = (try? container.decode(Bool.self, forKey: .autoTTS)) ?? fallback.autoTTS
        semanticEnabled = (try? container.decode(Bool.self, forKey: .semanticEnabled)) ?? fallback.semanticEnabled
        blockedWords = (try? container.decodeStringArray(forKey: .blockedWords)) ?? []
        sensitiveWords = (try? container.decodeStringArray(forKey: .sensitiveWords)) ?? []
        roomCooldownSeconds = (try? container.decode(Int.self, forKey: .roomCooldownSeconds)) ?? fallback.roomCooldownSeconds
        userCooldownSeconds = (try? container.decode(Int.self, forKey: .userCooldownSeconds)) ?? fallback.userCooldownSeconds
        hourlyReplyLimit = (try? container.decode(Int.self, forKey: .hourlyReplyLimit)) ?? fallback.hourlyReplyLimit
        minReplyLength = (try? container.decode(Int.self, forKey: .minReplyLength)) ?? fallback.minReplyLength
        maxReplyLength = (try? container.decode(Int.self, forKey: .maxReplyLength)) ?? fallback.maxReplyLength
        selectedProductId = container.decodeFlexibleStringIfPresent(forKey: .selectedProductId)
    }
}
