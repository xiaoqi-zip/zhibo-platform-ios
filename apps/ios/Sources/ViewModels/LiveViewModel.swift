import AVFoundation
import Combine
import Foundation
import Photos
import UIKit

@MainActor
final class LiveViewModel: ObservableObject {
    @Published private(set) var state: RTMPState = .idle
    @Published private(set) var statusMessage = "未推流。启用预览不会连接服务器。"
    @Published private(set) var cameraGranted = false
    @Published private(set) var microphoneGranted = false
    @Published private(set) var isPreparing = false
    @Published var lastError: String?

    @Published var cameraPosition: AVCaptureDevice.Position = .back
    @Published private(set) var cameraMessage = "轻点预览可设置对焦与测光位置。"
    @Published var mirrored = false {
        didSet { publisher.setMirrored(mirrored) }
    }
    @Published var muted = false {
        didSet { publisher.setMuted(muted) }
    }
    @Published var torchEnabled = false {
        didSet { publisher.setTorch(torchEnabled) }
    }
    @Published var zoomFactor: Double = 1 {
        didSet { publisher.setZoom(CGFloat(zoomFactor)) }
    }
    @Published var exposureBias: Double = 0 {
        didSet { publisher.setExposureBias(Float(exposureBias)) }
    }
    @Published var brightness: Double = 0 {
        didSet { updateVideoAppearance() }
    }
    @Published var contrast: Double = 1 {
        didSet { updateVideoAppearance() }
    }
    @Published var saturation: Double = 1 {
        didSet { updateVideoAppearance() }
    }
    @Published var watermarkEnabled = false {
        didSet { updateVideoAppearance() }
    }
    @Published private(set) var isRecording = false
    @Published private(set) var recordingMessage = "本地录制未开启。"
    @Published var autoReconnect = true
    @Published var resolution: VideoResolution = .hd720 {
        didSet {
            videoBitrateKbps = resolution.defaultBitrateKbps
            UserDefaults.standard.set(resolution.rawValue, forKey: Keys.resolution)
            applyEncoding()
        }
    }
    @Published var framesPerSecond = 30 {
        didSet {
            UserDefaults.standard.set(framesPerSecond, forKey: Keys.fps)
            applyEncoding()
        }
    }
    @Published var videoBitrateKbps = 2_500 {
        didSet {
            UserDefaults.standard.set(videoBitrateKbps, forKey: Keys.bitrate)
            applyEncoding()
        }
    }
    @Published var orientation: AVCaptureVideoOrientation = .portrait
    @Published private(set) var elapsed: TimeInterval = 0

    let publisher = RTMPPublisher()
    private var liveStartedAt: Date?
    private var durationTask: Task<Void, Never>?

    private enum Keys {
        static let resolution = "live.resolution"
        static let fps = "live.fps"
        static let bitrate = "live.bitrate"
    }

    init() {
        let defaults = UserDefaults.standard
        if let value = defaults.string(forKey: Keys.resolution), let saved = VideoResolution(rawValue: value) {
            resolution = saved
        }
        if defaults.object(forKey: Keys.fps) != nil {
            framesPerSecond = defaults.integer(forKey: Keys.fps)
        }
        if defaults.object(forKey: Keys.bitrate) != nil {
            videoBitrateKbps = defaults.integer(forKey: Keys.bitrate)
        } else {
            videoBitrateKbps = resolution.defaultBitrateKbps
        }
        publisher.onStateChange = { [weak self] state, message in
            Task { @MainActor in
                self?.handleState(state, message: message)
            }
        }
        publisher.onFatalError = { [weak self] message in
            Task { @MainActor in
                self?.lastError = message
            }
        }
        publisher.onRecordingChange = { [weak self] recording, message in
            Task { @MainActor in
                self?.isRecording = recording
                self?.recordingMessage = message
            }
        }
        updateVideoAppearance()
    }

    var appearance: VideoAppearanceConfiguration {
        VideoAppearanceConfiguration(
            brightness: brightness,
            contrast: contrast,
            saturation: saturation,
            watermarkEnabled: watermarkEnabled
        )
    }

    var encoding: StreamEncodingConfiguration {
        StreamEncodingConfiguration(
            resolution: resolution,
            framesPerSecond: framesPerSecond,
            videoBitrateKbps: videoBitrateKbps,
            audioBitrateKbps: 128
        )
    }

    func preparePreview() async {
        guard !isPreparing else { return }
        isPreparing = true
        defer { isPreparing = false }
        lastError = nil
        let permissions = await PermissionService.requestCameraAndMicrophone()
        cameraGranted = permissions.camera
        microphoneGranted = permissions.microphone
        guard permissions.camera, permissions.microphone else {
            lastError = "相机或麦克风权限未授权。请前往系统设置开启；当前不会推流。"
            statusMessage = "权限不足，预览与推流不可用。"
            return
        }
        publisher.applyEncoding(encoding)
        publisher.updateOrientation(orientation)
        publisher.attachCamera(position: cameraPosition, mirrored: mirrored)
        publisher.attachMicrophone()
        publisher.setMuted(muted)
        statusMessage = "相机预览已启用；尚未连接服务器。"
    }

    func start(target: RTMPTarget) async {
        guard !state.isActive else { return }
        if !cameraGranted || !microphoneGranted {
            await preparePreview()
        }
        guard cameraGranted, microphoneGranted else { return }
        lastError = nil
        publisher.attachCamera(position: cameraPosition, mirrored: mirrored)
        publisher.attachMicrophone()
        publisher.setMuted(muted)
        publisher.start(target: target, encoding: encoding, autoReconnect: autoReconnect)
    }

    func stop() {
        publisher.stop()
        durationTask?.cancel()
        durationTask = nil
        liveStartedAt = nil
        elapsed = 0
    }

    func leaveView() {
        if !state.isActive {
            publisher.detachCaptureDevices()
            cameraGranted = false
            microphoneGranted = false
            torchEnabled = false
            statusMessage = "未推流。启用预览不会连接服务器。"
        }
    }

    func handleBackground() {
        if state.isActive { stop() }
        if isRecording { publisher.stopRecording() }
        publisher.setTorch(false)
        torchEnabled = false
    }

    func flipCamera() {
        guard cameraGranted else { return }
        cameraPosition = cameraPosition == .back ? .front : .back
        mirrored = cameraPosition == .front
        publisher.attachCamera(position: cameraPosition, mirrored: mirrored)
        torchEnabled = false
        zoomFactor = 1
        exposureBias = 0
        cameraMessage = "已切换摄像头；变焦、曝光补偿和补光灯已重置。"
    }

    func focus(at point: CGPoint) {
        guard cameraGranted else { return }
        publisher.focus(at: point)
        cameraMessage = "已按轻点位置更新对焦与测光。"
    }

    func toggleRecording() async {
        if isRecording {
            publisher.stopRecording()
            return
        }
        guard cameraGranted else {
            lastError = "请先启用相机与麦克风预览，再开始本地录制。"
            return
        }
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else {
            lastError = "未获得相册写入权限，本地录制未开始。"
            return
        }
        lastError = nil
        publisher.startRecording()
    }

    func updateOrientation(_ deviceOrientation: UIDeviceOrientation) {
        let newOrientation: AVCaptureVideoOrientation
        switch deviceOrientation {
        case .landscapeLeft: newOrientation = .landscapeRight
        case .landscapeRight: newOrientation = .landscapeLeft
        case .portraitUpsideDown: newOrientation = .portraitUpsideDown
        default: newOrientation = .portrait
        }
        orientation = newOrientation
        publisher.updateOrientation(newOrientation)
    }

    private func updateVideoAppearance() {
        publisher.updateVideoAppearance(appearance)
    }

    private func applyEncoding() {
        publisher.applyEncoding(encoding)
    }

    private func handleState(_ state: RTMPState, message: String) {
        self.state = state
        statusMessage = message
        switch state {
        case .live:
            if liveStartedAt == nil { liveStartedAt = Date() }
            startDurationTimerIfNeeded()
        case .reconnecting:
            startDurationTimerIfNeeded()
        case .idle, .connecting, .error:
            if state == .idle || state == .error {
                durationTask?.cancel()
                durationTask = nil
                liveStartedAt = nil
                elapsed = 0
            }
        }
    }

    private func startDurationTimerIfNeeded() {
        guard durationTask == nil else { return }
        durationTask = Task { [weak self] in
            while !Task.isCancelled {
                if let startedAt = self?.liveStartedAt {
                    self?.elapsed = Date().timeIntervalSince(startedAt)
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}
