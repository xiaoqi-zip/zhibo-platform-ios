import SwiftUI
import UIKit

@main
@MainActor
struct ZhiBoPlatformApp: App {
    @StateObject private var appState = AppState()

    init() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(appState)
                .withLiveEnvironment(appState)
                .preferredColorScheme(.dark)
                .tint(AppTheme.orange)
        }
    }
}
