import Combine
import Foundation

@MainActor
final class UnattendedViewModel: ObservableObject {
    @Published private(set) var rtmpState: RTMPState = .idle
    @Published private(set) var rtmpMessage = "未推流。素材解码状态不代表服务器已确认发布。"
    @Published private(set) var sourceState: UnattendedSourceState = .idle
    @Published private(set) var sourceMessage = "尚未选择播放。"
    @Published private(set) var currentItemName = "未播放"
    @Published private(set) var currentItemNumber = 0
    @Published private(set) var currentItemCount = 0
    @Published private(set) var isStarting = false
    @Published var lastError: String?
    @Published var ttsStatus = "未收到 TTS 音频。收到后只有成功解码才会进入推流链路。"

    // 定时开播/停播（本地调度，App 重启后由界面恢复重设）
    @Published var scheduleStartEnabled: Bool = false {
        didSet { persistSchedule(); applySchedule() }
    }
    @Published var scheduleStopEnabled: Bool = false {
        didSet { persistSchedule(); applySchedule() }
    }
    @Published var scheduledStartDate: Date = Date().addingTimeInterval(3600) {
        didSet { persistSchedule(); applySchedule() }
    }
    @Published var scheduledStopDate: Date = Date().addingTimeInterval(7200) {
        didSet { persistSchedule(); applySchedule() }
    }
    @Published var speakWelcomeOnStart: Bool = true {
        didSet { UserDefaults.standard.set(speakWelcomeOnStart, forKey: ScheduleKeys.speakWelcome) }
    }

    var scheduleStartHandler: (@MainActor () async -> Void)?
    var scheduleStopHandler: (@MainActor () async -> Void)?
    private var scheduleStartTask: Task<Void, Never>?
    private var scheduleStopTask: Task<Void, Never>?

    private enum ScheduleKeys {
        static let startEnabled = "unattended.schedule.startEnabled"
        static let stopEnabled = "unattended.schedule.stopEnabled"
        static let startDate = "unattended.schedule.startDate"
        static let stopDate = "unattended.schedule.stopDate"
        static let speakWelcome = "unattended.speakWelcome"
    }

    let publisher = RTMPPublisher()
    private let streamer = AssetPlaylistStreamer()
    private var pendingSource: PendingSource?
    /// 欢迎语每次开播只播一次，避免自动重连成功后重复朗读。
    private var welcomePlayed = false

    private struct PendingSource {
        let items: [PlaylistItem]
        let mode: PlaybackMode
        let loop: Bool
        let audioMode: UnattendedAudioMode
    }

    init() {
        publisher.onStateChange = { [weak self] state, message in
            Task { @MainActor in
                self?.handleRTMPState(state, message: message)
            }
        }
        publisher.onFatalError = { [weak self] message in
            Task { @MainActor in
                guard let self else { return }
                self.lastError = message
                self.pendingSource = nil
                self.isStarting = false
                self.streamer.stop()
            }
        }
        streamer.onStateChange = { [weak self] state, message in
            Task { @MainActor in
                guard let self else { return }
                self.sourceState = state
                self.sourceMessage = message
                if state == .finished || state == .error {
                    self.publisher.stop()
                    if state == .error { self.lastError = message }
                }
            }
        }
        streamer.onPlaybackChange = { [weak self] name, number, count in
            Task { @MainActor in
                self?.currentItemName = name
                self?.currentItemNumber = number
                self?.currentItemCount = count
            }
        }
        streamer.onTTSStatus = { [weak self] message in
            Task { @MainActor in self?.ttsStatus = message }
        }

        let defaults = UserDefaults.standard
        scheduleStartEnabled = defaults.bool(forKey: ScheduleKeys.startEnabled)
        scheduleStopEnabled = defaults.bool(forKey: ScheduleKeys.stopEnabled)
        if let date = defaults.object(forKey: ScheduleKeys.startDate) as? Date { scheduledStartDate = date }
        if let date = defaults.object(forKey: ScheduleKeys.stopDate) as? Date { scheduledStopDate = date }
        if defaults.object(forKey: ScheduleKeys.speakWelcome) != nil {
            speakWelcomeOnStart = defaults.bool(forKey: ScheduleKeys.speakWelcome)
        }
    }

    var isActive: Bool {
        isStarting || rtmpState.isActive || sourceState == .preparing || sourceState == .playing
    }

    var canInjectTTS: Bool {
        rtmpState == .live && sourceState == .playing
    }

    func start(
        target: RTMPTarget,
        encoding: StreamEncodingConfiguration,
        appearance: VideoAppearanceConfiguration,
        autoReconnect: Bool,
        playlist: PlaylistStore
    ) async {
        guard !isActive, !isStarting else { return }
        guard !playlist.items.isEmpty else {
            lastError = "请先导入至少一个包含视频轨的素材。"
            return
        }
        isStarting = true
        lastError = nil
        welcomePlayed = false
        pendingSource = PendingSource(
            items: playlist.items,
            mode: playlist.playbackMode,
            loop: playlist.loops,
            audioMode: playlist.audioMode
        )
        publisher.updateVideoAppearance(appearance)
        publisher.start(target: target, encoding: encoding, autoReconnect: autoReconnect)
    }

    func stop() {
        pendingSource = nil
        isStarting = false
        streamer.stop()
        publisher.stop()
        SpeechService.shared.stop()
        currentItemName = "未播放"
        currentItemNumber = 0
        currentItemCount = 0
    }

    func enqueueTTS(_ audio: TTSAudio) {
        do {
            ttsStatus = "音频已下载，等待解码并送入推流音频链路。"
            try streamer.enqueueTTS(audio)
        } catch {
            ttsStatus = error.localizedDescription
            lastError = error.localizedDescription
        }
    }

    // MARK: - 定时调度

    private func persistSchedule() {
        let defaults = UserDefaults.standard
        defaults.set(scheduleStartEnabled, forKey: ScheduleKeys.startEnabled)
        defaults.set(scheduleStopEnabled, forKey: ScheduleKeys.stopEnabled)
        defaults.set(scheduledStartDate, forKey: ScheduleKeys.startDate)
        defaults.set(scheduledStopDate, forKey: ScheduleKeys.stopDate)
    }

    /// 根据当前设置启动/重置定时任务。回调由界面注入。
    func applySchedule() {
        scheduleStartTask?.cancel()
        scheduleStopTask?.cancel()
        let now = Date()
        if scheduleStartEnabled, scheduledStartDate > now {
            let date = scheduledStartDate
            scheduleStartTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0, date.timeIntervalSinceNow) * 1_000_000_000))
                // 回调尚未由界面注入时不要清掉开关，否则用户设置会被静默丢弃。
                guard let self, !Task.isCancelled, let handler = self.scheduleStartHandler else { return }
                await handler()
                self.scheduleStartEnabled = false
            }
        }
        if scheduleStopEnabled, scheduledStopDate > now {
            let date = scheduledStopDate
            scheduleStopTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0, date.timeIntervalSinceNow) * 1_000_000_000))
                guard let self, !Task.isCancelled, let handler = self.scheduleStopHandler else { return }
                await handler()
                self.scheduleStopEnabled = false
            }
        }
    }

    private func handleRTMPState(_ state: RTMPState, message: String) {
        rtmpState = state
        rtmpMessage = message
        switch state {
        case .live:
            if speakWelcomeOnStart, !welcomePlayed, let welcome = ScriptLibrary.shared.welcomeScript {
                welcomePlayed = true
                SpeechService.shared.speak(welcome.content)
            }
            guard let source = pendingSource else { return }
            pendingSource = nil
            Task { await startPendingSource(source) }
        case .idle, .error:
            pendingSource = nil
            isStarting = false
        case .connecting, .reconnecting:
            break
        }
    }

    private func startPendingSource(_ source: PendingSource) async {
        do {
            try await streamer.start(
                items: source.items,
                mode: source.mode,
                loop: source.loop,
                audioMode: source.audioMode,
                stream: publisher.stream
            )
        } catch is CancellationError {
            streamer.stop()
        } catch {
            streamer.stop()
            publisher.stop()
            lastError = error.localizedDescription
        }
        isStarting = false
    }
}
