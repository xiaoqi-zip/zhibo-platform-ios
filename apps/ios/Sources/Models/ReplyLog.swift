import Foundation

struct ReplyLog: Decodable, Identifiable, Hashable {
    let id: String
    let commentId: String?
    let platform: String?
    let roomId: String?
    let userId: String?
    let source: String?
    let text: String?
    let status: String?
    let reason: String?
    let ttsStatus: String?
    let audioUrl: String?
    let simulated: Bool?
    let createdAt: Int64?

    let danmakuId: String?
    let nickname: String?
    let trigger: String?

    var reply: String? { text }
    var mode: String? { source }
    var timestamp: Int64? { createdAt }

    private enum CodingKeys: String, CodingKey {
        case id, commentId, platform, roomId, userId, source, text, status, reason, ttsStatus, audioUrl, simulated, createdAt
        case danmakuId, nickname, trigger, reply, mode, timestamp
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.decodeFlexibleStringIfPresent(forKey: .id) ?? UUID().uuidString
        let legacyCommentId = container.decodeFlexibleStringIfPresent(forKey: .danmakuId)
        danmakuId = legacyCommentId
        commentId = container.decodeFlexibleStringIfPresent(forKey: .commentId) ?? legacyCommentId
        platform = try? container.decode(String.self, forKey: .platform)
        roomId = try? container.decode(String.self, forKey: .roomId)
        userId = try? container.decode(String.self, forKey: .userId)
        nickname = try? container.decode(String.self, forKey: .nickname)
        trigger = try? container.decode(String.self, forKey: .trigger)
        source = (try? container.decode(String.self, forKey: .source))
            ?? (try? container.decode(String.self, forKey: .mode))
        text = (try? container.decode(String.self, forKey: .text))
            ?? (try? container.decode(String.self, forKey: .reply))
        status = try? container.decode(String.self, forKey: .status)
        reason = try? container.decode(String.self, forKey: .reason)
        ttsStatus = try? container.decode(String.self, forKey: .ttsStatus)
        audioUrl = try? container.decode(String.self, forKey: .audioUrl)
        simulated = try? container.decode(Bool.self, forKey: .simulated)
        createdAt = container.decodeMillisecondsIfPresent(forKey: .createdAt)
            ?? container.decodeMillisecondsIfPresent(forKey: .timestamp)
    }
}

struct PlatformInfo: Decodable, Identifiable, Hashable {
    let platform: String
    let comments: Bool
    let reply: Bool
    let commentsStatus: String
    let replyStatus: String

    var id: String { platform }
    var name: String { platform }

    private enum CodingKeys: String, CodingKey {
        case platform, comments, reply
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        platform = try container.decodeFlexibleString(forKey: .platform)
        if let status = try? container.decode(String.self, forKey: .comments) {
            commentsStatus = status
            comments = status == "connected" || status == "configured"
        } else {
            let available = (try? container.decode(Bool.self, forKey: .comments)) ?? false
            comments = available
            commentsStatus = available ? "connected" : "not_connected"
        }
        if let status = try? container.decode(String.self, forKey: .reply) {
            replyStatus = status
            reply = status == "configured" || status == "connected"
        } else {
            let available = (try? container.decode(Bool.self, forKey: .reply)) ?? false
            reply = available
            replyStatus = available ? "configured" : "not_configured"
        }
    }
}
