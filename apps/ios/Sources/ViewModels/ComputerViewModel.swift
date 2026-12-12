import Combine
import Foundation

@MainActor
final class ComputerViewModel: ObservableObject {
    @Published var danmaku: [ComputerDanmaku] = []
    @Published var socketState: WebSocketState = .disconnected
    @Published var isLoading = false
    @Published var replyingCommentID: String?
    @Published var lastError: String?
    @Published var replyStatus = "尚未提交人工回复。"

    private let client = ComputerClient()
    private let socket = WebSocketClient()
    private var configuration: ComputerConfiguration?

    func connect(configuration: ComputerConfiguration) async {
        self.configuration = configuration
        lastError = nil
        socket.connect(
            url: configuration.webSocketURL(),
            token: configuration.token,
            onState: { [weak self] state in
                Task { @MainActor in
                    self?.socketState = state
                    if case .failed(let message) = state { self?.lastError = message }
                }
            },
            onMessage: { [weak self] data in
                Task { @MainActor in self?.handleSocketData(data) }
            }
        )
        await refresh()
    }

    func disconnect() {
        socket.cancel()
        socketState = .disconnected
    }

    func refresh() async {
        guard let configuration else {
            lastError = "电脑服务未配置。"
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            danmaku = try await client.listDanmaku(configuration: configuration)
                .sorted { $0.timestamp > $1.timestamp }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func sendReply(_ text: String, to comment: ComputerDanmaku) async {
        guard let configuration else {
            lastError = "电脑服务未配置。"
            return
        }
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else {
            lastError = "人工回复不能为空。"
            return
        }
        replyingCommentID = comment.id
        lastError = nil
        defer { replyingCommentID = nil }
        let request = ComputerReplyRequest(
            platform: comment.platform,
            roomId: comment.roomId,
            userId: comment.userId,
            content: content
        )
        do {
            try await client.sendReply(request, configuration: configuration)
            replyStatus = "人工回复已提交电脑版；实际平台发送结果以电脑版日志为准。"
            await refresh()
        } catch {
            replyStatus = "人工回复提交失败。"
            lastError = error.localizedDescription
        }
    }

    private func handleSocketData(_ data: Data) {
        do {
            let object = try WebSocketPayload.object(data)
            let type = object["type"] as? String
            switch type {
            case "snapshot":
                if let payload = object["data"] {
                    let values = try WebSocketPayload.decode([ComputerDanmaku].self, data: payload)
                    danmaku = values.sorted { $0.timestamp > $1.timestamp }
                }
            case "danmaku":
                if let payload = object["data"] {
                    let value = try WebSocketPayload.decode(ComputerDanmaku.self, data: payload)
                    danmaku.removeAll(where: { $0.id == value.id })
                    danmaku.insert(value, at: 0)
                    danmaku = Array(danmaku.prefix(500))
                }
            default:
                break
            }
        } catch {
            lastError = "电脑版 WebSocket 数据无法解析：\(error.localizedDescription)"
        }
    }
}
