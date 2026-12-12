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

    let publisher = RTMPPublisher()
    private let streamer = AssetPlaylistStreamer()
    private var pendingSource: PendingSource?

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

    private func handleRTMPState(_ state: RTMPState, message: String) {
        rtmpState = state
        rtmpMessage = message
        switch state {
        case .live:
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
