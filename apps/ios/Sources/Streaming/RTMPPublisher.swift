import AVFoundation
import CoreMedia
import Dispatch
import Foundation
import HaishinKit
import Photos
import UIKit
import VideoToolbox

enum RTMPState: String {
    case idle
    case connecting
    case live
    case reconnecting
    case error

    var title: String {
        switch self {
        case .idle: return "未推流"
        case .connecting: return "正在连接"
        case .live: return "推流中"
        case .reconnecting: return "等待重连"
        case .error: return "推流异常"
        }
    }

    var isActive: Bool {
        self == .connecting || self == .live || self == .reconnecting
    }
}

enum VideoResolution: String, Codable, CaseIterable, Identifiable {
    case sd360
    case sd480
    case sd540
    case hd720
    case hd1080

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sd360: return "360p"
        case .sd480: return "480p"
        case .sd540: return "540p"
        case .hd720: return "720p"
        case .hd1080: return "1080p"
        }
    }

    var defaultBitrateKbps: Int {
        switch self {
        case .sd360: return 800
        case .sd480: return 1_200
        case .sd540: return 1_500
        case .hd720: return 2_500
        case .hd1080: return 4_500
        }
    }

    func size(isLandscape: Bool) -> CGSize {
        let longSide: CGFloat
        let shortSide: CGFloat
        switch self {
        case .sd360:
            longSide = 640
            shortSide = 360
        case .sd480:
            longSide = 854
            shortSide = 480
        case .sd540:
            longSide = 960
            shortSide = 540
        case .hd720:
            longSide = 1_280
            shortSide = 720
        case .hd1080:
            longSide = 1_920
            shortSide = 1_080
        }
        return isLandscape
            ? CGSize(width: longSide, height: shortSide)
            : CGSize(width: shortSide, height: longSide)
    }

    var sessionPreset: AVCaptureSession.Preset {
        // 低分辨率用 720p 采集再缩放，避免部分机型不支持低分辨率预设。
        switch self {
        case .sd360, .sd480, .sd540, .hd720: return .hd1280x720
        case .hd1080: return .hd1920x1080
        }
    }
}

/// 视频码率控制模式。HaishinKit 仅支持平均码率(ABR)与固定码率(CBR)，VBR 不开放。
enum VideoBitrateMode: String, CaseIterable, Identifiable {
    case abr
    case cbr

    var id: String { rawValue }

    var title: String {
        switch self {
        case .abr: return "ABR 平均码率"
        case .cbr: return "CBR 固定码率"
        }
    }

    var hkValue: VideoCodecSettings.BitRateMode {
        switch self {
        case .abr: return .average
        case .cbr: return .constant
        }
    }
}

/// H.264 编码 Profile。Baseline 兼容最好但不支持 B 帧；High 压缩率最高。
enum VideoProfile: String, CaseIterable, Identifiable {
    case baseline
    case main
    case high

    var id: String { rawValue }

    var title: String {
        switch self {
        case .baseline: return "Baseline 兼容"
        case .main: return "Main 均衡"
        case .high: return "High 高效"
        }
    }

    var profileLevel: String {
        switch self {
        case .baseline: return kVTProfileLevel_H264_Baseline_AutoLevel as String
        case .main: return kVTProfileLevel_H264_Main_AutoLevel as String
        case .high: return kVTProfileLevel_H264_High_AutoLevel as String
        }
    }

    /// Baseline 不允许 B 帧，需强制关闭。
    var supportsBFrame: Bool {
        self != .baseline
    }
}

/// 编码缩放模式：裁剪铺满 / 留黑边完整 / 拉伸。
enum VideoScalingMode: String, CaseIterable, Identifiable {
    case trim
    case letterbox
    case normal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .trim: return "裁剪铺满"
        case .letterbox: return "留黑边完整"
        case .normal: return "拉伸适应"
        }
    }

    var hkValue: VideoCodecSettings.ScalingMode {
        switch self {
        case .trim: return .trim
        case .letterbox: return .letterbox
        case .normal: return .normal
        }
    }
}

/// 音频输出声道。单声道省码率，立体声听感好。
enum AudioChannels: Int, CaseIterable, Identifiable {
    case mono = 1
    case stereo = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .mono: return "单声道"
        case .stereo: return "立体声"
        }
    }

    /// HaishinKit 用 outputChannelsMap 描述输出到输入的声道映射。
    var outputChannelsMap: [Int: Int] {
        switch self {
        case .mono: return [0: 0]
        case .stereo: return [0: 0, 1: 1]
        }
    }
}

/// 采集链路诊断信息，用于定位“有权限但预览黑屏”。
struct CameraDiagnostics: Equatable {
    var sessionRunning = false
    var mixerRunning = false
    var inputCount = 0
    var outputCount = 0
    var preset = "-"
    var captureSize = "-"
    var cameraName = "未挂载"
    var previewLink = "未知"

    var summaryText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return """
        App: 知栖智播 \(version) (\(build))
        权限相机: \(PermissionService.describe(.video))
        权限麦克风: \(PermissionService.describe(.audio))
        相机设备: \(cameraName)
        采集尺寸: \(captureSize)
        会话预设: \(preset)
        采集会话运行: \(sessionRunning ? "是" : "否")
        采集管线运行: \(mixerRunning ? "是" : "否")
        输入/输出数: \(inputCount)/\(outputCount)
        预览连接: \(previewLink)
        """
    }
}

/// 简易滤镜预设：直接映射到 CIColorControls 的亮度 / 对比度 / 饱和度。
enum FilterPreset: String, CaseIterable, Identifiable {
    case natural
    case bright
    case warm
    case cool
    case vivid
    case mono

    var id: String { rawValue }

    var title: String {
        switch self {
        case .natural: return "原图"
        case .bright: return "清透"
        case .warm: return "暖阳"
        case .cool: return "冷调"
        case .vivid: return "鲜艳"
        case .mono: return "黑白"
        }
    }

    /// (亮度, 对比度, 饱和度)
    var values: (brightness: Double, contrast: Double, saturation: Double) {
        switch self {
        case .natural: return (0, 1, 1)
        case .bright: return (0.06, 1.08, 1.10)
        case .warm: return (0.03, 1.05, 1.22)
        case .cool: return (-0.02, 1.06, 0.92)
        case .vivid: return (0.01, 1.14, 1.38)
        case .mono: return (0.02, 1.12, 0)
        }
    }
}

/// 断线重连策略。
struct ReconnectPolicy: Equatable {
    enum BackoffMode: String, CaseIterable, Identifiable {
        case fixed
        case linear
        case exponential

        var id: String { rawValue }

        var title: String {
            switch self {
            case .fixed: return "固定间隔"
            case .linear: return "线性递增"
            case .exponential: return "指数退避"
            }
        }
    }

    var enabled = true
    var maxAttempts = 5
    var backoff: BackoffMode = .exponential
    /// 基础延迟（秒），退避策略以此为基数计算。
    var baseDelay = 2.0

    func delay(forAttempt attempt: Int) -> TimeInterval {
        let n = max(1, attempt)
        switch backoff {
        case .fixed: return baseDelay
        case .linear: return min(baseDelay * Double(n), 30)
        case .exponential: return min(pow(2.0, Double(n - 1)) * baseDelay * 0.5 + baseDelay * 0.5, 30)
        }
    }
}

struct StreamEncodingConfiguration: Equatable {
    var resolution: VideoResolution = .hd720
    var framesPerSecond: Int = 30
    var videoBitrateKbps: Int = 2_500
    var videoBitrateMode: VideoBitrateMode = .abr
    var profile: VideoProfile = .high
    /// 关键帧间隔（秒）。
    var keyFrameIntervalSeconds: Int32 = 2
    /// 是否允许 B 帧（重排）。Baseline profile 下会被强制关闭。
    var allowBFrame = false
    var scalingMode: VideoScalingMode = .trim
    var audioBitrateKbps: Int = 128
    var audioChannels: AudioChannels = .stereo
}

final class RTMPPublisher: NSObject {
    private let connection: RTMPConnection
    let stream: RTMPStream

    var onStateChange: ((RTMPState, String) -> Void)?
    var onFatalError: ((String) -> Void)?
    var onRecordingChange: ((Bool, String) -> Void)?

    private let videoEffect = LiveVideoEffect()
    private let cameraQueue = DispatchQueue(label: "com.qicheng.zhibo.camera")
    private var currentCamera: AVCaptureDevice?
    private weak var previewLayerRef: AVCaptureVideoPreviewLayer?
    private var lastPreviewLink = "未知"
    private var isRecording = false

    private var target: RTMPTarget?
    private var encoding = StreamEncodingConfiguration()
    /// 镜像状态只用于界面显示，实际镜像由预览层完成
    private(set) var mirrored = false
    private var isManuallyStopped = true
    private var retryAttempt = 0
    var reconnectPolicy = ReconnectPolicy()
    private var reconnectWorkItem: DispatchWorkItem?
    private var isLandscape = false

    override init() {
        let connection = RTMPConnection()
        self.connection = connection
        self.stream = RTMPStream(connection: connection)
        super.init()
        // connection.timeout 不能在 init 里设置：RTMPConnection.socket 是隐式解包可选，
        // 仅在 connect() 内部创建，此时解包会触发 SIGTRAP 导致启动闪退。
        // 改到 start() 中 connection.connect(...) 之后设置。
        connection.addEventListener(.rtmpStatus, selector: #selector(rtmpStatusHandler(_:)), observer: self)
        connection.addEventListener(.ioError, selector: #selector(rtmpErrorHandler(_:)), observer: self)
        stream.mixer.recorder.delegate = self
        stream.registerVideoEffect(videoEffect)
        applyEncoding(encoding)
    }

    deinit {
        reconnectWorkItem?.cancel()
        connection.removeEventListener(.rtmpStatus, selector: #selector(rtmpStatusHandler(_:)), observer: self)
        connection.removeEventListener(.ioError, selector: #selector(rtmpErrorHandler(_:)), observer: self)
        if isRecording { stream.stopRecording() }
        connection.close()
    }

    func start(target: RTMPTarget, encoding: StreamEncodingConfiguration, autoReconnect: Bool) {
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        self.target = target
        reconnectPolicy.enabled = autoReconnect
        self.retryAttempt = 0
        self.isManuallyStopped = false
        applyEncoding(encoding)
        emit(.connecting, "正在连接 RTMP 服务器；尚未收到发布确认。")
        connection.connect(target.server)
        // 必须在 connect() 之后设置：此时 socket 已创建，setter 解包才安全。
        connection.timeout = 10
    }

    func stop() {
        isManuallyStopped = true
        reconnectPolicy.enabled = false
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        connection.close()
        updateIdleTimer(disabled: false)
        emit(.idle, "已停止推流。")
    }

    /// 已发送字节数。仅在连接建立后读取，避免解包尚未创建的 socket。
    var totalBytesOut: Int64 {
        connection.connected ? connection.totalBytesOut : 0
    }

    /// 采集会话，供原生预览层直接绑定。
    var previewSession: AVCaptureSession {
        stream.mixer.session
    }

    /// 采集会话守护定时器：部分系统路径会在启动几秒后把会话停掉，这里负责重新拉起。
    private var previewWatchdog: DispatchSourceTimer?

    /// 启动会话守护，每秒检查一次，会话停了就重新启动。
    private func startPreviewWatchdog() {
        stream.lockQueue.async { [weak self] in
            guard let self else { return }
            self.previewWatchdog?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: self.stream.lockQueue)
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                let session = self.stream.mixer.session
                guard !session.inputs.isEmpty else { return }
                if !session.isRunning {
                    session.startRunning()
                }
            }
            timer.resume()
            self.previewWatchdog = timer
        }
    }

    private func stopPreviewWatchdog() {
        stream.lockQueue.async { [weak self] in
            self?.previewWatchdog?.cancel()
            self?.previewWatchdog = nil
        }
    }

    /// 当前已挂载的相机名称，用于界面诊断。
    private(set) var attachedCameraName: String?

    /// 显式启动采集管线，确保预览能拿到帧。
    /// 必须排到与 attachCamera 同一条 lockQueue 上：attachCamera 是异步挂载输入，
    /// 若在输入加入前就 startRunning，会话会因“没有输入”启动失败且之后不会自动恢复。
    /// 启动前先补预览连接，整个配置过程都在同一条串行队列上，避免与推流管线并发配置会话。
    func ensurePreviewRunning() {
        let mixer = stream.mixer
        let session = mixer.session
        startPreviewWatchdog()
        stream.lockQueue.async { [weak self] in
            self?.repairPreviewLinkLocked()
            // 输入挂载是异步的：若此时还没有输入，启动会失败，而框架仍把标志记为已运行，
            // 之后不再尝试启动，画面就永远停在一帧。这里直接启动会话本体，确保真正出帧。
            if !session.inputs.isEmpty, !session.isRunning {
                session.startRunning()
            }
            if !mixer.isRunning.value {
                mixer.startRunning()
            }
        }
        // 输入可能仍在挂载中，稍后在同一串行队列上补启动一次
        stream.lockQueue.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.repairPreviewLinkLocked()
            if !session.inputs.isEmpty, !session.isRunning {
                session.startRunning()
            }
        }
    }

    /// 预览视图创建后登记，便于在采集串行队列上补预览连接。
    func registerPreviewLayer(_ layer: AVCaptureVideoPreviewLayer) {
        previewLayerRef = layer
        if layer.connection != nil {
            updatePreviewLink(true, "系统自动连接")
        } else {
            updatePreviewLink(false, "等待采集启动")
        }
    }

    /// 必须在 stream.lockQueue 上调用。
    /// HaishinKit 在 iOS 13+ 用 addInputWithNoConnections 挂输入，系统不会自动给预览层建连接，
    /// 表现为有权限、会话在跑、画面全黑，这里手工补一条预览连接。
    private func repairPreviewLinkLocked() {
        guard let layer = previewLayerRef else {
            updatePreviewLink(false, "预览视图未就绪")
            return
        }
        let session = stream.mixer.session
        guard layer.session === session else {
            updatePreviewLink(false, "预览层未绑定会话")
            return
        }
        if layer.connection != nil {
            updatePreviewLink(true, "系统自动连接")
            return
        }
        guard let input = session.inputs.compactMap({ $0 as? AVCaptureDeviceInput }).first,
              let port = input.ports.first(where: { $0.mediaType == .video }) else {
            updatePreviewLink(false, "会话里没有视频输入")
            return
        }
        let connection: AVCaptureConnection? = AVCaptureConnection(inputPort: port, videoPreviewLayer: layer)
        session.beginConfiguration()
        if let connection, session.canAddConnection(connection) {
            session.addConnection(connection)
        }
        session.commitConfiguration()
        updatePreviewLink(layer.connection != nil, layer.connection != nil ? "已手工补连接" : "补连接失败")
    }

    private func updatePreviewLink(_ connected: Bool, _ text: String) {
        lastPreviewLink = text
        CameraPreviewSignal.shared.update(connected: connected, reason: text)
    }

    /// 读取采集链路的真实状态，用于诊断黑屏问题。
    func captureDiagnostics() -> CameraDiagnostics {
        let session = stream.mixer.session
        var info = CameraDiagnostics()
        info.sessionRunning = session.isRunning
        info.mixerRunning = stream.mixer.isRunning.value
        info.inputCount = session.inputs.count
        info.outputCount = session.outputs.count
        info.preset = session.sessionPreset.rawValue
        info.cameraName = attachedCameraName ?? "未挂载"
        if let device = currentCamera {
            let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            info.captureSize = "\(dimensions.width)x\(dimensions.height)"
        }
        info.previewLink = previewLayerRef?.connection != nil ? lastPreviewLink : (lastPreviewLink.isEmpty ? "未知" : lastPreviewLink)
        return info
    }

    /// 彻底复位采集：停会话、卸载设备、重新挂载、重新启动。
    func restartCapture(position: AVCaptureDevice.Position, mirrored: Bool) {
        stream.mixer.stopRunning()
        stream.attachCamera(nil)
        attachCamera(position: position, mirrored: mirrored)
        ensurePreviewRunning()
    }

    func applyEncoding(_ encoding: StreamEncodingConfiguration) {
        self.encoding = encoding
        stream.sessionPreset = encoding.resolution.sessionPreset
        stream.frameRate = Float64(encoding.framesPerSecond)
        stream.audioSettings = AudioCodecSettings(
            bitRate: encoding.audioBitrateKbps * 1_000,
            outputChannelsMap: encoding.audioChannels.outputChannelsMap
        )
        // Baseline profile 不允许 B 帧，这里强制关闭，避免编码器收到非法配置。
        let allowBFrame = encoding.profile.supportsBFrame && encoding.allowBFrame
        stream.videoSettings = VideoCodecSettings(
            videoSize: encoding.resolution.size(isLandscape: isLandscape),
            profileLevel: encoding.profile.profileLevel,
            bitRate: UInt32(encoding.videoBitrateKbps * 1_000),
            maxKeyFrameIntervalDuration: encoding.keyFrameIntervalSeconds,
            scalingMode: encoding.scalingMode.hkValue,
            bitRateMode: encoding.videoBitrateMode.hkValue,
            allowFrameReordering: allowBFrame,
            isHardwareEncoderEnabled: true
        )
    }

    func updateOrientation(_ orientation: AVCaptureVideoOrientation) {
        stream.videoOrientation = orientation
        isLandscape = orientation == .landscapeLeft || orientation == .landscapeRight
        applyEncoding(encoding)
    }

    func attachCamera(position: AVCaptureDevice.Position, mirrored: Bool) {
        // 不在这里写采集连接镜像：新 iOS 禁止在 automaticallyAdjustsVideoMirroring 为真时改镜像，
        // 会抛 NSInvalidArgumentException 直接闪退。镜像只由预览层安全地处理。
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
            ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: position)
            ?? AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: position)
            ?? AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInWideAngleCamera, .builtInDualCamera, .builtInDualWideCamera, .builtInTripleCamera],
                mediaType: .video,
                position: position
            ).devices.first
        currentCamera = device
        attachedCameraName = device?.localizedName ?? "未找到可用相机"
        stream.attachCamera(device) { [weak self] _ in
            // 该回调参数是非可选 Error，无法据此区分成功与失败，
            // 因此只用于“挂载结束后把采集会话真正拉起来”，失败原因看预览诊断卡片。
            self?.ensurePreviewRunning()
        }
    }

    func attachMicrophone() {
        stream.attachAudio(AVCaptureDevice.default(for: .audio)) { [weak self] error in
            self?.onFatalError?("麦克风接入失败：\(error.localizedDescription)")
        }
    }

    func detachCaptureDevices() {
        if isRecording { stopRecording() }
        stopPreviewWatchdog()
        stream.torch = false
        stream.attachCamera(nil)
        stream.attachAudio(nil)
        currentCamera = nil
    }

    func setMuted(_ muted: Bool) {
        stream.hasAudio = !muted
    }

    func setMirrored(_ mirrored: Bool) {
        // 同上：镜像只在预览层生效，避免触碰 AVCaptureConnection 的镜像属性导致闪退。
        self.mirrored = mirrored
    }

    func updateVideoAppearance(_ appearance: VideoAppearanceConfiguration) {
        videoEffect.update(appearance)
    }

    func setTorch(_ enabled: Bool) {
        configureCamera { device in
            guard device.hasTorch, device.isTorchAvailable else { return }
            device.torchMode = enabled ? .on : .off
        }
    }

    func setZoom(_ factor: CGFloat) {
        configureCamera { device in
            let maximum = min(device.activeFormat.videoMaxZoomFactor, 8)
            device.videoZoomFactor = min(max(factor, 1), maximum)
        }
    }

    func setExposureBias(_ bias: Float) {
        configureCamera { device in
            let minimum = device.minExposureTargetBias
            let maximum = device.maxExposureTargetBias
            device.setExposureTargetBias(min(max(bias, minimum), maximum))
        }
    }

    func focus(at point: CGPoint) {
        configureCamera { device in
            let location = CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = location
                device.focusMode = device.isFocusModeSupported(.continuousAutoFocus) ? .continuousAutoFocus : .autoFocus
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = location
                device.exposureMode = device.isExposureModeSupported(.continuousAutoExposure) ? .continuousAutoExposure : .autoExpose
            }
        }
    }

    func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        stream.startRecording()
        emitRecording(true, "正在本地录制；停止后会请求保存到系统相册。")
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        stream.stopRecording()
        emitRecording(false, "正在完成本地录制文件并保存到相册。")
    }

    private func configureCamera(_ changes: @escaping (AVCaptureDevice) throws -> Void) {
        guard let device = currentCamera else { return }
        cameraQueue.async { [weak self] in
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                try changes(device)
            } catch {
                DispatchQueue.main.async {
                    self?.onFatalError?("相机参数设置失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func emitRecording(_ recording: Bool, _ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onRecordingChange?(recording, message)
        }
    }

    @objc
    private func rtmpStatusHandler(_ notification: Notification) {
        let event = Event.from(notification)
        guard let data = event.data as? ASObject,
              let code = data["code"] as? String else { return }
        let rawDescription = data["description"] as? String ?? ""
        let description = sanitizedDescription(rawDescription)
        switch code {
        case RTMPConnection.Code.connectSuccess.rawValue:
            emit(.connecting, "服务器已连接，正在等待 publishStart 确认。")
            stream.publish(target?.streamKey)
        case RTMPStream.Code.publishStart.rawValue:
            retryAttempt = 0
            updateIdleTimer(disabled: true)
            emit(.live, "服务器已确认发布，H.264/AAC 推流中。")
        case RTMPConnection.Code.connectFailed.rawValue,
             RTMPConnection.Code.connectClosed.rawValue,
             RTMPStream.Code.connectFailed.rawValue,
             RTMPStream.Code.connectClosed.rawValue,
             RTMPStream.Code.publishBadName.rawValue:
            handleDisconnect(description.isEmpty ? code : description)
        case RTMPStream.Code.failed.rawValue:
            handleDisconnect(description.isEmpty ? "RTMP 流失败" : description)
        default:
            break
        }
    }

    @objc
    private func rtmpErrorHandler(_ notification: Notification) {
        guard !isManuallyStopped else { return }
        connection.close()
        handleDisconnect("网络 I/O 错误")
    }

    private func handleDisconnect(_ reason: String) {
        updateIdleTimer(disabled: false)
        guard !isManuallyStopped else {
            emit(.idle, "已停止推流。")
            return
        }
        guard reconnectPolicy.enabled, retryAttempt < reconnectPolicy.maxAttempts else {
            emit(.error, "推流已停止：\(reason)")
            onFatalError?("推流连接失败：\(reason)")
            return
        }
        guard reconnectWorkItem == nil, let target else { return }
        retryAttempt += 1
        let delay = reconnectPolicy.delay(forAttempt: retryAttempt)
        emit(.reconnecting, "第 \(retryAttempt)/\(reconnectPolicy.maxAttempts) 次重连，\(Int(delay)) 秒后尝试（\(reconnectPolicy.backoff.title)）。\(reason)")
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isManuallyStopped else { return }
            self.reconnectWorkItem = nil
            self.emit(.connecting, "正在重新连接 RTMP 服务器。")
            self.connection.connect(target.server)
        }
        reconnectWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func emit(_ state: RTMPState, _ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onStateChange?(state, message)
        }
    }

    private func updateIdleTimer(disabled: Bool) {
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = disabled
        }
    }

    private func sanitizedDescription(_ description: String) -> String {
        guard let key = target?.streamKey, !key.isEmpty else { return description }
        return description.replacingOccurrences(of: key, with: "***")
    }
}

extension RTMPPublisher: IORecorderDelegate {
    func recorder(_ recorder: IORecorder, errorOccured error: IORecorder.Error) {
        isRecording = false
        emitRecording(false, "本地录制失败：\(String(describing: error))")
    }

    func recorder(_ recorder: IORecorder, finishWriting writer: AVAssetWriter) {
        let outputURL = writer.outputURL
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: outputURL)
        } completionHandler: { [weak self] success, error in
            if success {
                try? FileManager.default.removeItem(at: outputURL)
                self?.emitRecording(false, "本地录制已保存到系统相册。")
            } else {
                let reason = error?.localizedDescription ?? "未知错误"
                self?.emitRecording(false, "保存相册失败：\(reason)。录制文件仍保留在 App 文档目录。")
            }
        }
    }
}
