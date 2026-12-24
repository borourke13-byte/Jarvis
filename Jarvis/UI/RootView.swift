import SwiftUI

struct RootView: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("keepScreenOn") private var keepScreenOn = false
    @AppStorage("greetingName") private var greetingName = ""
    @AppStorage("speakGreeting") private var speakGreeting = true
    @AppStorage("sayNameAs") private var sayNameAs = ""

    #if os(macOS)
    @State private var selection: SidebarItem? = .board
    #else
    @State private var path: [Area] = []
    @State private var showingSettings = false
    #endif

    var body: some View {
        content
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { hub.reconnectIfNeeded() }
                applyKeepScreenOn()
            }
            .onChange(of: keepScreenOn) { _, _ in applyKeepScreenOn() }
            .onChange(of: hub.doorbellRing) { _, ring in
                // Someone pressed the doorbell: go to its live view. iOS can't
                // bring Jarvis forward from the background, so only while open.
                guard ring != nil else { return }
                #if os(macOS)
                selection = .area(.cameras)
                #else
                guard scenePhase == .active else { return }
                showingSettings = false
                if path.last != .cameras { path = [.cameras] }
                #endif
            }
            .onAppear(perform: applyKeepScreenOn)
            .task { await greet() }
            .task {
                // Breaking news and weather alerts pop up on the board, so
                // they're checked all the time Jarvis is open.
                while !Task.isCancelled {
                    await NewsStore.shared.refresh()
                    try? await Task.sleep(nanoseconds: 300 * 1_000_000_000)
                }
            }
    }

    /// Says the greeting when the app opens. Waits briefly for the hub so the
    /// name is known when no name is set on this device.
    private func greet() async {
        // Launched with "-JarvisQuiet YES" (as after an automatic rebuild):
        // open without speaking.
        // Test copies in the simulator play through the Mac's speakers.
        let inSimulator = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil
        guard speakGreeting, !inSimulator, !UserDefaults.standard.bool(forKey: "JarvisQuiet") else { return }
        if greetingName.trimmingCharacters(in: .whitespaces).isEmpty {
            for _ in 0..<10 where hub.userName == nil {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
        JarvisVoice.shared.greetOnce(Greeting.spoken(hub: hub, chosenName: greetingName, sayNameAs: sayNameAs))
    }

    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        NavigationSplitView {
            List(selection: $selection) {
                Label("Board", systemImage: "square.grid.2x2").tag(SidebarItem.board)
                Section("Home") {
                    ForEach(Area.allCases) { area in
                        Label(area.title, systemImage: area.symbol).tag(SidebarItem.area(area))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            VStack(spacing: 0) {
                Group {
                    switch selection ?? .board {
                    case .board:
                        BoardView(open: { selection = .area($0) }, openSettings: nil)
                    case .area(let area):
                        AreaScreen(area: area)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                JarvisBar()
            }
            .background(Theme.ground)
        }
        #else
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                BoardView(open: { path.append($0) }, openSettings: { showingSettings = true })
                JarvisBar()
            }
            .background(Theme.ground.ignoresSafeArea())
            .scrollDismissesKeyboard(.immediately)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Area.self) { area in
                VStack(spacing: 0) {
                    AreaScreen(area: area)
                    JarvisBar()
                }
                .background(Theme.ground.ignoresSafeArea())
                .scrollDismissesKeyboard(.immediately)
                .navigationTitle(area.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Theme.ground, for: .navigationBar)
            }
        }
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                SettingsView()
                    .scrollDismissesKeyboard(.immediately)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingSettings = false }
                        }
                    }
            }
            .environment(hub)
            .preferredColorScheme(.dark)
        }
        .onAppear {
            if hub.status == .notSetUp { showingSettings = true }
        }
        #endif
    }

    private func applyKeepScreenOn() {
        #if os(iOS)
        // For the docked iPad: keep the board on screen instead of locking.
        UIApplication.shared.isIdleTimerDisabled = keepScreenOn && scenePhase == .active
        #endif
    }
}

enum SidebarItem: Hashable {
    case board
    case area(Area)
}
