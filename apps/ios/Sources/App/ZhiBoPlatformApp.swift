import SwiftUI
import UIKit

@main
@MainActor
struct ZhiBoPlatformApp: App {
    @StateObject private var appState = AppState()

    init() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        AppLogger.shared.installCrashHandler()
        AppLogger.shared.info("栖息智播启动")
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(appState)
                .environmentObject(AppPrefs.shared)
                .environmentObject(LockState.shared)
                .environmentObject(SettingsTemplateStore.shared)
                .withLiveEnvironment(appState)
                .preferredColorScheme(.dark)
                .tint(AppTheme.orange)
        }
    }
}
