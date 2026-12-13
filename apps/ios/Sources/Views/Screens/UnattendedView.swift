import AVKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct UnattendedView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var unattended: UnattendedViewModel
    @EnvironmentObject private var playlist: PlaylistStore

    @State private var selectedPhoto: PhotosPickerItem?
    @State private var previewItemID: UUID?
    @State private var showFileImporter = false
    @State private var isImporting = false
    @State private var operationError: String?
    @State private var simulatedComment = ""
    @State private var isSimulating = false
    @State private var ttsTestText = ""
    @State private var isRequestingTTS = false
    @State private var showRTMPConfig = false

    var body: some View {
        List {
            previewSection
            statusSection
            scheduleSection
            playlistSection
            toolsSection
            automationSection
            ttsSection
            simulatorSection
            recentCommentsSection
            recentRepliesSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.navy)
        .navigationTitle("无人直播")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { EditButton().disabled(unattended.isActive) } }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [UTType.movie, UTType.video], allowsMultipleSelection: false) { result in
            handleFileImport(result)
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task { await importPhoto(item) }
        }
        .task {
            unattended.scheduleStartHandler = { [weak appState] in
                await appState?.startUnattendedLive()
            }
            unattended.scheduleStopHandler = { [weak unattended, weak appState] in
                unattended?.stop()
                await appState?.live.autoStartPreviewIfPossible()
            }
            unattended.applySchedule()
            if appState.isBackendConfigured {
                await appState.refreshAutomation()
                await appState.refreshProducts()
                await appState.refreshComments()
                await appState.refreshReplies()
                appState.startBackendEvents()
            }
        }
        .sheet(isPresented: $showRTMPConfig) {
            RTMPConfigSheet()
        }
    }

    private var previewSection: some View {
        Section {
            ZStack {
                Color.black
                if unattended.isActive {
                    HKViewRepresentable(stream: unattended.publisher.stream, orientation: appState.live.orientation)
                    if unattended.sourceState != .playing {
                        VStack(spacing: 8) {
                            ProgressView()
                            Text(unattended.rtmpState == .live ? "正在准备素材解码" : "等待服务器确认发布")
                                .font(.subheadline)
                        }
                        .padding()
                        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                    }
                } else if let item = selectedPreviewItem {
                    AssetPlayerPreview(url: item.localURL)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "film.stack").font(.largeTitle)
                        Text("导入视频后可在此静音预览").font(.subheadline)
                    }
                    .foregroundStyle(AppTheme.muted)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 250)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 6, trailing: 16))
            if let selected = selectedPreviewItem, !unattended.isActive {
                Picker("本地预览素材", selection: Binding<UUID>(
                    get: { selected.id },
                    set: { previewItemID = $0 }
                )) {
                    ForEach(playlist.items) { item in
                        Text(item.displayName).tag(item.id)
                    }
                }
            }
            Text(unattended.isActive ? "此处为推流输入预览，服务器发布状态见下方。" : "静音本地预览仅用于检查素材，不代表正在推流或发声。")
                .font(.caption)
                .foregroundStyle(AppTheme.muted)
        } header: {
            Text("素材预览")
        }
        .listRowBackground(AppTheme.card)
    }

    private var statusSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    StatusBadge(text: "RTMP：\(unattended.rtmpState.title)", color: unattended.rtmpState == .live ? AppTheme.success : AppTheme.muted)
                    StatusBadge(text: sourceStateText, color: AppTheme.blue)
                }
                Text(unattended.rtmpMessage).font(.footnote).foregroundStyle(AppTheme.muted)
                Text(unattended.sourceMessage).font(.footnote).foregroundStyle(AppTheme.muted)
                if unattended.currentItemNumber > 0 {
                    Label("当前 \(unattended.currentItemNumber)/\(unattended.currentItemCount)：\(unattended.currentItemName)", systemImage: "film")
                        .font(.subheadline)
                }
                if unattended.isActive {
                    Button(role: .destructive) {
                        unattended.stop()
                        // 无人直播退出后立即把摄像头交还给正常直播预览。
                        Task { await appState.live.autoStartPreviewIfPossible() }
                    } label: {
                        Label("停止素材与推流", systemImage: "stop.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button {
                        Task { await appState.startUnattendedLive() }
                    } label: {
                        Label("开始无人直播", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(unattended.isStarting || playlist.items.isEmpty || appState.live.state.isActive)
                }
                Button {
                    showRTMPConfig = true
                } label: {
                    Label("RTMP 与编码配置（沿用正常直播设置）", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.blue)
                if appState.live.state.isActive {
                    Text("正常直播运行中，本模式不可启动。").font(.caption).foregroundStyle(.red)
                }
                if let error = unattended.lastError ?? operationError {
                    ErrorBanner(message: error)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("运行状态")
        } footer: {
            Text("服务器 publishStart 与素材解码分开显示；不配置后台模式，退到后台即停止。")
        }
        .listRowBackground(AppTheme.card)
    }

    private var scheduleSection: some View {
        Section {
            Toggle("定时开播", isOn: $unattended.scheduleStartEnabled)
            if unattended.scheduleStartEnabled {
                DatePicker("开播时间", selection: $unattended.scheduledStartDate, displayedComponents: [.date, .hourAndMinute])
                if unattended.scheduledStartDate <= Date() {
                    Label("开播时间已过，不会触发，请重新选择。", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(AppTheme.orange)
                }
            }
            Toggle("定时停播", isOn: $unattended.scheduleStopEnabled)
            if unattended.scheduleStopEnabled {
                DatePicker("停播时间", selection: $unattended.scheduledStopDate, displayedComponents: [.date, .hourAndMinute])
                if unattended.scheduledStopDate <= Date() {
                    Label("停播时间已过，不会触发，请重新选择。", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(AppTheme.orange)
                }
            }
            Toggle("开播时朗读欢迎语（本机扬声器）", isOn: $unattended.speakWelcomeOnStart)
        } header: {
            Text("定时与欢迎语")
        } footer: {
            Text("定时任务依赖 App 在前台运行；退到后台或被杀会失效。欢迎语走本机扬声器，不进入推流音频。")
        }
        .listRowBackground(AppTheme.card)
    }

    private var toolsSection: some View {
        Section {
            NavigationLink {
                MediaLibraryView()
            } label: {
                Label("素材库管理", systemImage: "photo.stack")
            }
            NavigationLink {
                ScriptLibraryView()
            } label: {
                Label("话术库管理", systemImage: "text.bubble")
            }
        } header: {
            Text("工具")
        }
        .listRowBackground(AppTheme.card)
    }

    private var playlistSection: some View {
        Section {
            if playlist.items.isEmpty {
                EmptyStateView(systemImage: "film.stack", title: "播放列表为空", message: "从相册或文件中选择您有权使用的视频；素材会复制到 App 容器持久保存。")
                    .listRowInsets(EdgeInsets())
            }
            ForEach(playlist.items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.displayName).font(.headline)
                    Text(item.fileName).font(.caption2).foregroundStyle(AppTheme.muted).lineLimit(1)
                }
            }
            .onDelete(perform: deleteItems)
            .onMove(perform: moveItems)
            HStack {
                PhotosPicker(selection: $selectedPhoto, matching: .videos) {
                    Label("相册视频", systemImage: "photo.on.rectangle")
                }
                .disabled(isImporting || unattended.isActive)
                Spacer()
                Button {
                    showFileImporter = true
                } label: {
                    Label("文件导入", systemImage: "folder")
                }
                .disabled(isImporting || unattended.isActive)
            }
            if isImporting {
                HStack { ProgressView(); Text("正在复制并持久化素材…").font(.footnote) }
            }
            Picker("播放方式", selection: $playlist.playbackMode) {
                ForEach(PlaybackMode.allCases) { Text($0.title).tag($0) }
            }
            .disabled(unattended.isActive)
            Toggle("循环播放", isOn: $playlist.loops).disabled(unattended.isActive)
            Picker("推流音频", selection: $playlist.audioMode) {
                ForEach(UnattendedAudioMode.allCases) { Text($0.title).tag($0) }
            }
            .disabled(unattended.isActive)
            Text(playlist.audioMode.detail).font(.caption).foregroundStyle(AppTheme.muted)
        } header: {
            Text("素材与播放列表")
        } footer: {
            Text(unattended.isActive ? "播放期间锁定列表和音频模式。" : "使用 AVAssetReader 解码视频与 PCM 原声；素材不是通过本机播放器发声来冒充推流。")
        }
        .listRowBackground(AppTheme.card)
    }

    private var automationSection: some View {
        Section {
            Picker("选择产品", selection: Binding<String?>(
                get: { appState.automationSettings.selectedProductId },
                set: { appState.automationSettings.selectedProductId = $0 }
            )) {
                Text("未选择").tag(String?.none)
                ForEach(appState.products) { product in
                    Text(product.name).tag(String?.some(product.id))
                }
            }
            .disabled(!appState.automationLoaded)
            Toggle("启用自动化", isOn: $appState.automationSettings.enabled).disabled(!appState.automationLoaded)
            Toggle("自动文字回复", isOn: $appState.automationSettings.autoTextReply).disabled(!appState.automationLoaded)
            Toggle("自动 TTS", isOn: $appState.automationSettings.autoTTS).disabled(!appState.automationLoaded)
            Toggle("语义回复", isOn: $appState.automationSettings.semanticEnabled).disabled(!appState.automationLoaded)
            Button("保存自动化与产品选择") {
                Task {
                    do { try await appState.saveAutomation() }
                    catch { operationError = error.localizedDescription }
                }
            }
            .disabled(!appState.automationLoaded)
            if !appState.automationLoaded {
                Text(appState.isBackendConfigured ? "自动化设置尚未成功加载，禁止覆盖保存。" : "后端未配置")
                    .font(.caption).foregroundStyle(AppTheme.orange)
            }
        } header: {
            Text("产品与自动化")
        }
        .listRowBackground(AppTheme.card)
    }

    private var ttsSection: some View {
        Section {
            Text(unattended.ttsStatus)
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
            TextField("TTS 推流测试文本", text: $ttsTestText, axis: .vertical)
                .lineLimit(2...4)
            Button {
                isRequestingTTS = true
                let text = ttsTestText
                Task {
                    await appState.requestTestTTS(text: text)
                    isRequestingTTS = false
                }
            } label: {
                HStack {
                    if isRequestingTTS { ProgressView() }
                    Text("请求后端 TTS 并送入推流")
                }
            }
            .disabled(isRequestingTTS || !unattended.canInjectTTS || !appState.isBackendConfigured || ttsTestText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Text("WebSocket tts 事件也走同一下载与 PCM 推流链路。视频原声模式会明确忽略 TTS。")
                .font(.caption).foregroundStyle(AppTheme.muted)
        } header: {
            Text("TTS 推流音频链路")
        }
        .listRowBackground(AppTheme.card)
    }

    private var simulatorSection: some View {
        Section {
            TextField("输入模拟评论", text: $simulatedComment, axis: .vertical)
                .lineLimit(2...4)
            Button {
                isSimulating = true
                let text = simulatedComment
                Task {
                    do {
                        try await appState.sendSimulatedComment(text)
                        simulatedComment = ""
                    } catch {
                        operationError = error.localizedDescription
                    }
                    isSimulating = false
                }
            } label: {
                HStack {
                    if isSimulating { ProgressView() }
                    Text("提交模拟评论（非真实互动）")
                }
            }
            .disabled(isSimulating || !appState.isBackendConfigured || simulatedComment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Label("请求固定使用 custom 平台与 simulated=true 标识，界面绝不显示为真实平台互动。", systemImage: "exclamationmark.shield")
                .font(.caption).foregroundStyle(AppTheme.orange)
        } header: {
            Text("模拟事件")
        }
        .listRowBackground(AppTheme.card)
    }

    private var recentCommentsSection: some View {
        Section {
            if appState.comments.isEmpty {
                Text(appState.isBackendConfigured ? "暂无评论记录" : "后端未配置")
                    .foregroundStyle(AppTheme.muted)
            } else {
                ForEach(Array(appState.comments.prefix(10))) { CommentRow(comment: $0) }
                NavigationLink("查看全部评论与回复") { CommentsView() }
            }
        } header: {
            Text("最近评论")
        }
        .listRowBackground(AppTheme.card)
    }

    private var recentRepliesSection: some View {
        Section {
            if appState.replies.isEmpty {
                Text(appState.isBackendConfigured ? "暂无回复日志" : "后端未配置")
                    .foregroundStyle(AppTheme.muted)
            } else {
                ForEach(Array(appState.replies.prefix(10))) { ReplyRow(reply: $0) }
            }
        } header: {
            Text("最近回复日志")
        }
        .listRowBackground(AppTheme.card)
    }

    private var selectedPreviewItem: PlaylistItem? {
        playlist.items.first(where: { $0.id == previewItemID }) ?? playlist.items.first
    }

    private var sourceStateText: String {
        switch unattended.sourceState {
        case .idle: return "素材：未运行"
        case .preparing: return "素材：准备中"
        case .playing: return "素材：解码中"
        case .finished: return "素材：已结束"
        case .error: return "素材：异常"
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        isImporting = true
        operationError = nil
        defer {
            isImporting = false
            selectedPhoto = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw MediaImportError.photoUnavailable
            }
            let ext = item.supportedContentTypes
                .first(where: { $0.conforms(to: .movie) })?
                .preferredFilenameExtension ?? "mov"
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("photo-\(UUID().uuidString).\(ext)")
            try data.write(to: tempURL, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            try await playlist.importVideo(from: tempURL, suggestedName: "相册素材")
        } catch {
            operationError = "相册素材导入失败：\(error.localizedDescription)"
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        operationError = nil
        Task {
            isImporting = true
            defer { isImporting = false }
            do {
                let urls = try result.get()
                guard let url = urls.first else { return }
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                try await playlist.importVideo(from: url, suggestedName: url.deletingPathExtension().lastPathComponent)
            } catch {
                operationError = "文件素材导入失败：\(error.localizedDescription)"
            }
        }
    }

    private func deleteItems(_ offsets: IndexSet) {
        guard !unattended.isActive else { return }
        do { try playlist.delete(atOffsets: offsets) }
        catch { operationError = error.localizedDescription }
    }

    private func moveItems(_ offsets: IndexSet, _ destination: Int) {
        guard !unattended.isActive else { return }
        playlist.move(fromOffsets: offsets, toOffset: destination)
    }
}

private struct RTMPConfigSheet: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var live: LiveViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("RTMP 地址，例如 rtmp://host/live", text: $appState.rtmpServer)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField("Stream Key（保存在 Keychain）", text: $appState.streamKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("推流地址")
                } footer: {
                    Text("无人直播与正常直播共用同一组 RTMP 配置。")
                }

                Section {
                    Picker("分辨率", selection: $live.resolution) {
                        ForEach(VideoResolution.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    Picker("帧率", selection: $live.framesPerSecond) {
                        Text("15 FPS").tag(15)
                        Text("24 FPS").tag(24)
                        Text("30 FPS").tag(30)
                        Text("60 FPS").tag(60)
                    }
                    Stepper("视频码率：\(live.videoBitrateKbps) kbps", value: $live.videoBitrateKbps, in: 500...12_000, step: 500)
                } header: {
                    Text("编码参数")
                } footer: {
                    Text("编码参数修改后立即应用到采集与推流。")
                }
            }
            .navigationTitle("推流与编码配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

private struct AssetPlayerPreview: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.showsPlaybackControls = false
        controller.videoGravity = .resizeAspect
        controller.player = AVPlayer(url: url)
        controller.player?.isMuted = true
        controller.player?.play()
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        let currentURL = (controller.player?.currentItem?.asset as? AVURLAsset)?.url
        if currentURL != url {
            controller.player?.pause()
            controller.player = AVPlayer(url: url)
        }
        controller.player?.isMuted = true
        controller.player?.play()
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: ()) {
        controller.player?.pause()
        controller.player = nil
    }
}

private enum MediaImportError: LocalizedError {
    case photoUnavailable

    var errorDescription: String? {
        "系统未能提供可导入的视频文件。"
    }
}
