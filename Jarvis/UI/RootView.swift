import SwiftUI

struct RootView: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("keepScreenOn") private var keepScreenOn = false
    @AppStorage("greetingName") private var greetingName = ""
    @AppStorage("speakGreeting") private var speakGreeting = true
    @AppStorage("sayNameAs") private var sayNameAs = ""
    @AppStorage(HomeStyle.key) private var homeStyle = HomeStyle.standard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    #if os(macOS)
    @State private var selection: SidebarItem? = .board
    #else
    @State private var tab: JarvisTab = .home
    @State private var showingSettings = false
    /// The card open over the home screen, if any.
    @State private var homePath: [Area] = []
    @State private var showingAsk = false
    /// Room the pages leave under their content for the floating tab bar
    /// (and the Jarvis bar while it's open), measured so larger text sizes
    /// and the open Jarvis bar are covered too.
    @State private var barClearance: CGFloat = 84
    /// When Jarvis went to the background.
    @State private var leftAt: Date?
    #endif

    var body: some View {
        content
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { hub.reconnectIfNeeded() }
                #if os(iOS)
                // iOS keeps Jarvis running for a long time after it's closed,
                // so coming back after 10 minutes counts as opening it: the
                // home screen, in the view this device opens in.
                if phase == .background { leftAt = Date() }
                if phase == .active, let left = leftAt {
                    leftAt = nil
                    if Date().timeIntervalSince(left) > 600, !showingSettings {
                        tab = .home
                        homePath = []
                        HomeStyle.goToOpening()
                    }
                }
                #endif
                applyKeepScreenOn()
            }
            .onChange(of: keepScreenOn) { _, _ in applyKeepScreenOn() }
            .onChange(of: hub.doorbellRing) { _, ring in
                // Someone pressed the doorbell: go to its live view. iOS can't
                // bring Jarvis forward from the background, so only while open.
                guard ring != nil else { return }
                // House view turns to the door and shows the video there.
                #if os(macOS)
                selection = homeStyle == .house ? .board : .area(.cameras)
                #else
                guard scenePhase == .active else { return }
                homePath = []
                showingSettings = false
                tab = homeStyle == .house ? .home : .cameras
                #endif
            }
            .onAppear(perform: applyKeepScreenOn)
            .onAppear { hub.loadLitterSample() }
            .task { await greet() }
            .task {
                // The Connections check: every 5 minutes while Jarvis is open,
                // with a notification when something new needs attention.
                try? await Task.sleep(nanoseconds: 20 * 1_000_000_000)
                while !Task.isCancelled {
                    await Connections.shared.run(hub)
                    try? await Task.sleep(nanoseconds: 300 * 1_000_000_000)
                }
            }
            .task {
                // How hard it's raining or snowing. Tried often, since the hub
                // may still be connecting; it asks at most every 5 minutes.
                while !Task.isCancelled {
                    await StationReport.shared.refresh(hub)
                    try? await Task.sleep(nanoseconds: 20 * 1_000_000_000)
                }
            }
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
                Label("Home", systemImage: "house.fill").tag(SidebarItem.board)
                Section("Screens") {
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
                        HomeView(open: { selection = .area($0) }, openSettings: nil)
                    case .area(let area):
                        AreaScreen(area: area)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                JarvisBar()
            }
            .background(DuskBackdrop())
        }
        #else
        // Look A: the dusk backdrop, the chosen tab's page, and a floating
        // Liquid Glass tab bar with a separate round Jarvis button.
        ZStack(alignment: .bottom) {
            DuskBackdrop()
            Group {
                switch tab {
                case .home:
                    // A card opens as a page inside Home, so the tab bar stays
                    // and Garage looks the same from its card and its tab
                    // (Brian, 2026-12-29). The back arrow, a swipe from the
                    // left edge or the Home tab closes it.
                    NavigationStack(path: $homePath) {
                        HomeView(open: { homePath = [$0] }, openSettings: { showingSettings = true })
                            .safeAreaPadding(.bottom, barClearance)
                            .navigationTitle("Home")
                            .toolbar(.hidden, for: .navigationBar)
                            .navigationDestination(for: Area.self) { page($0) }
                    }
                case .cameras:
                    NavigationStack { page(.cameras) }
                case .family:
                    NavigationStack { page(.family) }
                case .garage:
                    NavigationStack { page(.cars) }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            VStack(spacing: 10) {
                if showingAsk {
                    JarvisBar()
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
                JarvisTabBar(tab: $tab, homePath: $homePath, showingAsk: $showingAsk)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            // The bars' height plus their bottom padding and a small gap.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barClearance = $0 + 16 }
        }
        .preferredColorScheme(.dark)
        // Settings moved from the tab bar to a gear beside the alert bell
        // (Brian, 2026-12-29); it opens as a sheet.
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                SettingsView()
                    .navigationTitle("Settings")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", systemImage: "xmark") { showingSettings = false }
                        }
                    }
            }
            .environment(hub)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
        }
        .sensoryFeedback(.selection, trigger: tab)
        .sensoryFeedback(.impact(weight: .light), trigger: homePath)
        .onAppear {
            #if DEBUG
            // The House view checks start on the home screen, hub or not.
            if UserDefaults.standard.string(forKey: "JarvisHouseMoment") != nil { return }
            #endif
            if hub.status == .notSetUp { showingSettings = true }
        }
        #endif
    }

    #if os(iOS)
    /// An area's page, the same whether it's a tab or opened from a card.
    private func page(_ area: Area) -> some View {
        // Inside the stack: padding outside it doesn't reach the page's
        // scroll view, so its last items ended up under the tab bar.
        AreaScreen(area: area)
            .navigationTitle(area.title)
            .navigationBarTitleDisplayMode(.large)
            .safeAreaPadding(.bottom, barClearance)
    }
    #endif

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

#if os(iOS)
enum JarvisTab: String, CaseIterable, Hashable {
    case home, cameras, family, garage

    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .cameras: "video.fill"
        case .family: "person.2.fill"
        case .garage: "door.garage.closed"
        }
    }
}

/// The floating Liquid Glass tab bar: four tabs with a sliding lens behind
/// the chosen one, and a separate round button that opens "Ask Jarvis".
struct JarvisTabBar: View {
    @Binding var tab: JarvisTab
    /// The card open inside Home; the Home tab always goes back past it.
    @Binding var homePath: [Area]
    @Binding var showingAsk: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var lens

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                HStack(spacing: 0) {
                    ForEach(JarvisTab.allCases, id: \.self) { item in
                        Button {
                            withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .bouncy(duration: 0.35)) {
                                tab = item
                                if item == .home { homePath = [] }
                            }
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: item.symbol).font(.system(size: 18, weight: .semibold))
                                Text(item.title).font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(tab == item ? Theme.accent : Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background {
                                if tab == item {
                                    Capsule()
                                        .fill(Color.white.opacity(0.14))
                                        .matchedGeometryEffect(id: "lens", in: lens)
                                }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.title)
                        .accessibilityAddTraits(tab == item ? .isSelected : [])
                    }
                }
                .padding(4)
                .glassEffect(.regular.interactive(), in: Capsule())

                Button {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.3)) { showingAsk.toggle() }
                } label: {
                    Image(systemName: showingAsk ? "xmark" : "waveform")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 62, height: 62)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(Theme.accent.opacity(0.55)).interactive(), in: Circle())
                .accessibilityLabel(showingAsk ? "Close Ask Jarvis" : "Ask Jarvis")
                .sensoryFeedback(.impact(weight: .medium), trigger: showingAsk)
            }
        }
    }
}
#endif
