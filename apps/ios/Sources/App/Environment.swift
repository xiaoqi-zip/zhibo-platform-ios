import SwiftUI

@MainActor
extension View {
    func withLiveEnvironment(_ appState: AppState) -> some View {
        self
            .environmentObject(appState.live)
            .environmentObject(appState.unattended)
            .environmentObject(appState.playlist)
            .environmentObject(appState.computer)
    }
}
