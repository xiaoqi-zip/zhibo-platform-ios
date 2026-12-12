import Foundation

struct Comment: Codable, Identifiable, Hashable {
    var id: String
    var platform: String
    var roomId: String
    var userId: String
    var nickname: String
    var content: String
    var timestamp: Int64
    var simulated: Bool
    var blocked: Bool
    var blockedReason: String?

    private enum CodingKeys: String, CodingKey {
        case id, platform, roomId, userId, nickname, content, timestamp, simulated, blocked, blockedReason
    }

    init(
        id: String,
        platform: String,
        roomId: String,
        userId: String,
        nickname: String,
        content: String,
        timestamp: Int64,
        simulated: Bool,
        blocked: Bool,
        blockedReason: String? = nil
    ) {
        self.id = id
        self.platform = platform
        self.roomId = roomId
        self.userId = userId
        self.nickname = nickname
        self.content = content
        self.timestamp = timestamp
        self.simulated = simulated
        self.blocked = blocked
        self.blockedReason = blockedReason
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeFlexibleString(forKey: .id)
        platform = try container.decode(String.self, forKey: .platform)
        roomId = try container.decode(String.self, forKey: .roomId)
        userId = try container.decode(String.self, forKey: .userId)
        nickname = try container.decode(String.self, forKey: .nickname)
        content = try container.decode(String.self, forKey: .content)
        timestamp = try container.decodeMilliseconds(forKey: .timestamp)
        simulated = (try? container.decode(Bool.self, forKey: .simulated)) ?? false
        blocked = (try? container.decode(Bool.self, forKey: .blocked)) ?? false
        blockedReason = try? container.decode(String.self, forKey: .blockedReason)
    }
}

struct SimulatedCommentRequest: Encodable {
    let platform = "custom"
    let roomId = "simulator"
    let userId = "ios-simulator"
    let nickname = "本机模拟"
    let content: String
    let timestamp: Int64
    let simulated = true

    init(content: String, timestamp: Int64 = Date().unixMilliseconds) {
        self.content = content
        self.timestamp = timestamp
    }
}

struct ComputerDanmaku: Codable, Identifiable, Hashable {
    var id: String
    var platform: String
    var roomId: String
    var userId: String
    var nickname: String
    var content: String
    var timestamp: Int64
    var blocked: Bool?
    var blockedReason: String?
    var replied: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, platform, roomId, userId, nickname, content, timestamp, blocked, blockedReason, replied
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeFlexibleString(forKey: .id)
        platform = try container.decode(String.self, forKey: .platform)
        roomId = try container.decode(String.self, forKey: .roomId)
        userId = try container.decode(String.self, forKey: .userId)
        nickname = try container.decode(String.self, forKey: .nickname)
        content = try container.decode(String.self, forKey: .content)
        timestamp = try container.decodeMilliseconds(forKey: .timestamp)
        blocked = try? container.decode(Bool.self, forKey: .blocked)
        blockedReason = try? container.decode(String.self, forKey: .blockedReason)
        replied = try? container.decode(Bool.self, forKey: .replied)
    }
}

struct ComputerReplyRequest: Encodable {
    let platform: String
    let roomId: String
    let userId: String
    let content: String
    let kind = "reply"
}
