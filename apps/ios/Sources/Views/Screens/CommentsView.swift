import SwiftUI

struct CommentsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var segment = 0
    @State private var retryingID: String?
    @State private var operationError: String?

    var body: some View {
        VStack(spacing: 0) {
            Picker("内容", selection: $segment) {
                Text("评论").tag(0)
                Text("回复日志").tag(1)
                Text("平台").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(16)

            List {
                if let error = operationError ?? appState.backendError {
                    ErrorBanner(message: error).listRowBackground(AppTheme.card)
                }
                if segment == 0 {
                    commentsContent
                } else if segment == 1 {
                    repliesContent
                } else {
                    platformsContent
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(AppTheme.navy)
        }
        .background(AppTheme.navy)
        .navigationTitle("评论与回复")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(!appState.isBackendConfigured)
            }
        }
        .loadingOverlay(appState.isLoadingComments || appState.isLoadingReplies || appState.isLoadingPlatforms)
        .task {
            await refresh()
            appState.startBackendEvents()
        }
    }

    @ViewBuilder
    private var commentsContent: some View {
        if appState.comments.isEmpty {
            EmptyStateView(
                systemImage: "bubble.left",
                title: appState.isBackendConfigured ? "暂无评论" : "后端未配置",
                message: "模拟评论会固定显示“模拟”，不会作为真实平台互动。"
            )
            .listRowBackground(AppTheme.navy)
        } else {
            ForEach(appState.comments) { comment in
                CommentRow(comment: comment, retryAction: {
                    guard retryingID == nil else { return }
                    retryingID = comment.id
                    Task {
                        do { try await appState.retryComment(comment) }
                        catch { operationError = error.localizedDescription }
                        retryingID = nil
                    }
                })
                .overlay {
                    if retryingID == comment.id { ProgressView() }
                }
                .listRowBackground(AppTheme.card)
            }
        }
    }

    @ViewBuilder
    private var repliesContent: some View {
        if appState.replies.isEmpty {
            EmptyStateView(
                systemImage: "arrowshape.turn.up.left",
                title: appState.isBackendConfigured ? "暂无回复日志" : "后端未配置",
                message: "ReplyLog 使用可选字段容错，缺失字段会明确显示未知。"
            )
            .listRowBackground(AppTheme.navy)
        } else {
            ForEach(appState.replies) { reply in
                ReplyRow(reply: reply).listRowBackground(AppTheme.card)
            }
        }
    }

    @ViewBuilder
    private var platformsContent: some View {
        NoticeBanner(text: "评论与回复状态分别来自后端 comments/reply；未启用时不会显示为已接入。")
            .listRowBackground(AppTheme.card)
        if appState.platforms.isEmpty {
            EmptyStateView(systemImage: "antenna.radiowaves.left.and.right.slash", title: "真实平台未接入", message: "当前没有真实平台连接信息。")
                .listRowBackground(AppTheme.navy)
        } else {
            ForEach(appState.platforms) { platform in
                HStack {
                    VStack(alignment: .leading) {
                        Text(platform.name).font(.headline)
                        Text(platform.platform).font(.caption).foregroundStyle(AppTheme.muted)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        StatusBadge(
                            text: platform.comments ? "评论已接入" : "评论未接入",
                            color: platform.comments ? AppTheme.success : AppTheme.muted
                        )
                        StatusBadge(
                            text: platform.reply ? "回复可用" : "回复不可用",
                            color: platform.reply ? AppTheme.success : AppTheme.muted
                        )
                        Text("\(platform.commentsStatus) / \(platform.replyStatus)")
                            .font(.caption2).foregroundStyle(AppTheme.muted)
                    }
                }
                .listRowBackground(AppTheme.card)
            }
        }
    }

    private func refresh() async {
        guard appState.isBackendConfigured else { return }
        await appState.refreshComments()
        await appState.refreshReplies()
        await appState.refreshPlatforms()
    }
}
