import SwiftUI

/// The full screen behind each tile.
struct AreaScreen: View {
    let area: Area

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                #if os(macOS)
                Label(area.title, systemImage: area.symbol)
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .padding(.bottom, 4)
                #endif
                screen
            }
            .padding(20)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.ground)
    }

    @ViewBuilder
    private var screen: some View {
        switch area {
        case .climate: ClimateScreen()
        case .security: SecurityScreen()
        case .lights: LightsScreen()
        case .weather: WeatherScreen()
        case .cameras: CamerasScreen()
        case .media: MediaScreen()
        case .sprinklers: SprinklersScreen()
        case .calendar: CalendarScreen()
        case .cars: CarsScreen()
        case .family: FamilyScreen()
        }
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(Theme.secondary)
            .padding(.top, 6)
    }
}

struct WaitingNote: View {
    @Environment(HubStore.self) private var hub
    let empty: String

    var body: some View {
        Panel {
            Text(hub.hasLoaded ? empty : "Waiting for the hub…")
                .foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: Sprinklers

@MainActor
enum Sprinklers {
    /// Zone switches from the hub's Rain Bird connector.
    static func zones(_ hub: HubStore) -> [HubEntity] {
        hub.list("switch").filter(isZone(hub))
    }

    static func isZone(_ hub: HubStore) -> (HubEntity) -> Bool {
        { entity in
            let platform = hub.platforms[entity.entityId] ?? ""
            return platform.contains("rainbird") || platform.contains("rain_bird")
        }
    }

    /// Other Rain Bird readings, such as the rain sensor or rain delay.
    static func extras(_ hub: HubStore) -> [HubEntity] {
        hub.entities.values
            .filter { entity in
                let platform = hub.platforms[entity.entityId] ?? ""
                return (platform.contains("rainbird") || platform.contains("rain_bird")) && entity.domain != "switch"
            }
            .sorted { $0.name < $1.name }
    }
}

struct SprinklersScreen: View {
    @Environment(HubStore.self) private var hub
    @State private var zoneToStart: HubEntity?

    var body: some View {
        let zones = Sprinklers.zones(hub)
        if zones.isEmpty {
            NotConnectedNote(
                title: "Rain Bird isn't connected yet",
                detail: "Once the sprinkler controller is hooked up to the hub, its zones will appear here with start and stop buttons."
            )
        } else {
            let running = zones.filter { $0.state == "on" }
            let locked = WinterLock.isOn(hub)
            WinterPanel()
            Panel {
                HStack(spacing: 12) {
                    Image(systemName: running.isEmpty ? "drop" : "drop.fill")
                        .font(.title)
                        .foregroundStyle(running.isEmpty ? Theme.secondary : Theme.accent)
                    Text(running.isEmpty ? "All zones off" : "Watering: \(running.map(\.name).joined(separator: ", "))")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.text)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: Theme.gap)], spacing: Theme.gap) {
                ForEach(zones) { zone in
                    Panel {
                        HStack {
                            Image(systemName: zone.state == "on" ? "drop.fill" : "drop")
                                .foregroundStyle(zone.state == "on" ? Theme.accent : Theme.secondary)
                            Text(zone.name).foregroundStyle(Theme.text).lineLimit(2)
                            if zone.isOffline { OfflineBadge() }
                            Spacer()
                            if zone.state == "on" || !locked {
                                Button {
                                    if zone.state == "on" {
                                        Task { await hub.call("switch", "turn_off", entity: zone.entityId) }
                                    } else {
                                        zoneToStart = zone
                                    }
                                } label: {
                                    Text(zone.state == "on" ? "Stop" : "Start")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 16)
                                        .frame(height: 44)
                                        .background(zone.state == "on" ? Theme.alert : Theme.accent, in: Capsule())
                                        .foregroundStyle(Theme.ground)
                                }
                                .buttonStyle(.plain)
                                .disabled(zone.isOffline)
                            }
                        }
                    }
                }
            }
            .confirmationDialog(
                "Start \(zoneToStart?.name ?? "this zone")?",
                isPresented: Binding(get: { zoneToStart != nil }, set: { if !$0 { zoneToStart = nil } }),
                titleVisibility: .visible
            ) {
                Button("Start watering") {
                    if let zone = zoneToStart, !WinterLock.isOn(hub) {
                        Task { await hub.call("switch", "turn_on", entity: zone.entityId) }
                    }
                    zoneToStart = nil
                }
                Button("Cancel", role: .cancel) { zoneToStart = nil }
            } message: {
                Text("This opens the valve for real. Only start it if the sprinkler system is in service, not winterized.")
            }
            let extras = Sprinklers.extras(hub)
            if !extras.isEmpty {
                SectionTitle(text: "Controller")
                Panel {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(extras) { item in
                            HStack {
                                Text(item.name).foregroundStyle(Theme.text)
                                Spacer()
                                Text("\(item.state) \(item["unit_of_measurement"]?.string ?? "")")
                                    .foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct SprinklersTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        let zones = Sprinklers.zones(hub)
        if zones.isEmpty {
            QuietTile(text: "Not connected yet")
        } else {
            let running = zones.filter { $0.state == "on" }
            VStack(alignment: .leading, spacing: 10) {
                // A sprinkler head for each zone; a running zone sprays water.
                HStack(spacing: 2) {
                    ForEach(zones.prefix(8 * max(1, size.width))) { zone in
                        SprinklerHead(running: zone.state == "on", frozen: WinterLock.isOn(hub), size: 30 * size.scale)
                    }
                }
                if WinterLock.isOn(hub) && running.isEmpty {
                    Label("Winterized", systemImage: "snowflake")
                        .font(.headline)
                        .foregroundStyle(Theme.accent)
                } else {
                    Text(running.isEmpty ? "All zones off" : "\(running.count) watering")
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                }
                // A bigger tile lists the zones by name.
                if size.isExpanded {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: max(1, size.width)), alignment: .leading, spacing: 6) {
                        ForEach(zones.prefix(size.width * (size.height * 5 - 3))) { zone in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(zone.state == "on" ? Theme.accent : Theme.secondary.opacity(0.4))
                                    .frame(width: 7, height: 7)
                                Text(zone.name)
                                    .font(.caption)
                                    .foregroundStyle(zone.state == "on" ? Theme.text : Theme.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
    }
}
