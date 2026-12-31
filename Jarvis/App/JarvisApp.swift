import SwiftUI

@main
struct JarvisApp: App {
    @State private var hub = HubStore()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        HomeStyle.goToOpening()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(hub)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                #if os(iOS)
                .task {
                    await GoogleAlarm.shared.start()
                    // Keep trying while no sensors are showing (the first
                    // load can fail on a slow or changing network).
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 60_000_000_000)
                        if GoogleAlarm.shared.sensors.isEmpty { await GoogleAlarm.shared.refreshIfStale() }
                    }
                }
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
