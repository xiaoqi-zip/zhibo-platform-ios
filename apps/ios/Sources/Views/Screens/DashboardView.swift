import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var live: LiveViewModel
    @EnvironmentObject private var unattended: UnattendedViewModel
    @EnvironmentObject private var theme: ThemeStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// 开启横向紧凑布局或处在宽屏时，状态卡改为四列
    private var columns: [GridItem] {
        let wide = theme.preferWideLayout && horizontalSizeClass == .regular
        let count = wide ? 4 : 2
        return Array(repeating: GridItem(.flexible()), count: count)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("栖息智播")
                        .font(.largeTitle.bold())
                    Text("原生 iPhone 直播与互动工作台")
                        .foregroundStyle(AppTheme.muted)
                }

                LazyVGrid(columns: columns, spacing: 12) {
                    DashboardStatusCard(title: "正常直播", value: live.state.title, detail: live.elapsed.liveClockText, color: live.state == .live ? AppTheme.success : AppTheme.blue, icon: "video.fill")
                    DashboardStatusCard(title: "无人直播", value: unattended.rtmpState.title, detail: unattended.currentItemName, color: unattended.rtmpState == .live ? AppTheme.success : AppTheme.orange, icon: "play.rectangle.fill")
                    DashboardStatusCard(title: "后端服务", value: appState.isBackendConfigured ? appState.backendHealth : "未配置", detail: socketText, color: AppTheme.blue, icon: "server.rack")
                    DashboardStatusCard(title: "真实平台", value: appState.platformSummary, detail: "模拟事件不计入真实互动", color: AppTheme.orange, icon: "bubble.left.and.bubble.right.fill")
                }

                if !appState.isBackendConfigured {
                    NoticeBanner(text: "后端未配置。产品、评论、自动化与 TTS 服务当前不可用。")
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeading(title: "工作区", subtitle: "所有成功状态均来自实际服务或推流回调")
                    DashboardLink(title: "正常直播", subtitle: "相机、麦克风与 RTMP 推流", icon: "camera.fill", destination: LiveView())
                    DashboardLink(title: "无人直播", subtitle: "本地素材、播放列表与真实 PCM 音频链路", icon: "film.fill", destination: UnattendedView())
                    DashboardLink(title: "产品管理", subtitle: "查询、新建、编辑与删除", icon: "bag.fill", destination: ProductsView())
                    DashboardLink(title: "评论与回复", subtitle: "模拟标识、拦截原因和回复日志", icon: "text.bubble.fill", destination: CommentsView())
                    DashboardLink(title: "电脑连接", subtitle: "仅弹幕查看和人工回复，无电脑画面", icon: "desktopcomputer", destination: ComputerView())
                }

                NoticeBanner(
                    text: "未配置后台运行模式。进入后台会主动停止采集、推流和 WebSocket，不会宣称仍在直播。",
                    color: AppTheme.orange
                )
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("工作台")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await appState.refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(!appState.isBackendConfigured)
            }
        }
        .task {
            if appState.isBackendConfigured {
                await appState.refreshPlatforms()
                appState.startBackendEvents()
            }
        }
    }

    private var socketText: String {
        guard appState.isBackendConfigured else { return "服务地址与 Token 待设置" }
        switch appState.backendSocketState {
        case .connected: return "WebSocket 已连接"
        case .connecting: return "WebSocket 连接中"
        case .failed: return "WebSocket 连接失败"
        case .disconnected: return "WebSocket 已断开"
        case nil: return "WebSocket 未连接"
        }
    }
}

private struct DashboardStatusCard: View {
    let title: String
    let value: String
    let detail: String
    let color: Color
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color)
            Text(title).font(.caption).foregroundStyle(AppTheme.muted)
            Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).font(.caption2).foregroundStyle(AppTheme.muted).lineLimit(2)
        }
        .businessCard()
    }
}

private struct DashboardLink<Destination: View>: View {
    let title: String
    let subtitle: String
    let icon: String
    let destination: Destination

    var body: some View {
        NavigationLink {
            destination
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(AppTheme.orange)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(AppTheme.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(AppTheme.muted)
            }
            .businessCard()
        }
        .buttonStyle(.plain)
    }
}
