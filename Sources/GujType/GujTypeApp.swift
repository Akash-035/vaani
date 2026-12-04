import SwiftUI

@main
struct VaaniApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        Window("Vaani", id: "settings") {
            SettingsView()
                .environmentObject(appState)
        }
        .defaultSize(width: 1060, height: 740)

        MenuBarExtra {
            MenuBarView()
                .environmentObject(appState)
        } label: {
            Image(systemName: appState.isRecording ? "waveform.circle.fill" : "keyboard")
        }
        .menuBarExtraStyle(.window)

    }
}
