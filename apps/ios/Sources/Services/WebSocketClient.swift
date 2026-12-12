import Foundation

enum WebSocketState: Equatable {
    case connecting
    case connected
    case disconnected
    case failed(String)
}

final class WebSocketClient: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?
    private var session: URLSession?

    func connect(
        url: URL,
        token: String,
        onState: @escaping (WebSocketState) -> Void,
        onMessage: @escaping (Data) -> Void
    ) {
        cancel(notify: nil)
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 7 * 24 * 60 * 60
        let session = URLSession(configuration: configuration)
        let task = session.webSocketTask(with: request)
        lock.lock()
        self.session = session
        self.task = task
        lock.unlock()
        onState(.connecting)
        task.resume()
        task.sendPing { [weak self, weak task] error in
            guard self?.isCurrent(task) == true else { return }
            if let error {
                onState(.failed(error.localizedDescription))
            } else {
                onState(.connected)
            }
        }
        receive(task: task, onState: onState, onMessage: onMessage)
    }

    func cancel(notify: ((WebSocketState) -> Void)? = nil) {
        lock.lock()
        let task = self.task
        let session = self.session
        self.task = nil
        self.session = nil
        lock.unlock()
        task?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
        notify?(.disconnected)
    }

    private func receive(
        task: URLSessionWebSocketTask,
        onState: @escaping (WebSocketState) -> Void,
        onMessage: @escaping (Data) -> Void
    ) {
        task.receive { [weak self, weak task] result in
            guard let self, let task, self.isCurrent(task) else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    if let data = text.data(using: .utf8) { onMessage(data) }
                case .data(let data):
                    onMessage(data)
                @unknown default:
                    break
                }
                self.receive(task: task, onState: onState, onMessage: onMessage)
            case .failure(let error):
                onState(.failed(error.localizedDescription))
            }
        }
    }

    private func isCurrent(_ task: URLSessionWebSocketTask?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return task != nil && self.task === task
    }
}

enum WebSocketPayload {
    static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.invalidResponse
        }
        return object
    }

    static func decode<Value: Decodable>(_ type: Value.Type, data: Any) throws -> Value {
        let encoded = try JSONSerialization.data(withJSONObject: data)
        return try JSONDecoder().decode(type, from: encoded)
    }
}
