import XCTest
@testable import ZhiBoPlatform

final class DTODecodingTests: XCTestCase {
    func testProductDecodesBackendSampleWithNumericValues() throws {
        let json = """
        {
          "id": 1024,
          "name": "深度保洁",
          "category": "家政",
          "description": "四小时上门深度保洁",
          "sellingPoints": ["自带工具", "明码标价"],
          "price": 199.50,
          "serviceArea": ["上海", "杭州"],
          "disclaimers": ["特殊污渍需现场评估", "超出面积另行报价"],
          "enabled": true,
          "createdAt": 1735689600000,
          "updatedAt": 1735689601000
        }
        """
        let product = try JSONDecoder().decode(Product.self, from: Data(json.utf8))
        XCTAssertEqual(product.id, "1024")
        XCTAssertEqual(product.name, "深度保洁")
        XCTAssertEqual(product.sellingPoints, ["自带工具", "明码标价"])
        XCTAssertEqual(product.price, Decimal(string: "199.50"))
        XCTAssertEqual(product.serviceArea, "上海、杭州")
        XCTAssertEqual(product.disclaimers, ["特殊污渍需现场评估", "超出面积另行报价"])
        XCTAssertEqual(product.createdAt, 1_735_689_600_000)
        XCTAssertEqual(product.updatedAt, 1_735_689_601_000)
    }

    func testCommentDecodesBackendSampleAndKeepsSimulatedMarker() throws {
        let json = """
        {
          "id": "comment-1",
          "platform": "custom",
          "roomId": "room-1",
          "userId": "user-1",
          "nickname": "本机模拟",
          "content": "多少钱？",
          "timestamp": 1735689600000,
          "simulated": true,
          "blocked": false,
          "blockedReason": null
        }
        """
        let comment = try JSONDecoder().decode(Comment.self, from: Data(json.utf8))
        XCTAssertEqual(comment.platform, "custom")
        XCTAssertEqual(comment.roomId, "room-1")
        XCTAssertEqual(comment.content, "多少钱？")
        XCTAssertTrue(comment.simulated)
        XCTAssertFalse(comment.blocked)
        XCTAssertEqual(comment.timestamp, 1_735_689_600_000)
    }

    func testReplyLogDecodesBackendTextCreatedAtAndTTSFields() throws {
        let json = """
        {
          "id": "reply-1",
          "commentId": "comment-1",
          "platform": "custom",
          "roomId": "room-1",
          "userId": "user-1",
          "source": "rule",
          "text": "您好，本次服务价格为 199.50 元。",
          "status": "sent",
          "reason": null,
          "ttsStatus": "ready",
          "audioUrl": "/media/tts/reply-1.mp3",
          "simulated": true,
          "createdAt": 1735689601000
        }
        """
        let reply = try JSONDecoder().decode(ReplyLog.self, from: Data(json.utf8))
        XCTAssertEqual(reply.id, "reply-1")
        XCTAssertEqual(reply.commentId, "comment-1")
        XCTAssertEqual(reply.source, "rule")
        XCTAssertEqual(reply.text, "您好，本次服务价格为 199.50 元。")
        XCTAssertEqual(reply.reply, reply.text)
        XCTAssertEqual(reply.createdAt, 1_735_689_601_000)
        XCTAssertEqual(reply.timestamp, reply.createdAt)
        XCTAssertEqual(reply.ttsStatus, "ready")
        XCTAssertEqual(reply.audioUrl, "/media/tts/reply-1.mp3")
        XCTAssertEqual(reply.simulated, true)
    }

    func testReplyLogAcceptsMissingOptionalFields() throws {
        let reply = try JSONDecoder().decode(ReplyLog.self, from: Data("{}".utf8))
        XCTAssertFalse(reply.id.isEmpty)
        XCTAssertNil(reply.platform)
        XCTAssertNil(reply.text)
        XCTAssertNil(reply.reply)
        XCTAssertNil(reply.createdAt)
        XCTAssertNil(reply.timestamp)
        XCTAssertNil(reply.status)
        XCTAssertNil(reply.ttsStatus)
        XCTAssertNil(reply.audioUrl)
    }

    func testReplyLogDecodesLegacyFieldsAsFallbacks() throws {
        let json = """
        {
          "id": "legacy-reply",
          "danmakuId": "legacy-comment",
          "reply": "旧版回复",
          "mode": "legacy-rule",
          "timestamp": 1735689602000
        }
        """
        let reply = try JSONDecoder().decode(ReplyLog.self, from: Data(json.utf8))
        XCTAssertEqual(reply.commentId, "legacy-comment")
        XCTAssertEqual(reply.text, "旧版回复")
        XCTAssertEqual(reply.source, "legacy-rule")
        XCTAssertEqual(reply.createdAt, 1_735_689_602_000)
    }

    func testReplyLogDecodesISO8601CreatedAtWithFractionalSeconds() throws {
        let json = """
        {"id":"iso-reply","createdAt":"2025-01-01T00:00:00.123Z"}
        """
        let reply = try JSONDecoder().decode(ReplyLog.self, from: Data(json.utf8))
        XCTAssertEqual(reply.createdAt, 1_735_689_600_123)
    }

    func testPlatformInfoDecodesCommentsAndReplyCapabilities() throws {
        let json = """
        {"platform":"douyin","comments":true,"reply":false}
        """
        let platform = try JSONDecoder().decode(PlatformInfo.self, from: Data(json.utf8))
        XCTAssertEqual(platform.id, "douyin")
        XCTAssertEqual(platform.platform, "douyin")
        XCTAssertTrue(platform.comments)
        XCTAssertFalse(platform.reply)
    }

    func testPlatformInfoDecodesBackendConnectionStates() throws {
        let json = """
        {"platform":"douyin","comments":"not_connected","reply":"configured"}
        """
        let platform = try JSONDecoder().decode(PlatformInfo.self, from: Data(json.utf8))
        XCTAssertEqual(platform.commentsStatus, "not_connected")
        XCTAssertEqual(platform.replyStatus, "configured")
        XCTAssertFalse(platform.comments)
        XCTAssertTrue(platform.reply)
    }

    func testSimulatedCommentRequestUsesCustomPlatformAndUnixMilliseconds() throws {
        let timestamp: Int64 = 1_735_689_600_000
        let request = SimulatedCommentRequest(content: "多少钱？", timestamp: timestamp)
        let data = try JSONEncoder().encode(request)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["platform"] as? String, "custom")
        XCTAssertEqual(object["simulated"] as? Bool, true)
        XCTAssertEqual((object["timestamp"] as? NSNumber)?.int64Value, timestamp)
        XCTAssertEqual(object["content"] as? String, "多少钱？")
    }

    func testNestedServerErrorReturnsChineseMessage() throws {
        let data = Data(#"{"error":{"code":"INVALID_PRODUCT","message":"产品名称不能为空"}}"#.utf8)
        XCTAssertEqual(BackendClient.serverMessage(data), "产品名称不能为空")
    }

    func testAutomationSettingsDecodesAllFields() throws {
        let json = """
        {
          "enabled": true,
          "autoTextReply": true,
          "autoTTS": true,
          "semanticEnabled": false,
          "blockedWords": ["私下转账"],
          "sensitiveWords": ["绝对有效"],
          "roomCooldownSeconds": 3,
          "userCooldownSeconds": 20,
          "hourlyReplyLimit": 120,
          "minReplyLength": 4,
          "maxReplyLength": 120,
          "selectedProductId": "product-1"
        }
        """
        let settings = try JSONDecoder().decode(AutomationSettings.self, from: Data(json.utf8))
        XCTAssertTrue(settings.enabled)
        XCTAssertTrue(settings.autoTTS)
        XCTAssertEqual(settings.roomCooldownSeconds, 3)
        XCTAssertEqual(settings.userCooldownSeconds, 20)
        XCTAssertEqual(settings.hourlyReplyLimit, 120)
        XCTAssertEqual(settings.selectedProductId, "product-1")
    }
}
