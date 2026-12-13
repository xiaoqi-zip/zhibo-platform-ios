import Combine
import Foundation

@MainActor
final class AppState: ObservableObject {
    @Published var rtmpServer: String {
        didSet { UserDefaults.standard.set(rtmpServer, forKey: Keys.rtmpServer) }
    }
    @Published var streamKey: String {
        didSet { storeSecret(streamKey, account: Keys.streamKey) }
    }
    @Published var backendBaseURLString: String {
        didSet { UserDefaults.standard.set(backendBaseURLString, forKey: Keys.backendURL) }
    }
    @Published var backendToken: String {
        didSet { storeSecret(backendToken, account: Keys.backendToken) }
    }
    @Published var computerHost: String {
        didSet { UserDefaults.standard.set(computerHost, forKey: Keys.computerHost) }
    }
    @Published var computerPortText: String {
        didSet { UserDefaults.standard.set(computerPortText, forKey: Keys.computerPort) }
    }
    @Published var computerToken: String {
        didSet { storeSecret(computerToken, account: Keys.computerToken) }
    }

    @Published var products: [Product] = []
    @Published var comments: [Comment] = []
    @Published var replies: [ReplyLog] = []
    @Published var platforms: [PlatformInfo] = []
    @Published var automationSettings = AutomationSettings.empty
    @Published var automationLoaded = false
    @Published var isLoadingProducts = false
    @Published var isLoadingComments = false
    @Published var isLoadingReplies = false
    @Published var isLoadingPlatforms = false
    @Published var isLoadingAutomation = false
    @Published var isTestingHealth = false
    @Published var backendHealth = "未检测"
    @Published var backendError: String?
    @Published var backendSocketState: WebSocketState?
    @Published var globalAlert: String?

    let backendClient = BackendClient()
    let live = LiveViewModel()
    let unattended = UnattendedViewModel()
    let playlist = PlaylistStore()
    let computer = ComputerViewModel()
    let targetStore = RTMPTargetStore.shared
    private let backendSocket = WebSocketClient()
    private var backendReconnectTask: Task<Void, Never>?
    private var backendReconnectAttempt = 0
    private var templateObserver: NSObjectProtocol?

    private enum Keys {
        static let rtmpServer = "settings.rtmp.server"
        static let streamKey = "rtmp.stream-key"
        static let backendURL = "settings.backend.url"
        static let backendToken = "backend.token"
        static let computerHost = "settings.computer.host"
        static let computerPort = "settings.computer.port"
        static let computerToken = "computer.token"
    }

    init() {
        rtmpServer = UserDefaults.standard.string(forKey: Keys.rtmpServer) ?? ""
        streamKey = KeychainStore.string(for: Keys.streamKey) ?? ""
        backendBaseURLString = UserDefaults.standard.string(forKey: Keys.backendURL) ?? ""
        backendToken = KeychainStore.string(for: Keys.backendToken) ?? ""
        computerHost = UserDefaults.standard.string(forKey: Keys.computerHost) ?? ""
        computerPortText = UserDefaults.standard.string(forKey: Keys.computerPort) ?? "17861"
        computerToken = KeychainStore.string(for: Keys.computerToken) ?? ""
        templateObserver = NotificationCenter.default.addObserver(
            forName: .settingsTemplateApplied, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reloadFromDefaults() }
        }
    }

    deinit {
        if let observer = templateObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// 设置模板应用后，从 UserDefaults 重读地址类配置（密钥仍由 Keychain 管理，不覆盖）。
    func reloadFromDefaults() {
        let d = UserDefaults.standard
        if let value = d.string(forKey: Keys.rtmpServer) { rtmpServer = value }
        if let value = d.string(forKey: Keys.backendURL) { backendBaseURLString = value }
        if let value = d.string(forKey: Keys.computerHost) { computerHost = value }
        if let value = d.string(forKey: Keys.computerPort) { computerPortText = value }
    }

    var isBackendConfigured: Bool {
        !backendBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var platformSummary: String {
        let available = platforms.filter { $0.comments || $0.reply }
        guard !available.isEmpty else { return "未接入" }
        return available.map(\.platform).joined(separator: "、")
    }

    func rtmpTarget() throws -> RTMPTarget {
        try RTMPTargetParser.validate(server: rtmpServer, streamKey: streamKey)
    }

    /// 把某个已保存目标设为当前推流目标（填入地址与密钥）。
    func applySavedTarget(_ target: SavedRTMPTarget) {
        rtmpServer = target.server
        streamKey = targetStore.streamKey(for: target.id) ?? ""
    }

    func backendConfiguration() throws -> BackendConfiguration {
        guard isBackendConfigured else { throw AppStateError.backendNotConfigured }
        return try BackendConfiguration(baseURLString: backendBaseURLString, token: backendToken)
    }

    func computerConfiguration() throws -> ComputerConfiguration {
        guard !computerHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppStateError.computerNotConfigured
        }
        guard !computerToken.isEmpty else { throw AppStateError.computerTokenMissing }
        guard let port = Int(computerPortText) else { throw ConfigurationError.invalidPort }
        return try ComputerConfiguration(host: computerHost, port: port, token: computerToken)
    }

    func startNormalLive() async {
        guard !unattended.isActive else {
            globalAlert = "无人直播仍在运行，请先停止后再启动正常直播。"
            return
        }
        do {
            try await live.start(target: rtmpTarget())
        } catch {
            globalAlert = error.localizedDescription
        }
    }

    func startUnattendedLive() async {
        guard !live.state.isActive else {
            globalAlert = "正常直播仍在运行，请先停止后再启动无人直播。"
            return
        }
        do {
            // 无人直播要独占摄像头，先让出正常直播的采集，避免两路抢相机导致黑屏。
            live.suspendPreview()
            try await unattended.start(
                target: rtmpTarget(),
                encoding: live.encoding,
                appearance: live.appearance,
                autoReconnect: live.autoReconnect,
                playlist: playlist
            )
        } catch {
            globalAlert = error.localizedDescription
            await live.autoStartPreviewIfPossible()
        }
    }

    func refreshAll() async {
        guard isBackendConfigured else {
            backendHealth = "未配置"
            return
        }
        await refreshProducts()
        await refreshComments()
        await refreshReplies()
        await refreshPlatforms()
        await refreshAutomation()
    }

    func refreshProducts() async {
        guard let configuration = optionalBackendConfiguration() else { return }
        isLoadingProducts = true
        defer { isLoadingProducts = false }
        do {
            products = try await backendClient.listProducts(configuration)
            backendError = nil
        } catch { backendError = error.localizedDescription }
    }

    func saveProduct(_ product: Product) async throws {
        let configuration = try backendConfiguration()
        if product.id.isEmpty {
            try await backendClient.createProduct(product, configuration: configuration)
        } else {
            try await backendClient.updateProduct(product, configuration: configuration)
        }
        await refreshProducts()
    }

    func deleteProduct(_ product: Product) async throws {
        let configuration = try backendConfiguration()
        try await backendClient.deleteProduct(id: product.id, configuration: configuration)
        products.removeAll(where: { $0.id == product.id })
    }

    func refreshComments() async {
        guard let configuration = optionalBackendConfiguration() else { return }
        isLoadingComments = true
        defer { isLoadingComments = false }
        do {
            comments = try await backendClient.listComments(configuration).sorted { $0.timestamp > $1.timestamp }
            backendError = nil
        } catch { backendError = error.localizedDescription }
    }

    func refreshReplies() async {
        guard let configuration = optionalBackendConfiguration() else { return }
        isLoadingReplies = true
        defer { isLoadingReplies = false }
        do {
            replies = try await backendClient.listReplies(configuration).sorted {
                ($0.timestamp ?? 0) > ($1.timestamp ?? 0)
            }
            backendError = nil
        } catch { backendError = error.localizedDescription }
    }

    func refreshPlatforms() async {
        guard let configuration = optionalBackendConfiguration() else { return }
        isLoadingPlatforms = true
        defer { isLoadingPlatforms = false }
        do {
            platforms = try await backendClient.listPlatforms(configuration)
            backendError = nil
        } catch { backendError = error.localizedDescription }
    }

    func refreshAutomation() async {
        guard let configuration = optionalBackendConfiguration() else { return }
        isLoadingAutomation = true
        defer { isLoadingAutomation = false }
        do {
            automationSettings = try await backendClient.automationSettings(configuration)
            automationLoaded = true
            backendError = nil
        } catch { backendError = error.localizedDescription }
    }

    func saveAutomation() async throws {
        var settings = automationSettings
        settings.minReplyLength = max(0, settings.minReplyLength)
        settings.maxReplyLength = max(settings.minReplyLength, settings.maxReplyLength)
        settings.roomCooldownSeconds = max(0, settings.roomCooldownSeconds)
        settings.userCooldownSeconds = max(0, settings.userCooldownSeconds)
        settings.hourlyReplyLimit = max(0, settings.hourlyReplyLimit)
        let configuration = try backendConfiguration()
        automationSettings = try await backendClient.updateAutomationSettings(settings, configuration: configuration)
        automationLoaded = true
    }

    func sendSimulatedComment(_ content: String) async throws {
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AppStateError.emptyComment }
        let configuration = try backendConfiguration()
        try await backendClient.simulateComment(content: text, configuration: configuration)
        await refreshComments()
    }

    func retryComment(_ comment: Comment) async throws {
        let configuration = try backendConfiguration()
        try await backendClient.retryComment(id: comment.id, configuration: configuration)
        await refreshComments()
        await refreshReplies()
    }

    func testBackendHealth() async {
        guard let configuration = optionalBackendConfiguration() else {
            backendHealth = "未配置"
            return
        }
        isTestingHealth = true
        defer { isTestingHealth = false }
        do {
            backendHealth = try await backendClient.health(configuration)
            backendError = nil
        } catch {
            backendHealth = "不可用"
            backendError = error.localizedDescription
        }
    }

    func startBackendEvents() {
        backendReconnectTask?.cancel()
        backendReconnectTask = nil
        guard let configuration = optionalBackendConfiguration() else {
            backendSocketState = nil
            return
        }
        if backendSocketState == .connecting || backendSocketState == .connected { return }
        backendSocket.connect(
            url: configuration.webSocketURL(),
            token: configuration.token,
            onState: { [weak self] state in
                Task { @MainActor in self?.handleBackendSocketState(state) }
            },
            onMessage: { [weak self] data in
                Task { @MainActor in self?.handleBackendEvent(data) }
            }
        )
    }

    func restartBackendEvents() {
        backendReconnectTask?.cancel()
        backendReconnectTask = nil
        backendReconnectAttempt = 0
        backendSocket.cancel()
        backendSocketState = nil
        startBackendEvents()
    }

    func stopBackendEvents() {
        backendReconnectTask?.cancel()
        backendReconnectTask = nil
        backendReconnectAttempt = 0
        backendSocket.cancel()
        backendSocketState = .disconnected
    }

    func requestTestTTS(text: String) async {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else {
            unattended.ttsStatus = "请输入 TTS 测试文本。"
            return
        }
        do {
            let configuration = try backendConfiguration()
            unattended.ttsStatus = "正在请求后端生成 TTS；尚未声称已推流。"
            let audio = try await backendClient.requestTTS(text: content, configuration: configuration)
            unattended.enqueueTTS(audio)
        } catch {
            unattended.ttsStatus = "TTS 请求失败：\(error.localizedDescription)"
        }
    }

    func connectComputer() async {
        do {
            try await computer.connect(configuration: computerConfiguration())
        } catch {
            computer.lastError = error.localizedDescription
        }
    }

    func handleBackground() {
        live.handleBackground()
        if unattended.isActive { unattended.stop() }
        computer.disconnect()
        stopBackendEvents()
    }

    private func handleBackendSocketState(_ state: WebSocketState) {
        backendSocketState = state
        switch state {
        case .connected:
            backendReconnectAttempt = 0
            backendReconnectTask?.cancel()
            backendReconnectTask = nil
        case .failed:
            scheduleBackendReconnect()
        case .connecting, .disconnected:
            break
        }
    }

    private func scheduleBackendReconnect() {
        guard backendReconnectTask == nil, isBackendConfigured else { return }
        backendReconnectAttempt = min(backendReconnectAttempt + 1, 5)
        let delay = min(pow(2.0, Double(backendReconnectAttempt - 1)), 30.0)
        backendReconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.backendReconnectTask = nil
            self?.backendSocket.cancel()
            self?.backendSocketState = nil
            self?.startBackendEvents()
        }
    }

    private func optionalBackendConfiguration() -> BackendConfiguration? {
        do { return try backendConfiguration() }
        catch {
            backendHealth = "未配置"
            backendError = error.localizedDescription
            return nil
        }
    }

    private func handleBackendEvent(_ data: Data) {
        do {
            let object = try WebSocketPayload.object(data)
            let type = (object["type"] as? String ?? object["event"] as? String)?.lowercased()
            switch type {
            case "comment", "new_comment":
                guard let payload = object["data"] else { return }
                mergeComment(try WebSocketPayload.decode(Comment.self, data: payload))
            case "snapshot":
                try handleSnapshot(object["data"])
            case "reply", "reply_log":
                guard let payload = object["data"] else { return }
                let reply = try WebSocketPayload.decode(ReplyLog.self, data: payload)
                replies.removeAll(where: { $0.id == reply.id })
                replies.insert(reply, at: 0)
                replies = Array(replies.prefix(500))
            case "tts":
                guard let payload = object["data"] else { return }
                let event = try WebSocketPayload.decode(TTSEvent.self, data: payload)
                Task { @MainActor in await self.handleTTSEvent(event) }
            default:
                break
            }
        } catch {
            backendError = "WebSocket 数据无法解析：\(error.localizedDescription)"
        }
    }

    private func handleSnapshot(_ payload: Any?) throws {
        if let array = payload as? [Any] {
            comments = try WebSocketPayload.decode([Comment].self, data: array as Any)
                .sorted { $0.timestamp > $1.timestamp }
            return
        }
        if let dictionary = payload as? [String: Any] {
            if let values = dictionary["comments"] {
                comments = try WebSocketPayload.decode([Comment].self, data: values)
                    .sorted { $0.timestamp > $1.timestamp }
            }
            if let values = dictionary["replies"] {
                replies = try WebSocketPayload.decode([ReplyLog].self, data: values)
            }
        }
    }

    private func handleTTSEvent(_ event: TTSEvent) async {
        if event.status == "failed" {
            unattended.ttsStatus = "后端已报告 TTS 生成失败，未收到可推流音频。"
            return
        }
        do {
            let configuration = try backendConfiguration()
            unattended.ttsStatus = "收到后端 TTS WebSocket 事件，正在下载或解码音频。"
            let audio: TTSAudio
            if event.audioReference != nil || event.data != nil {
                audio = try await backendClient.resolveTTS(
                    reference: event.audioReference,
                    base64Data: event.data,
                    mimeType: event.mimeType,
                    configuration: configuration
                )
            } else if let text = event.text, !text.isEmpty {
                audio = try await backendClient.requestTTS(text: text, configuration: configuration)
            } else {
                throw ConfigurationError.missingAudio
            }
            unattended.enqueueTTS(audio)
        } catch {
            unattended.ttsStatus = "TTS 事件处理失败：\(error.localizedDescription)"
        }
    }

    private func mergeComment(_ comment: Comment) {
        comments.removeAll(where: { $0.id == comment.id })
        comments.insert(comment, at: 0)
        comments = Array(comments.prefix(500))
    }

    private func storeSecret(_ value: String, account: String) {
        do { try KeychainStore.set(value, for: account) }
        catch { globalAlert = error.localizedDescription }
    }
}

enum AppStateError: LocalizedError {
    case backendNotConfigured
    case computerNotConfigured
    case computerTokenMissing
    case emptyComment

    var errorDescription: String? {
        switch self {
        case .backendNotConfigured: return "后端服务未配置，请先填写服务地址。"
        case .computerNotConfigured: return "电脑服务未配置，请先填写局域网主机。"
        case .computerTokenMissing: return "电脑连接令牌未配置。"
        case .emptyComment: return "模拟评论不能为空。"
        }
    }
}
