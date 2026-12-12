import Foundation

final class ComputerClient: @unchecked Sendable {
    private let session: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 25
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    func listDanmaku(configuration: ComputerConfiguration) async throws -> [ComputerDanmaku] {
        let (data, _) = try await request(configuration, path: "/api/danmaku")
        if let envelope = try? decoder.decode(ComputerEnvelope<[ComputerDanmaku]>.self, from: data), let values = envelope.data {
            return values
        }
        do {
            return try decoder.decode([ComputerDanmaku].self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    func sendReply(_ reply: ComputerReplyRequest, configuration: ComputerConfiguration) async throws {
        _ = try await request(configuration, method: "POST", path: "/api/reply", body: encoder.encode(reply))
    }

    private func request(
        _ configuration: ComputerConfiguration,
        method: String = "GET",
        path: String,
        body: Data? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: configuration.url(path: path))
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        if !configuration.token.isEmpty {
            request.setValue("Bearer \(configuration.token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let message = object?["error"] as? String ?? object?["message"] as? String ?? "HTTP \(http.statusCode)"
            throw APIError.http(http.statusCode, message)
        }
        if let envelope = try? decoder.decode(ComputerEnvelope<EmptyPayload>.self, from: data), envelope.ok == false {
            throw APIError.server(envelope.error ?? "电脑版返回失败")
        }
        return (data, http)
    }
}

private struct ComputerEnvelope<Value: Decodable>: Decodable {
    let ok: Bool?
    let data: Value?
    let error: String?
}

private struct EmptyPayload: Decodable {}
