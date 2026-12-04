import SwiftUI

@main
struct JarvisApp: App {
    @State private var hub = HubStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(hub)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                #if os(iOS)
                .task { await GoogleAlarm.shared.start() }
                .onChange(of: scenePhase) { _, phase in
                    // Pick up devices added in Google Home without a force-quit.
                    if phase == .active { Task { await GoogleAlarm.shared.refreshIfStale() } }
                }
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1440, height: 900)
        #endif

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(hub)
                .preferredColorScheme(.dark)
                .frame(width: 520, height: 560)
        }
        #endif
    }
}
