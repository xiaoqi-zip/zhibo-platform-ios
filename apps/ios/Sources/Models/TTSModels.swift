import Foundation

struct TTSAudio: Sendable {
    let data: Data
    let fileExtension: String

    var suggestedFilename: String {
        "backend-tts-\(UUID().uuidString).\(fileExtension)"
    }
}

struct TTSEvent: Decodable {
    let replyId: String?
    let status: String?
    let simulated: Bool?
    let text: String?
    let audioUrl: String?
    let url: String?
    let audioPath: String?
    let path: String?
    let data: String?
    let mimeType: String?
    let commentId: String?

    var audioReference: String? {
        audioUrl ?? url ?? audioPath ?? path
    }
}

struct TTSResponse: Decodable {
    let audioUrl: String?
    let url: String?
    let audioPath: String?
    let path: String?
    let data: String?
    let mimeType: String?

    var audioReference: String? {
        audioUrl ?? url ?? audioPath ?? path
    }
}
