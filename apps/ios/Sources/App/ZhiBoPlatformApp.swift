import SwiftUI
import UIKit

@main
@MainActor
struct ZhiBoPlatformApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var license = LicenseService()
    @StateObject private var theme = ThemeStore.shared

    init() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        AppLogger.shared.installCrashHandler()
        AppLogger.shared.info("知栖智播启动")
    }

    var body: some Scene {
        WindowGroup {
            RootGateView()
                .environmentObject(appState)
                .environmentObject(license)
                .environmentObject(AppPrefs.shared)
                .environmentObject(LockState.shared)
                .environmentObject(SettingsTemplateStore.shared)
                .environmentObject(theme)
                .withLiveEnvironment(appState)
                .preferredColorScheme(theme.current.palette.isLight ? .light : .dark)
                .tint(theme.current.palette.orange)
        }
    }
}
