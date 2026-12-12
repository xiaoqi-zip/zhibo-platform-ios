import SwiftUI

struct ComputerView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var computer: ComputerViewModel
    @State private var replyContext: ReplyContext?

    var body: some View {
        List {
            Section {
                NoticeBanner(text: "此页面仅支持弹幕查看与人工回复。无电脑画面、无场景控制、无电脑推流控制。", color: AppTheme.orange)
                TextField("局域网主机，例如 192.168.1.20 或 mac.local", text: $appState.computerHost)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("端口（电脑版默认 17861）", text: $appState.computerPortText)
                    .keyboardType(.numberPad)
                SecureField("电脑连接 Token（至少 16 位，Keychain）", text: $appState.computerToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    StatusBadge(text: socketText, color: computer.socketState == .connected ? AppTheme.success : AppTheme.muted)
                    Spacer()
                    if computer.socketState == .connecting || computer.socketState == .connected {
                        Button("断开") { computer.disconnect() }
                    } else {
                        Button("连接并加载") { Task { await appState.connectComputer() } }
                    }
                }
                if appState.computerToken.isEmpty {
                    Text("Token 未配置").font(.caption).foregroundStyle(AppTheme.orange)
                }
                if let error = computer.lastError {
                    ErrorBanner(message: error)
                }
            } header: {
                Text("电脑连接")
            } footer: {
                Text("仅允许 localhost、.local 与局域网地址，HTTP 不开放到公网；鉴权使用 Bearer Token。")
            }
            .listRowBackground(AppTheme.card)

            Section {
                if computer.danmaku.isEmpty {
                    EmptyStateView(systemImage: "text.bubble", title: "暂无电脑弹幕", message: "连接电脑版后，弹幕列表和 WebSocket 更新会显示在这里。")
                        .listRowBackground(AppTheme.navy)
                } else {
                    ForEach(computer.danmaku) { comment in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(comment.nickname).font(.headline)
                                Spacer()
                                Text(comment.platform).font(.caption).foregroundStyle(AppTheme.muted)
                            }
                            Text(comment.content)
                            HStack {
                                Text(comment.timestamp.unixMillisecondsDate, style: .time)
                                Spacer()
                                Button("人工回复") { replyContext = ReplyContext(comment: comment) }
                                    .font(.caption.weight(.semibold))
                            }
                            .font(.caption)
                            .foregroundStyle(AppTheme.muted)
                            if comment.blocked == true {
                                Text(comment.blockedReason ?? "已被电脑版拦截").font(.caption).foregroundStyle(.red)
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(AppTheme.card)
                    }
                }
            } header: {
                HStack {
                    Text("电脑弹幕")
                    Spacer()
                    Button("刷新") { Task { await computer.refresh() } }
                        .font(.caption)
                }
            }
            .listRowBackground(AppTheme.card)

            Section("人工回复状态") {
                Text(computer.replyStatus).font(.footnote).foregroundStyle(AppTheme.muted)
                    .listRowBackground(AppTheme.card)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.navy)
        .navigationTitle("电脑连接")
        .loadingOverlay(computer.isLoading)
        .sheet(item: $replyContext) { context in
            ManualReplyView(comment: context.comment)
        }
        .onDisappear { computer.disconnect() }
    }

    private var socketText: String {
        switch computer.socketState {
        case .connecting: return "连接中"
        case .connected: return "WebSocket 已连接"
        case .disconnected: return "未连接"
        case .failed: return "连接失败"
        }
    }
}

private struct ReplyContext: Identifiable {
    let id = UUID()
    let comment: ComputerDanmaku
}

private struct ManualReplyView: View {
    @EnvironmentObject private var computer: ComputerViewModel
    @Environment(\.dismiss) private var dismiss
    let comment: ComputerDanmaku
    @State private var text = ""
    @State private var isSending = false

    var body: some View {
        NavigationStack {
            Form {
                Section("原弹幕") {
                    Text("\(comment.nickname)：\(comment.content)")
                }
                Section("人工回复") {
                    TextEditor(text: $text).frame(minHeight: 140)
                }
                Section {
                    Text("提交仅表示电脑版 API 已接受请求，实际平台发送结果以电脑版日志为准。")
                        .font(.caption).foregroundStyle(AppTheme.muted)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.navy)
            .navigationTitle("提交人工回复")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("提交") {
                        isSending = true
                        Task {
                            await computer.sendReply(text, to: comment)
                            isSending = false
                            dismiss()
                        }
                    }
                    .disabled(isSending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .loadingOverlay(isSending, text: "正在提交")
        }
    }
}
