import AVFoundation
import SwiftUI
import UIKit

struct LiveView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var live: LiveViewModel
    @EnvironmentObject private var unattended: UnattendedViewModel
    @EnvironmentObject private var prefs: AppPrefs
    @State private var showTargetsSheet = false
    @State private var probeText: String?
    @State private var probeSuccess = false
    @State private var probing = false
    @State private var showPreflight = false
    @State private var preflightItems: [PreflightItem] = []
    @State private var runningPreflight = false
    @State private var previewFrame: CGRect = .zero
    @State private var screenshotMessage: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                preview.captureFrame($previewFrame)
                statusCard
                cameraCard
                diagnosticsCard
                appearanceCard
                proCard
                recordingCard
                encodingCard
                targetCard
                controlCard
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("正常直播")
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            live.updateOrientation(UIDevice.current.orientation)
        }
        .onDisappear { live.leaveView() }
        .task { await live.autoStartPreviewIfPossible() }
        .task {
            while !Task.isCancelled {
                live.refreshDiagnostics()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        .sheet(isPresented: $showPreflight) {
            PreflightSheetView(
                run: runPreflight,
                onProceed: {
                    showPreflight = false
                    Task { await appState.startNormalLive() }
                }
            )
        }
    }

    private var diagnosticsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "预览诊断", subtitle: "预览不出画面时先看这里")
            LabeledContent("权限", value: live.permissionSummary)
            LabeledContent("相机设备", value: live.attachedCameraName)
            LabeledContent("采集会话", value: live.diagnostics.sessionRunning ? "运行中" : "未运行")
            LabeledContent("采集管线", value: live.diagnostics.mixerRunning ? "运行中" : "未运行")
            LabeledContent("输入/输出", value: "\(live.diagnostics.inputCount)/\(live.diagnostics.outputCount)")
            LabeledContent("采集尺寸", value: live.diagnostics.captureSize)
            LabeledContent("预览连接", value: live.diagnostics.previewLink)
            LabeledContent("推流状态", value: live.state.title)
            HStack(spacing: 10) {
                Button("复位采集") {
                    live.restartCapture()
                }
                .buttonStyle(.bordered)
                Button("复制诊断") {
                    UIPasteboard.general.string = live.diagnostics.summaryText
                }
                .buttonStyle(.bordered)
                Button("系统设置") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .buttonStyle(.bordered)
            }
            .font(.caption)
        }
        .businessCard()
    }

    private var preview: some View {
        ZStack {
            // 第二条渲染路径：直接把推流管线的真实帧用 Metal 画出来。
            // 预览层的连接若建立失败，这里仍能看到画面，也便于判断采集是否真的有帧。
            if live.cameraGranted {
                HKViewRepresentable(stream: live.publisher.stream, orientation: live.orientation)
                    .background(.black)
            } else {
                Color.black
            }
            CameraPreviewRepresentable(
                publisher: live.publisher,
                orientation: live.orientation,
                mirrored: live.mirrored,
                onTap: { point in
                    live.focus(at: point)
                },
                onDoubleTap: {
                    live.flipCamera()
                }
            )
            .background(Color.clear)
            if live.countdownRemaining > 0 {
                VStack(spacing: 6) {
                    Text("\(live.countdownRemaining)")
                        .font(.system(size: 64, weight: .bold, design: .rounded))
                    Text("秒后开始推流").font(.caption)
                }
                .foregroundStyle(.white)
                .padding(18)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
            }
            if !live.cameraGranted {
                VStack(spacing: 8) {
                    Image(systemName: "camera.fill").font(.largeTitle).foregroundStyle(AppTheme.muted)
                    Text("相机预览未启用").font(.headline)
                    Text("启用预览不会自动开始推流").font(.caption).foregroundStyle(AppTheme.muted)
                }
                .padding()
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
            }
            VStack {
                HStack {
                    StatusBadge(text: live.state.title, color: live.state == .live ? AppTheme.success : AppTheme.orange)
                    Spacer()
                    if live.isRecording {
                        StatusBadge(text: "本地录制中", color: .red)
                    }
                    if live.elapsed > 0 {
                        StatusBadge(text: live.elapsed.liveClockText, color: .white)
                    }
                }
                Spacer()
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 330)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeading(title: "推流状态")
                Spacer()
                StatusBadge(text: live.state.title, color: live.state == .live ? AppTheme.success : AppTheme.muted)
            }
            Text(live.statusMessage).font(.footnote).foregroundStyle(AppTheme.muted)
            HStack(spacing: 8) {
                StatusBadge(text: "码率 \(live.streamBitrateKbps) kbps", color: AppTheme.blue)
                StatusBadge(text: "时长 \(live.elapsed.liveClockText)", color: AppTheme.muted)
            }
            if let error = live.lastError {
                ErrorBanner(message: error)
            }
            if unattendedIsActive {
                ErrorBanner(message: "无人直播正在运行，正常直播不能同时启动。")
            }
        }
        .businessCard()
    }

    private var cameraCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(title: "采集", subtitle: "权限只用于您主动开启的相机和麦克风采集")
            Button {
                Task { await live.preparePreview() }
            } label: {
                Label(live.isPreparing ? "正在请求权限" : "启用相机与麦克风预览", systemImage: "camera.viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(live.isPreparing)

            HStack {
                Button("切换为\(live.cameraPosition == .back ? "前置" : "后置")摄像头") { live.flipCamera() }
                    .buttonStyle(.bordered)
                    .disabled(!live.cameraGranted)
                Spacer()
                if !live.cameraGranted || !live.microphoneGranted {
                    Button("系统设置") {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        UIApplication.shared.open(url)
                    }
                    .font(.caption)
                }
            }
            Toggle("镜像画面", isOn: $live.mirrored).disabled(!live.cameraGranted)
            Toggle("静音推流", isOn: $live.muted).disabled(!live.microphoneGranted)
            Toggle("后置补光灯", isOn: $live.torchEnabled)
                .disabled(!live.cameraGranted || live.cameraPosition != .back)
            VStack(alignment: .leading, spacing: 4) {
                Text("变焦：\(live.zoomFactor, specifier: "%.1f")×").font(.subheadline)
                Slider(value: $live.zoomFactor, in: 1...8, step: 0.1)
                    .disabled(!live.cameraGranted)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("曝光补偿：\(live.exposureBias, specifier: "%+.1f") EV").font(.subheadline)
                Slider(value: $live.exposureBias, in: -2...2, step: 0.1)
                    .disabled(!live.cameraGranted)
            }
            Text(live.cameraMessage).font(.caption).foregroundStyle(AppTheme.muted)
        }
        .businessCard()
    }

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "画面调节与水印", subtitle: "效果直接应用于预览、RTMP 推流和本地录制")
            LabeledContent("亮度", value: String(format: "%.2f", live.brightness))
            Slider(value: $live.brightness, in: -0.3...0.3, step: 0.01)
            LabeledContent("对比度", value: String(format: "%.2f", live.contrast))
            Slider(value: $live.contrast, in: 0.5...1.5, step: 0.01)
            LabeledContent("饱和度", value: String(format: "%.2f", live.saturation))
            Slider(value: $live.saturation, in: 0...2, step: 0.01)
            Toggle("显示水印", isOn: $live.watermarkEnabled)
            TextField("水印文字", text: $live.watermarkText)
                .textFieldStyle(.roundedBorder)
                .disabled(!live.watermarkEnabled)
            Button("恢复默认画面参数") {
                live.brightness = 0
                live.contrast = 1
                live.saturation = 1
            }
            .font(.caption)
        }
        .businessCard()
    }

    private var proCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "专业控制", subtitle: "滤镜预设、屏幕常亮、画面方向与自动收播")
            Picker("滤镜预设", selection: $live.filterPreset) {
                ForEach(FilterPreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            .pickerStyle(.segmented)
            Toggle("直播时保持屏幕常亮", isOn: $live.keepScreenAwake)
            Toggle("锁定当前画面方向", isOn: $live.orientationLocked)
            Picker("自动收播", selection: $live.autoStopMinutes) {
                Text("不自动").tag(0)
                Text("30 分钟").tag(30)
                Text("60 分钟").tag(60)
                Text("120 分钟").tag(120)
            }
            Picker("开播倒计时", selection: $live.startCountdownSeconds) {
                Text("立即").tag(0)
                Text("3 秒").tag(3)
                Text("5 秒").tag(5)
                Text("10 秒").tag(10)
            }
            Text("滤镜同时作用于预览、推流与本地录制，可在上方画面调节里继续微调。")
                .font(.caption)
                .foregroundStyle(AppTheme.muted)
        }
        .businessCard()
    }

    private var recordingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "本地录制", subtitle: "可独立于推流使用，文件经授权保存到系统相册")
            Button {
                Task { await live.toggleRecording() }
            } label: {
                Label(live.isRecording ? "停止并保存录制" : "开始本地录制", systemImage: live.isRecording ? "stop.circle.fill" : "record.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(live.isRecording ? .red : AppTheme.orange)
            .disabled(!live.isRecording && !live.cameraGranted)
            Stepper(value: $live.recordingSegmentMinutes, in: 0...180, step: 5) {
                Text(live.recordingSegmentMinutes > 0 ? "分段间隔：\(live.recordingSegmentMinutes) 分钟" : "分段录制：关闭")
            }
            Text("开启后每到间隔自动结束当前段并开始下一段，各自保存为独立文件；0 表示不分段。")
                .font(.caption2).foregroundStyle(AppTheme.muted)
            Button {
                guard let image = SnapshotService.capture(previewFrame: previewFrame) else {
                    screenshotMessage = "截图失败，请稍后重试。"
                    return
                }
                screenshotMessage = "正在写入系统相册…"
                SnapshotService.save(image) { success in
                    screenshotMessage = success
                        ? "截图已保存到系统相册。"
                        : "写入相册失败，请检查相册权限（设置 → 栖息智播 → 照片）。"
                }
            } label: {
                Label("截图保存到相册", systemImage: "camera.viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(!live.cameraGranted)
            Text(live.recordingMessage).font(.caption).foregroundStyle(AppTheme.muted)
            if let screenshotMessage {
                Text(screenshotMessage).font(.caption).foregroundStyle(AppTheme.muted)
            }
        }
        .businessCard()
    }

    private var encodingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "H.264 / AAC 编码", subtitle: "分辨率随设备横竖屏调整；变更会应用到采集与编码器")
            Picker("分辨率", selection: $live.resolution) {
                ForEach(VideoResolution.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("帧率", selection: $live.framesPerSecond) {
                ForEach(LiveViewModel.frameRateOptions, id: \.self) { Text("\($0) FPS").tag($0) }
            }
            .pickerStyle(.menu)
            Stepper("视频码率：\(live.videoBitrateKbps) kbps", value: $live.videoBitrateKbps, in: 500...20_000, step: 500)
            HStack(spacing: 8) {
                Button("标清 1.5M") { live.videoBitrateKbps = 1_500 }
                Button("标准 2.5M") { live.videoBitrateKbps = 2_500 }
                Button("高清 3.5M") { live.videoBitrateKbps = 3_500 }
                Button("超清 6M") { live.videoBitrateKbps = 6_000 }
            }
            .buttonStyle(.bordered)
            .font(.caption)
            Divider()
            HStack {
                Text("码率模式").font(.caption)
                Spacer()
                Picker("", selection: $live.videoBitrateMode) {
                    ForEach(VideoBitrateMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 200)
            }
            Picker("编码 Profile", selection: $live.profile) {
                ForEach(VideoProfile.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Stepper("关键帧间隔：\(live.keyFrameIntervalSeconds) 秒", value: $live.keyFrameIntervalSeconds, in: 1...10, step: 1)
            Toggle("允许 B 帧（提升压缩率，Baseline 不可用）", isOn: $live.allowBFrame)
                .disabled(!live.profile.supportsBFrame)
            Picker("缩放模式", selection: $live.scalingMode) {
                ForEach(VideoScalingMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            Divider()
            Picker("音频码率", selection: $live.audioBitrateKbps) {
                ForEach([64, 96, 128, 160, 192, 256, 320], id: \.self) { Text("\($0) kbps").tag($0) }
            }
            .pickerStyle(.menu)
            Picker("音频声道", selection: $live.audioChannels) {
                ForEach(AudioChannels.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Divider()
            Toggle("网络异常自动重连", isOn: $live.autoReconnect)
            if live.autoReconnect {
                Stepper("最多重连 \(live.reconnectMaxAttempts) 次", value: $live.reconnectMaxAttempts, in: 1...20, step: 1)
                Picker("退避策略", selection: $live.reconnectBackoff) {
                    ForEach(ReconnectPolicy.BackoffMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
        .businessCard()
    }

    private var targetCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "RTMP 目标", subtitle: "可保存多个平台目标一键切换；密钥保存在 Keychain")
            if !appState.targetStore.targets.isEmpty {
                Menu {
                    ForEach(appState.targetStore.targets) { target in
                        Button { appState.applySavedTarget(target) } label: {
                            Label("\(target.name)（\(target.group)）", systemImage: "dot.radiowaves.left.and.right")
                        }
                    }
                } label: {
                    Label("从已保存目标切换", systemImage: "list.bullet.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            if prefs.privacyMode && live.state.isActive {
                LabeledContent("RTMP 地址", value: maskedServer)
                LabeledContent("Stream Key", value: maskedKey)
                Text("隐私模式：推流中已遮盖敏感信息，停止推流后可编辑。")
                    .font(.caption).foregroundStyle(AppTheme.muted)
            } else {
                TextField("RTMP 地址，例如 rtmp://host/live", text: $appState.rtmpServer)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField("Stream Key（不会在日志中展示）", text: $appState.streamKey)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            HStack(spacing: 8) {
                Button { pasteFullAddress() } label: {
                    Label("粘贴拆分", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.bordered)
                Button { testCurrentConnectivity() } label: {
                    Label(probing ? "测试中…" : "测试连通", systemImage: "waveform.path.ecg")
                }
                .buttonStyle(.bordered)
                .disabled(probing)
                Button { showTargetsSheet = true } label: {
                    Label("管理目标", systemImage: "folder")
                }
                .buttonStyle(.bordered)
            }
            .font(.caption)
            if let text = probeText {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(probeSuccess ? .green : AppTheme.orange)
            }
            if appState.rtmpServer.isEmpty || appState.streamKey.isEmpty {
                Text("RTMP 未配置完整").font(.caption).foregroundStyle(AppTheme.orange)
            }
        }
        .businessCard()
        .sheet(isPresented: $showTargetsSheet) {
            RTMPTargetsSheet().environmentObject(appState)
        }
    }

    /// 把剪贴板里的完整 RTMP 地址拆成 server + key 并填入当前目标。
    private func pasteFullAddress() {
        guard let text = UIPasteboard.general.string,
              let parsed = try? RTMPTargetParser.split(text) else {
            probeText = "剪贴板没有可识别的完整 RTMP 地址（需包含末尾 stream key）。"
            probeSuccess = false
            return
        }
        appState.rtmpServer = parsed.server
        appState.streamKey = parsed.streamKey
        probeText = "已拆分并填入地址与密钥。"
        probeSuccess = true
    }

    /// 对当前 RTMP 地址做 TCP 握手测试，显示延迟。
    private func testCurrentConnectivity() {
        guard let endpoint = NetworkProbe.endpoint(from: appState.rtmpServer) else {
            probeText = "RTMP 地址无效，无法解析主机与端口。"
            probeSuccess = false
            return
        }
        probing = true
        probeText = nil
        Task {
            do {
                let result = try await NetworkProbe.tcpPing(host: endpoint.host, port: endpoint.port)
                await MainActor.run {
                    probeText = "连接成功：\(result.host):\(result.port)，延迟约 \(result.latencyMs) ms"
                    probeSuccess = true
                    probing = false
                }
            } catch {
                await MainActor.run {
                    probeText = "连接失败：\(error.localizedDescription)"
                    probeSuccess = false
                    probing = false
                }
            }
        }
    }

    private var controlCard: some View {
        VStack(spacing: 10) {
            if live.state.isActive {
                Button(role: .destructive) { live.stop() } label: {
                    Label("停止推流", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button {
                    if prefs.preflightEnabled {
                        showPreflight = true
                    } else {
                        Task { await appState.startNormalLive() }
                    }
                } label: {
                    Label("开始正常直播", systemImage: "dot.radiowaves.left.and.right").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(live.isPreparing || unattendedIsActive)
            }
            Text("只有收到服务器 publishStart 后才显示推流中；退到后台会停止。")
                .font(.caption)
                .foregroundStyle(AppTheme.muted)
                .multilineTextAlignment(.center)
        }
        .businessCard()
    }

    private var unattendedIsActive: Bool {
        unattended.isActive
    }

    private var maskedServer: String {
        let s = appState.rtmpServer
        guard !s.isEmpty else { return "（未填写）" }
        if let range = s.range(of: "://") {
            return String(s[..<range.upperBound]) + String(repeating: "•", count: 10)
        }
        return String(repeating: "•", count: 12)
    }

    private var maskedKey: String {
        appState.streamKey.isEmpty ? "（未填写）" : String(repeating: "•", count: 16)
    }

    private func runPreflight() async -> [PreflightItem] {
        await PreflightChecker.run(
            rtmpServer: appState.rtmpServer,
            streamKey: appState.streamKey,
            bitrateKbps: live.videoBitrateKbps,
            framesPerSecond: live.framesPerSecond,
            cameraGranted: live.cameraGranted,
            microphoneGranted: live.microphoneGranted
        )
    }
}

/// 开播前检查清单弹层。
struct PreflightSheetView: View {
    let run: () async -> [PreflightItem]
    let onProceed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var items: [PreflightItem] = []
    @State private var running = false

    private var hasFailure: Bool { items.contains { $0.severity == .fail } }

    var body: some View {
        NavigationStack {
            List {
                if running && items.isEmpty {
                    HStack { ProgressView(); Text("正在检查…").font(.footnote).foregroundStyle(AppTheme.muted) }
                }
                ForEach(items) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: icon(for: item.severity))
                            .foregroundStyle(color(for: item.severity))
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.subheadline.weight(.medium))
                            Text(item.detail).font(.caption).foregroundStyle(AppTheme.muted)
                        }
                        Spacer()
                    }
                    .listRowBackground(AppTheme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.navy)
            .navigationTitle("开播前检查")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重新检查") { Task { await refresh() } }
                        .disabled(running)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if hasFailure {
                        Text("存在未通过项，仍可手动开播，但可能推流失败。")
                            .font(.caption).foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                    }
                    Button {
                        onProceed()
                    } label: {
                        Label(hasFailure ? "仍要开始直播" : "开始直播", systemImage: "dot.radiowaves.left.and.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(running)
                }
                .padding(16)
                .background(AppTheme.navy)
            }
            .task { await refresh() }
        }
    }

    private func refresh() async {
        running = true
        items = await run()
        running = false
    }

    private func icon(for severity: PreflightItem.Severity) -> String {
        switch severity {
        case .pass: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .fail: return "xmark.circle.fill"
        }
    }

    private func color(for severity: PreflightItem.Severity) -> Color {
        switch severity {
        case .pass: return AppTheme.success
        case .warn: return AppTheme.orange
        case .fail: return .red
        }
    }
}
