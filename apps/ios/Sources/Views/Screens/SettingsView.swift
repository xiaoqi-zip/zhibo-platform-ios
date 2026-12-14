import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var prefs: AppPrefs
    @EnvironmentObject private var lock: LockState
    @EnvironmentObject private var templates: SettingsTemplateStore
    @EnvironmentObject private var theme: ThemeStore
    @State private var cacheSize = "计算中…"
    @State private var clearing = false

    var body: some View {
        Form {
            Section {
                TextField("后端地址，例如 https://api.example.com", text: $appState.backendBaseURLString)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField("后端 Bearer Token（Keychain）", text: $appState.backendToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                LabeledContent("配置状态", value: appState.isBackendConfigured ? "地址已填写" : "未配置")
                LabeledContent("Token", value: appState.backendToken.isEmpty ? "未配置" : "已保存到 Keychain")
                LabeledContent("健康检查", value: appState.backendHealth)
                HStack {
                    Button("测试 /health") { Task { await appState.testBackendHealth() } }
                        .disabled(!appState.isBackendConfigured || appState.isTestingHealth)
                    Spacer()
                    Button("重连 WebSocket") { appState.restartBackendEvents() }
                        .disabled(!appState.isBackendConfigured)
                }
                if appState.isTestingHealth { ProgressView() }
                if let error = appState.backendError {
                    ErrorBanner(message: error)
                }
            } header: {
                Text("后端服务")
            } footer: {
                Text("请求超时为 15 秒。HTTPS 可用于远程服务；明文 HTTP 仅允许 localhost、.local 和局域网地址，ATS 仅开启 NSAllowsLocalNetworking。")
            }

            Section {
                Picker("界面风格", selection: Binding(
                    get: { theme.current },
                    set: { theme.select($0) }
                )) {
                    ForEach(AppThemeID.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                Toggle("横向紧凑布局", isOn: Binding(
                    get: { theme.preferWideLayout },
                    set: { theme.setWideLayout($0) }
                ))
            } header: {
                Text("外观")
            } footer: {
                Text("切换风格会立即改变所有页面的色调；横屏时页面自动重新排版，配合「横向紧凑布局」可在 iPad 或横屏手机上显示更多内容。")
            }

            Section("自动化") {
                NavigationLink("自动化规则与回复限制") { AutomationSettingsView() }
                LabeledContent("当前状态", value: appState.automationLoaded ? "已从后端加载" : "未加载/未配置")
            }

            Section("直播与电脑") {
                NavigationLink("RTMP 与编码设置") { LiveView() }
                NavigationLink("电脑连接设置") { ComputerView() }
                LabeledContent("RTMP", value: appState.rtmpServer.isEmpty ? "未配置" : "地址已填写")
                LabeledContent("Stream Key", value: appState.streamKey.isEmpty ? "未配置" : "已保存到 Keychain")
            }

            Section("安全与隐私") {
                NavigationLink {
                    AppLockSetupView().environmentObject(lock)
                } label: {
                    LabeledContent("应用密码锁", value: lock.hasPasscode ? "已开启" : "未开启")
                }
                Toggle("隐私模式（推流时遮盖 RTMP 地址与密钥）", isOn: $prefs.privacyMode)
                Toggle("直播时勿扰（保持常亮、屏蔽提示音）", isOn: $prefs.dndWhileLive)
                Toggle("开播前检查清单", isOn: $prefs.preflightEnabled)
            }

            Section("维护") {
                LabeledContent("缓存占用", value: cacheSize)
                Button { clearCache() } label: {
                    Label(clearing ? "清理中…" : "清理缓存", systemImage: "trash")
                }
                .disabled(clearing)
                ShareLink(item: AppLogger.shared.logFileURL) {
                    Label("导出运行日志", systemImage: "square.and.arrow.up")
                }
                if AppLogger.shared.hasCrashLog {
                    HStack {
                        ShareLink(item: AppLogger.shared.crashFileURL) {
                            Label("导出崩溃日志", systemImage: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90")
                        }
                        Spacer()
                        Button(role: .destructive) {
                            AppLogger.shared.clearCrashLog()
                            cacheSize = CacheCleaner.humanReadableSize
                        } label: { Text("清除") }
                    }
                }
            }

            Section("设置模板与场景预设") {
                NavigationLink {
                    SettingsTemplatesView().environmentObject(templates)
                } label: {
                    LabeledContent("管理模板与场景", value: "\(templates.templates.count) 个")
                }
            }

            Section("关于与限制") {
                LabeledContent("应用", value: "栖息智播")
                LabeledContent("Bundle ID", value: "com.qicheng.zhibo")
                LabeledContent("推流库", value: "HaishinKit 1.6.2")
                Text("当前工程在 Windows 环境生成，未经过 macOS/Xcode 编译、模拟器或真机验证。界面不会把未执行的功能伪报为成功。")
                    .font(.footnote).foregroundStyle(AppTheme.orange)
                Text("支持横竖屏；不包含 VoIP、后台音频或其他规避 Apple 限制的后台模式。进入后台会停止采集与推流。")
                    .font(.footnote).foregroundStyle(AppTheme.muted)
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.navy)
        .navigationTitle("设置")
        .task { refreshCache() }
    }

    private func refreshCache() {
        cacheSize = CacheCleaner.humanReadableSize
    }

    private func clearCache() {
        clearing = true
        let freed = CacheCleaner.clear()
        cacheSize = CacheCleaner.humanReadableSize
        clearing = false
        AppLogger.shared.info("清理缓存，释放约 \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file))")
    }
}

struct AutomationSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var isSaving = false
    @State private var message: String?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Toggle("启用自动化", isOn: $appState.automationSettings.enabled)
                Toggle("自动文字回复", isOn: $appState.automationSettings.autoTextReply)
                Toggle("自动 TTS", isOn: $appState.automationSettings.autoTTS)
                Toggle("语义回复", isOn: $appState.automationSettings.semanticEnabled)
            }
            .disabled(!appState.automationLoaded)

            Section("回复限制") {
                Stepper("房间冷却：\(appState.automationSettings.roomCooldownSeconds) 秒", value: $appState.automationSettings.roomCooldownSeconds, in: 0...3_600)
                Stepper("用户冷却：\(appState.automationSettings.userCooldownSeconds) 秒", value: $appState.automationSettings.userCooldownSeconds, in: 0...86_400)
                Stepper("每小时回复上限：\(appState.automationSettings.hourlyReplyLimit)", value: $appState.automationSettings.hourlyReplyLimit, in: 0...10_000)
                Stepper("最短回复：\(appState.automationSettings.minReplyLength) 字", value: $appState.automationSettings.minReplyLength, in: 0...1_000)
                Stepper("最长回复：\(appState.automationSettings.maxReplyLength) 字", value: $appState.automationSettings.maxReplyLength, in: 1...2_000)
            }
            .disabled(!appState.automationLoaded)

            Section("拦截词（分号或换行分隔）") {
                TextEditor(text: wordListBinding(\.blockedWords)).frame(minHeight: 110)
            }
            .disabled(!appState.automationLoaded)

            Section("敏感词（分号或换行分隔）") {
                TextEditor(text: wordListBinding(\.sensitiveWords)).frame(minHeight: 110)
            }
            .disabled(!appState.automationLoaded)

            Section {
                Button("保存全部自动化设置") { save() }
                    .disabled(!appState.automationLoaded || isSaving)
                if let message { Text(message).foregroundStyle(AppTheme.success) }
                if let error { ErrorBanner(message: error) }
            } footer: {
                Text(appState.automationLoaded ? "保存成功后才会显示确认。" : "后端未配置或设置尚未成功加载，当前禁止覆盖保存。")
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.navy)
        .navigationTitle("自动化设置")
        .loadingOverlay(isSaving, text: "正在保存")
        .task { await appState.refreshAutomation() }
    }

    private func wordListBinding(_ keyPath: WritableKeyPath<AutomationSettings, [String]>) -> Binding<String> {
        Binding(
            get: { appState.automationSettings[keyPath: keyPath].joined(separator: "；") },
            set: { text in
                appState.automationSettings[keyPath: keyPath] = text
                    .split(whereSeparator: { $0.isNewline || $0 == "；" || $0 == ";" })
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
        )
    }

    private func save() {
        isSaving = true
        message = nil
        error = nil
        Task {
            do {
                try await appState.saveAutomation()
                message = "后端已接受并返回更新后的自动化设置。"
            } catch {
                self.error = error.localizedDescription
            }
            isSaving = false
        }
    }
}
