import SwiftUI

@MainActor
struct RootTabView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var lock: LockState
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            NavigationStack { DashboardView() }
                .tabItem { Label("首页", systemImage: "square.grid.2x2.fill") }
            NavigationStack { LiveView() }
                .tabItem { Label("正常直播", systemImage: "video.fill") }
            NavigationStack { UnattendedView() }
                .tabItem { Label("无人直播", systemImage: "play.rectangle.on.rectangle.fill") }
            NavigationStack { ProductsView() }
                .tabItem { Label("产品", systemImage: "bag.fill") }
            NavigationStack { SettingsView() }
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
        }
        .background(AppTheme.navy)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                appState.handleBackground()
                lock.handleBackground()
            } else if phase == .active && appState.isBackendConfigured {
                appState.startBackendEvents()
                Task { await appState.refreshAll() }
            }
        }
        .alert("提示", isPresented: Binding(
            get: { appState.globalAlert != nil },
            set: { if !$0 { appState.globalAlert = nil } }
        )) {
            Button("知道了") { appState.globalAlert = nil }
        } message: {
            Text(appState.globalAlert ?? "")
        }
        .overlay {
            if lock.isLocked {
                LockOverlayView()
                    .environmentObject(lock)
                    .transition(.opacity)
            }
        }
    }
}
