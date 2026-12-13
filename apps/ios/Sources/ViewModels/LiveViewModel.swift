import AVFoundation
import Combine
import Foundation
import Photos
import UIKit

@MainActor
final class LiveViewModel: ObservableObject {
    /// 可选帧率档位，正常直播与无人直播共用。
    static let frameRateOptions = [12, 15, 24, 25, 30, 48, 50, 60]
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
    @Published var watermarkText = "栖息智播" {
        didSet {
            UserDefaults.standard.set(watermarkText, forKey: Keys.watermark)
            updateVideoAppearance()
        }
    }
    @Published private(set) var isRecording = false
    @Published private(set) var recordingMessage = "本地录制未开启。"
    @Published var recordingSegmentMinutes: Int = 0 {
        didSet {
            UserDefaults.standard.set(recordingSegmentMinutes, forKey: Keys.segmentMinutes)
            if isRecording { restartSegmentLoop() }
        }
    }
    private var segmentTask: Task<Void, Never>?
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
    @Published var videoBitrateMode: VideoBitrateMode = .abr {
        didSet {
            UserDefaults.standard.set(videoBitrateMode.rawValue, forKey: Keys.bitrateMode)
            applyEncoding()
        }
    }
    @Published var profile: VideoProfile = .high {
        didSet {
            UserDefaults.standard.set(profile.rawValue, forKey: Keys.profile)
            // Baseline 不支持 B 帧，切换后强制关闭，避免编码器报错。
            if !profile.supportsBFrame, allowBFrame { allowBFrame = false }
            applyEncoding()
        }
    }
    @Published var keyFrameIntervalSeconds = 2 {
        didSet {
            UserDefaults.standard.set(keyFrameIntervalSeconds, forKey: Keys.keyFrame)
            applyEncoding()
        }
    }
    @Published var allowBFrame = false {
        didSet {
            UserDefaults.standard.set(allowBFrame, forKey: Keys.bFrame)
            applyEncoding()
        }
    }
    @Published var scalingMode: VideoScalingMode = .trim {
        didSet {
            UserDefaults.standard.set(scalingMode.rawValue, forKey: Keys.scaling)
            applyEncoding()
        }
    }
    @Published var audioBitrateKbps = 128 {
        didSet {
            UserDefaults.standard.set(audioBitrateKbps, forKey: Keys.audioBitrate)
            applyEncoding()
        }
    }
    @Published var audioChannels: AudioChannels = .stereo {
        didSet {
            UserDefaults.standard.set(audioChannels.rawValue, forKey: Keys.audioChannels)
            applyEncoding()
        }
    }
    @Published var reconnectMaxAttempts = 5 {
        didSet {
            UserDefaults.standard.set(reconnectMaxAttempts, forKey: Keys.reconnectMax)
        }
    }
    @Published var reconnectBackoff: ReconnectPolicy.BackoffMode = .exponential {
        didSet {
            UserDefaults.standard.set(reconnectBackoff.rawValue, forKey: Keys.reconnectBackoff)
        }
    }
    @Published var orientation: AVCaptureVideoOrientation = .portrait
    @Published var orientationLocked = false
    @Published var filterPreset: FilterPreset = .natural {
        didSet {
            UserDefaults.standard.set(filterPreset.rawValue, forKey: Keys.filter)
            applyFilterPreset()
        }
    }
    @Published var keepScreenAwake = true {
        didSet {
            UserDefaults.standard.set(keepScreenAwake, forKey: Keys.keepAwake)
            applyIdleTimer()
        }
    }
    /// 0 表示不自动停止，单位分钟。
    @Published var autoStopMinutes = 0
    /// 开播倒计时秒数，0 表示立即开播。
    @Published var startCountdownSeconds = 0
    @Published private(set) var countdownRemaining = 0
    @Published private(set) var diagnostics = CameraDiagnostics()
    @Published private(set) var streamBitrateKbps = 0
    @Published private(set) var elapsed: TimeInterval = 0

    let publisher = RTMPPublisher()
    private var liveStartedAt: Date?
    private var durationTask: Task<Void, Never>?
    private var lastSampleBytes: Int64 = 0
    private var lastSampleTime: Date?
    private var templateObserver: NSObjectProtocol?

    private enum Keys {
        static let resolution = "live.resolution"
        static let fps = "live.fps"
        static let bitrate = "live.bitrate"
        static let bitrateMode = "live.bitrate-mode"
        static let profile = "live.profile"
        static let keyFrame = "live.keyframe-interval"
        static let bFrame = "live.allow-b-frame"
        static let scaling = "live.scaling-mode"
        static let audioBitrate = "live.audio-bitrate"
        static let audioChannels = "live.audio-channels"
        static let reconnectMax = "live.reconnect-max"
        static let reconnectBackoff = "live.reconnect-backoff"
        static let filter = "live.filter"
        static let keepAwake = "live.keep-awake"
        static let watermark = "live.watermark-text"
        static let segmentMinutes = "live.recording-segment-minutes"
    }

    init() {
        let defaults = UserDefaults.standard
        if let value = defaults.string(forKey: Keys.resolution), let saved = VideoResolution(rawValue: value) {
            resolution = saved
        }
        if defaults.object(forKey: Keys.fps) != nil {
            framesPerSecond = defaults.integer(forKey: Keys.fps)
        }
        if defaults.object(forKey: Keys.segmentMinutes) != nil {
            recordingSegmentMinutes = defaults.integer(forKey: Keys.segmentMinutes)
        }
        if defaults.object(forKey: Keys.bitrate) != nil {
            videoBitrateKbps = defaults.integer(forKey: Keys.bitrate)
        } else {
            videoBitrateKbps = resolution.defaultBitrateKbps
        }
        if let value = defaults.string(forKey: Keys.bitrateMode), let saved = VideoBitrateMode(rawValue: value) {
            videoBitrateMode = saved
        }
        // 先恢复 B 帧，再恢复 profile，确保切到 Baseline 时能把 B 帧强制关掉。
        if defaults.object(forKey: Keys.bFrame) != nil {
            allowBFrame = defaults.bool(forKey: Keys.bFrame)
        }
        if let value = defaults.string(forKey: Keys.profile), let saved = VideoProfile(rawValue: value) {
            profile = saved
        }
        if defaults.object(forKey: Keys.keyFrame) != nil {
            keyFrameIntervalSeconds = defaults.integer(forKey: Keys.keyFrame)
        }
        if let value = defaults.string(forKey: Keys.scaling), let saved = VideoScalingMode(rawValue: value) {
            scalingMode = saved
        }
        if defaults.object(forKey: Keys.audioBitrate) != nil {
            audioBitrateKbps = defaults.integer(forKey: Keys.audioBitrate)
        }
        if let value = defaults.string(forKey: Keys.audioChannels), let raw = Int(value), let saved = AudioChannels(rawValue: raw) {
            audioChannels = saved
        }
        if defaults.object(forKey: Keys.reconnectMax) != nil {
            reconnectMaxAttempts = defaults.integer(forKey: Keys.reconnectMax)
        }
        if let value = defaults.string(forKey: Keys.reconnectBackoff), let saved = ReconnectPolicy.BackoffMode(rawValue: value) {
            reconnectBackoff = saved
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
                guard let self else { return }
                self.isRecording = recording
                self.recordingMessage = message
                if !recording { self.stopSegmentLoop() }
            }
        }
        if let saved = defaults.string(forKey: Keys.filter), let preset = FilterPreset(rawValue: saved) {
            filterPreset = preset
            let values = preset.values
            brightness = values.brightness
            contrast = values.contrast
            saturation = values.saturation
        }
        if defaults.object(forKey: Keys.keepAwake) != nil {
            keepScreenAwake = defaults.bool(forKey: Keys.keepAwake)
        }
        if let saved = defaults.string(forKey: Keys.watermark), !saved.isEmpty {
            watermarkText = saved
        }
        syncReconnectPolicy()
        updateVideoAppearance()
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

    /// 设置模板 / 场景预设应用后，从 UserDefaults 重新读取所有持久化参数并刷新推流器。
    func reloadFromDefaults() {
        let defaults = UserDefaults.standard
        if let value = defaults.string(forKey: Keys.resolution), let saved = VideoResolution(rawValue: value) {
            resolution = saved
        }
        if defaults.object(forKey: Keys.fps) != nil {
            framesPerSecond = defaults.integer(forKey: Keys.fps)
        }
        if defaults.object(forKey: Keys.segmentMinutes) != nil {
            recordingSegmentMinutes = defaults.integer(forKey: Keys.segmentMinutes)
        }
        if defaults.object(forKey: Keys.bitrate) != nil {
            videoBitrateKbps = defaults.integer(forKey: Keys.bitrate)
        }
        if let value = defaults.string(forKey: Keys.bitrateMode), let saved = VideoBitrateMode(rawValue: value) {
            videoBitrateMode = saved
        }
        if defaults.object(forKey: Keys.bFrame) != nil {
            allowBFrame = defaults.bool(forKey: Keys.bFrame)
        }
        if let value = defaults.string(forKey: Keys.profile), let saved = VideoProfile(rawValue: value) {
            profile = saved
        }
        if defaults.object(forKey: Keys.keyFrame) != nil {
            keyFrameIntervalSeconds = defaults.integer(forKey: Keys.keyFrame)
        }
        if let value = defaults.string(forKey: Keys.scaling), let saved = VideoScalingMode(rawValue: value) {
            scalingMode = saved
        }
        if defaults.object(forKey: Keys.audioBitrate) != nil {
            audioBitrateKbps = defaults.integer(forKey: Keys.audioBitrate)
        }
        if let value = defaults.string(forKey: Keys.audioChannels), let raw = Int(value), let saved = AudioChannels(rawValue: raw) {
            audioChannels = saved
        }
        if defaults.object(forKey: Keys.reconnectMax) != nil {
            reconnectMaxAttempts = defaults.integer(forKey: Keys.reconnectMax)
        }
        if let value = defaults.string(forKey: Keys.reconnectBackoff), let saved = ReconnectPolicy.BackoffMode(rawValue: value) {
            reconnectBackoff = saved
        }
        if defaults.object(forKey: Keys.keepAwake) != nil {
            keepScreenAwake = defaults.bool(forKey: Keys.keepAwake)
        }
        if let saved = defaults.string(forKey: Keys.watermark), !saved.isEmpty {
            watermarkText = saved
        }
        if let saved = defaults.string(forKey: Keys.filter), let preset = FilterPreset(rawValue: saved) {
            filterPreset = preset
            let values = preset.values
            brightness = values.brightness
            contrast = values.contrast
            saturation = values.saturation
        }
        syncReconnectPolicy()
        updateVideoAppearance()
    }

    /// 把界面上的重连策略同步到推流器，开播前调用一次确保最新。
    private func syncReconnectPolicy() {
        publisher.reconnectPolicy = ReconnectPolicy(
            enabled: autoReconnect,
            maxAttempts: max(1, reconnectMaxAttempts),
            backoff: reconnectBackoff
        )
    }

    var appearance: VideoAppearanceConfiguration {
        VideoAppearanceConfiguration(
            brightness: brightness,
            contrast: contrast,
            saturation: saturation,
            watermarkEnabled: watermarkEnabled,
            watermarkText: watermarkText
        )
    }

    var encoding: StreamEncodingConfiguration {
        StreamEncodingConfiguration(
            resolution: resolution,
            framesPerSecond: framesPerSecond,
            videoBitrateKbps: videoBitrateKbps,
            videoBitrateMode: videoBitrateMode,
            profile: profile,
            keyFrameIntervalSeconds: Int32(keyFrameIntervalSeconds),
            allowBFrame: allowBFrame,
            scalingMode: scalingMode,
            audioBitrateKbps: audioBitrateKbps,
            audioChannels: audioChannels
        )
    }

    func preparePreview() async {
        guard !isPreparing else { return }
        isPreparing = true
        defer { isPreparing = false }
        lastError = nil

        // 相机是预览的前提；麦克风失败不影响画面显示。
        let cameraAllowed = await PermissionService.requestCamera()
        cameraGranted = cameraAllowed

        if cameraAllowed {
            startCameraPreview()
        } else {
            lastError = "相机权限未授权，无法显示预览。请到「设置 → 栖息智播」打开相机。"
            statusMessage = "相机权限不足，预览不可用。"
        }

        let microphoneAllowed = await PermissionService.requestMicrophone()
        microphoneGranted = microphoneAllowed
        if microphoneAllowed {
            publisher.attachMicrophone()
            publisher.setMuted(muted)
        } else if cameraAllowed {
            statusMessage = "预览可看，但麦克风未授权，推流不会带声音。"
        }
    }

    /// 进入页面时若相机权限已授予，直接起预览，不弹窗。
    func autoStartPreviewIfPossible() async {
        guard !state.isActive else { return }
        let cameraStatus = PermissionService.status(for: .video)
        cameraGranted = cameraStatus == .authorized
        let micStatus = PermissionService.status(for: .audio)
        microphoneGranted = micStatus == .authorized
        guard cameraStatus == .authorized else { return }
        startCameraPreview()
        if micStatus == .authorized {
            publisher.attachMicrophone()
            publisher.setMuted(muted)
        }
    }

    /// 无人直播需要独占摄像头，先让出采集。
    func suspendPreview() {
        publisher.detachCaptureDevices()
    }

    private func startCameraPreview() {
        publisher.applyEncoding(encoding)
        publisher.updateOrientation(orientation)
        publisher.attachCamera(position: cameraPosition, mirrored: mirrored)
        publisher.ensurePreviewRunning()
        statusMessage = "相机预览已启用；尚未连接服务器。"
    }

    var attachedCameraName: String {
        publisher.attachedCameraName ?? "未挂载"
    }

    /// 采集链路真实状态，供诊断卡片逐秒刷新。
    func refreshDiagnostics() {
        let info = publisher.captureDiagnostics()
        if info != diagnostics {
            diagnostics = info
        }
    }

    /// 复位采集管线并重新挂载当前摄像头。
    func restartCapture() {
        lastError = nil
        publisher.restartCapture(position: cameraPosition, mirrored: mirrored)
        statusMessage = "已复位采集管线，正在重新挂载相机。"
        refreshDiagnostics()
    }

    var permissionSummary: String {
        "相机：\(PermissionService.describe(.video)) · 麦克风：\(PermissionService.describe(.audio))"
    }

    func start(target: RTMPTarget) async {
        guard !state.isActive else { return }
        if !cameraGranted {
            await preparePreview()
        }
        guard cameraGranted else { return }
        lastError = nil
        if startCountdownSeconds > 0 {
            for remaining in stride(from: startCountdownSeconds, through: 1, by: -1) {
                countdownRemaining = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            countdownRemaining = 0
        }
        publisher.attachCamera(position: cameraPosition, mirrored: mirrored)
        if microphoneGranted {
            publisher.attachMicrophone()
        }
        publisher.setMuted(muted || !microphoneGranted)
        publisher.ensurePreviewRunning()
        syncReconnectPolicy()
        publisher.start(target: target, encoding: encoding, autoReconnect: autoReconnect)
    }

    func stop() {
        publisher.stop()
        durationTask?.cancel()
        durationTask = nil
        liveStartedAt = nil
        elapsed = 0
        streamBitrateKbps = 0
        lastSampleBytes = 0
        lastSampleTime = nil
        countdownRemaining = 0
        applyIdleTimer()
    }

    func leaveView() {
        guard !state.isActive else { return }
        if torchEnabled {
            torchEnabled = false
            publisher.setTorch(false)
        }
    }

    func handleBackground() {
        if state.isActive { stop() }
        if isRecording {
            stopSegmentLoop()
            publisher.stopRecording()
        }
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
            stopSegmentLoop()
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
        startSegmentLoop()
    }

    // MARK: - 录制分段

    private func startSegmentLoop() {
        stopSegmentLoop()
        let minutes = recordingSegmentMinutes
        guard minutes > 0 else { return }
        segmentTask = Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: UInt64(minutes * 60) * 1_000_000_000)
                if Task.isCancelled { return }
                guard let self, self.isRecording else { return }
                self.publisher.stopRecording()
                // stopRecording 会立刻把录制状态置为 false，无法用它判断上一段是否写完，
                // 因此固定等待写盘完成，避免新分段覆盖仍未结束的旧文件。
                for _ in 0..<20 {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    if Task.isCancelled { return }
                }
                guard !Task.isCancelled else { return }
                self.publisher.startRecording()
            }
        }
    }

    private func stopSegmentLoop() {
        segmentTask?.cancel()
        segmentTask = nil
    }

    private func restartSegmentLoop() {
        guard isRecording else { return }
        startSegmentLoop()
    }

    func updateOrientation(_ deviceOrientation: UIDeviceOrientation) {
        guard !orientationLocked else { return }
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
        applyIdleTimer()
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
                guard let self else { return }
                if let startedAt = self.liveStartedAt {
                    let current = Date().timeIntervalSince(startedAt)
                    self.elapsed = current
                    self.sampleBitrate()
                    if self.autoStopMinutes > 0, current >= Double(self.autoStopMinutes) * 60 {
                        self.stop()
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    /// 用累计已发送字节数估算实时码率。
    private func sampleBitrate() {
        let now = Date()
        let bytes = publisher.totalBytesOut
        defer {
            lastSampleBytes = bytes
            lastSampleTime = now
        }
        guard let last = lastSampleTime else { return }
        let interval = now.timeIntervalSince(last)
        guard interval > 0 else { return }
        let delta = bytes - lastSampleBytes
        guard delta >= 0 else { return }
        streamBitrateKbps = Int(Double(delta) * 8 / interval / 1_000)
    }

    private func applyFilterPreset() {
        let values = filterPreset.values
        brightness = values.brightness
        contrast = values.contrast
        saturation = values.saturation
    }

    private func applyIdleTimer() {
        // 直播时勿扰也会保持屏幕常亮，即使单独的「屏幕常亮」开关关闭。
        UIApplication.shared.isIdleTimerDisabled =
            (keepScreenAwake || AppPrefs.shared.dndWhileLive) && state.isActive
    }
}
