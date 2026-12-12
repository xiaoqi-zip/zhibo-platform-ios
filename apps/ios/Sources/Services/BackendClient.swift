import Foundation

final class BackendClient: @unchecked Sendable {
    private let session: URLSession
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    func listProducts(_ configuration: BackendConfiguration) async throws -> [Product] {
        try await value(configuration, path: "/api/products")
    }

    func createProduct(_ product: Product, configuration: BackendConfiguration) async throws {
        let body = try encoder.encode(product)
        _ = try await request(configuration, method: "POST", path: "/api/products", body: body)
    }

    func updateProduct(_ product: Product, configuration: BackendConfiguration) async throws {
        let body = try encoder.encode(product)
        _ = try await request(configuration, method: "PUT", path: "/api/products/\(product.id)", body: body)
    }

    func deleteProduct(id: String, configuration: BackendConfiguration) async throws {
        _ = try await request(configuration, method: "DELETE", path: "/api/products/\(id)")
    }

    func listComments(_ configuration: BackendConfiguration) async throws -> [Comment] {
        try await value(configuration, path: "/api/comments")
    }

    func simulateComment(content: String, configuration: BackendConfiguration) async throws {
        let body = try encoder.encode(SimulatedCommentRequest(content: content))
        _ = try await request(configuration, method: "POST", path: "/api/simulator/comments", body: body)
    }

    func automationSettings(_ configuration: BackendConfiguration) async throws -> AutomationSettings {
        try await value(configuration, path: "/api/automation/settings")
    }

    func updateAutomationSettings(_ settings: AutomationSettings, configuration: BackendConfiguration) async throws -> AutomationSettings {
        let body = try encoder.encode(settings)
        return try await value(configuration, method: "PUT", path: "/api/automation/settings", body: body)
    }

    func listReplies(_ configuration: BackendConfiguration) async throws -> [ReplyLog] {
        try await value(configuration, path: "/api/replies")
    }

    func listPlatforms(_ configuration: BackendConfiguration) async throws -> [PlatformInfo] {
        try await value(configuration, path: "/api/platforms")
    }

    func retryComment(id: String, configuration: BackendConfiguration) async throws {
        _ = try await request(configuration, method: "POST", path: "/api/comments/\(id)/retry")
    }

    func health(_ configuration: BackendConfiguration) async throws -> String {
        let (data, response) = try await request(configuration, path: "/health")
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let status = object["status"] as? String { return status }
            if let message = object["message"] as? String { return message }
        }
        return "服务可达（HTTP \(response.statusCode)）"
    }

    func requestTTS(text: String, configuration: BackendConfiguration) async throws -> TTSAudio {
        let body = try encoder.encode(["text": text])
        let (data, response) = try await request(configuration, method: "POST", path: "/api/tts", body: body)
        if response.mimeType?.hasPrefix("audio/") == true {
            return TTSAudio(data: data, fileExtension: Self.fileExtension(for: response.mimeType, path: nil))
        }
        let payload: TTSResponse = try decode(data)
        return try await resolveTTS(
            reference: payload.audioReference,
            base64Data: payload.data,
            mimeType: payload.mimeType,
            configuration: configuration
        )
    }

    func resolveTTS(
        reference: String?,
        base64Data: String?,
        mimeType: String?,
        configuration: BackendConfiguration
    ) async throws -> TTSAudio {
        if let base64Data, !base64Data.isEmpty {
            guard let data = Self.decodeBase64(base64Data) else {
                throw APIError.invalidAudioData
            }
            return TTSAudio(data: data, fileExtension: Self.fileExtension(for: mimeType, path: nil))
        }
        guard let reference, !reference.isEmpty else {
            throw ConfigurationError.missingAudio
        }
        if reference.hasPrefix("data:") {
            guard let data = Self.decodeBase64(reference) else {
                throw APIError.invalidAudioData
            }
            return TTSAudio(data: data, fileExtension: Self.fileExtension(for: mimeType, path: nil))
        }
        let audioURL: URL
        if let absolute = URL(string: reference), absolute.scheme != nil {
            guard let scheme = absolute.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = absolute.host,
                  scheme == "https" || NetworkPolicy.isLocalHost(host) else {
                throw ConfigurationError.insecureRemoteHTTP
            }
            audioURL = absolute
        } else {
            audioURL = configuration.url(path: reference)
        }
        let isSameOrigin = audioURL.scheme?.lowercased() == configuration.baseURL.scheme?.lowercased()
            && audioURL.host?.lowercased() == configuration.baseURL.host?.lowercased()
            && (audioURL.port ?? (audioURL.scheme == "https" ? 443 : 80)) == (configuration.baseURL.port ?? (configuration.baseURL.scheme == "https" ? 443 : 80))
        let (data, response) = try await request(configuration, absoluteURL: audioURL, includeAuthorization: isSameOrigin)
        return TTSAudio(
            data: data,
            fileExtension: Self.fileExtension(for: response.mimeType ?? mimeType, path: audioURL.pathExtension)
        )
    }

    private func value<Value: Decodable>(
        _ configuration: BackendConfiguration,
        method: String = "GET",
        path: String,
        body: Data? = nil
    ) async throws -> Value {
        let (data, _) = try await request(configuration, method: method, path: path, body: body)
        return try decode(data)
    }

    private func decode<Value: Decodable>(_ data: Data) throws -> Value {
        if let envelope = try? decoder.decode(APIEnvelope<Value>.self, from: data) {
            if envelope.ok == false {
                throw APIError.server(envelope.error ?? envelope.message ?? "后端返回失败")
            }
            if let value = envelope.data {
                return value
            }
        }
        do {
            return try decoder.decode(Value.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    private func request(
        _ configuration: BackendConfiguration,
        method: String = "GET",
        path: String? = nil,
        absoluteURL: URL? = nil,
        includeAuthorization: Bool = true,
        body: Data? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        guard let url = absoluteURL ?? path.map({ configuration.url(path: $0) }) else {
            throw ConfigurationError.invalidAddress
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        if includeAuthorization && !configuration.token.isEmpty {
            request.setValue("Bearer \(configuration.token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let message = Self.serverMessage(data) ?? "HTTP \(http.statusCode)"
            throw APIError.http(http.statusCode, message)
        }
        return (data, http)
    }

    static func serverMessage(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let error = object["error"] as? [String: Any],
           let message = error["message"] as? String, !message.isEmpty {
            return message
        }
        return object["error"] as? String ?? object["message"] as? String
    }

    private static func decodeBase64(_ text: String) -> Data? {
        if let comma = text.firstIndex(of: ","), text[..<comma].contains(";base64") {
            return Data(base64Encoded: String(text[text.index(after: comma)...]))
        }
        return Data(base64Encoded: text)
    }

    private static func fileExtension(for mimeType: String?, path: String?) -> String {
        if let path, !path.isEmpty {
            return path.lowercased()
        }
        switch mimeType?.split(separator: ";").first?.lowercased() {
        case "audio/wav", "audio/x-wav": return "wav"
        case "audio/aac": return "aac"
        case "audio/mp4", "audio/m4a": return "m4a"
        default: return "mp3"
        }
    }
}

private struct APIEnvelope<Value: Decodable>: Decodable {
    let ok: Bool?
    let data: Value?
    let error: String?
    let message: String?
}

enum APIError: LocalizedError {
    case invalidResponse
    case invalidAudioData
    case http(Int, String)
    case server(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "服务返回了无效响应。"
        case .invalidAudioData: return "TTS 音频 Base64 数据无效。"
        case .http(let status, let message): return "请求失败（\(status)）：\(message)"
        case .server(let message): return message
        case .decoding(let message): return "响应格式不匹配：\(message)"
        }
    }
}
