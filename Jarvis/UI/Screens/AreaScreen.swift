import SwiftUI

/// The full screen behind each tile.
struct AreaScreen: View {
    let area: Area

    var body: some View {
        // The house fills the screen and is dragged to turn, so it doesn't scroll.
        if area == .house { HouseScreen() } else { scrolling }
    }

    private var scrolling: some View {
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
        .background(DuskBackdrop())
    }

    @ViewBuilder
    private var screen: some View {
        switch area {
        case .house: EmptyView()
        case .climate: ClimateScreen()
        case .security: SecurityScreen()
        case .lights: LightsScreen()
        case .weather: WeatherScreen()
        case .cameras: CamerasScreen()
        case .media: MediaScreen()
        case .sprinklers: SprinklersScreen()
        case .calendar: CalendarScreen()
        case .cars: GarageScreen()
        case .family: FamilyScreen()
        case .appliances: AppliancesScreen()
        case .pets: PetsScreen()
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
    /// The zone's name without the controller's name in front, such as
    /// "Front yard" rather than "Rain Bird Controller Front yard".
    /// How wide a word is in the zone-name font (semibold) at a given size.
    static func wordWidth(_ word: String, size: CGFloat) -> CGFloat {
        #if canImport(UIKit)
        let font = UIFont.systemFont(ofSize: size, weight: .semibold)
        #else
        let font = NSFont.systemFont(ofSize: size, weight: .semibold)
        #endif
        return ceil((word as NSString).size(withAttributes: [.font: font]).width)
    }

    static func shortName(_ zone: HubEntity) -> String {
        var name = zone.name
        for prefix in ["Rain Bird Controller ", "Rain Bird ", "Rainbird "] where name.hasPrefix(prefix) {
            name = String(name.dropFirst(prefix.count))
        }
        // Drop separators left in front, such as "- Front lawn" (Brian, 2026-12-03).
        name = name.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—:·|")))
        return name.isEmpty ? zone.name : name
    }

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
                // Readings only: program buttons and the schedule aren't readings.
                return (platform.contains("rainbird") || platform.contains("rain_bird"))
                    && ["sensor", "binary_sensor", "number"].contains(entity.domain)
            }
            // The connector gives rain delay twice (a setting and a sensor); keep one.
            .filter { !($0.domain == "sensor" && $0.entityId.hasSuffix("_raindelay")) }
            .sorted { readingName($0) < readingName($1) }
    }

    /// "Rain sensor" rather than "Rain Bird Controller Rainsensor".
    static func readingName(_ entity: HubEntity) -> String {
        var name = shortName(entity)
        for prefix in ["Controller "] where name.hasPrefix(prefix) { name = String(name.dropFirst(prefix.count)) }
        let fixes = ["Rainsensor": "Rain Sensor", "Raindelay": "Rain Delay", "Rain delay": "Rain Delay", "Rain sensor": "Rain Sensor"]
        return fixes[name] ?? name
    }

    static func readingValue(_ entity: HubEntity) -> String {
        if entity.isOffline { return "Offline" }
        if entity.domain == "binary_sensor" { return entity.state == "on" ? "Rain detected" : "No rain" }
        let unit = entity["unit_of_measurement"]?.string ?? ""
        let number = Double(entity.state).map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? entity.state.capitalized
        switch unit {
        case "d": return number == "1" ? "1 day" : "\(number) days"
        case "": return number
        default: return "\(number) \(unit)"
        }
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
                    Text(running.isEmpty ? "All zones off" : "Watering: \(running.map(Sprinklers.shortName).joined(separator: ", "))")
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
                            Text(Sprinklers.shortName(zone)).foregroundStyle(Theme.text).lineLimit(2)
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
                "Start \(zoneToStart.map(Sprinklers.shortName) ?? "this zone")?",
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
                                Text(Sprinklers.readingName(item)).foregroundStyle(Theme.text)
                                Spacer()
                                Text(Sprinklers.readingValue(item))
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
            let winter = WinterLock.isOn(hub)
            VStack(alignment: .leading, spacing: 8) {
                if winter && running.isEmpty {
                    Label("Winterized", systemImage: "snowflake")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                } else {
                    Text(running.isEmpty ? "All zones off" : "\(running.count) watering")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(running.isEmpty ? Theme.secondary : Theme.accent)
                }
                // One mini tile per zone: its name and a drop that shows its state.
                // A one-cell tile has room only for the drops; bigger tiles add
                // names, and the zone tiles grow to fill the space evenly.
                let small = !size.isExpanded
                // Columns are chosen so the rows come out even, such as 4 and 4
                // for 8 zones rather than 6 and 2.
                let most = small ? 4 : max(2, size.width * 2)
                let rows = Int((Double(zones.count) / Double(most)).rounded(.up))
                let columns = max(1, Int((Double(zones.count) / Double(max(rows, 1))).rounded(.up)))
                let extras = size.height >= 2 ? Sprinklers.extras(hub).filter { !$0.isOffline }.prefix(size.width * 2) : []
                GeometryReader { space in
                    let reserved: CGFloat = extras.isEmpty ? 0 : 26
                    // Zone tiles grow to fill the tile's height. A one-cell tile
                    // shows bare drops, so they may shrink below a box's size.
                    let fill = (space.size.height - reserved - CGFloat(rows - 1) * 6) / CGFloat(max(rows, 1))
                    let tileHeight = small ? max(40, min(56, fill)) : max(30, min(130, fill))
                    // One name size for the whole tile, small enough that the
                    // longest single word fits its cell without breaking.
                    let cellWidth = (space.size.width - CGFloat(columns - 1) * 6) / CGFloat(columns) - (small ? 0 : 8)
                    let widest = zones.flatMap { Sprinklers.shortName($0).split(separator: " ") }
                        .map { Sprinklers.wordWidth(String($0), size: 10) }.max() ?? 40
                    // When every name fits on one line (such as "Zone 1"), the
                    // text can be larger since it needs only one line.
                    let longestName = zones.map { Sprinklers.wordWidth(Sprinklers.shortName($0), size: 10) }.max() ?? 40
                    let oneLine = min(14, tileHeight * 0.3, 10 * (cellWidth - 4) / max(longestName, 1))
                    let wrapped = max(7, min(14, tileHeight * 0.2, 10 * (cellWidth - 4) / max(widest, 1)))
                    let fitsOneLine = oneLine >= 9
                    let nameFont = fitsOneLine ? oneLine : wrapped
                    VStack(alignment: .leading, spacing: 8) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
                            ForEach(zones) { zone in
                                ZoneMiniTile(zone: zone, winterized: winter, showName: true, boxed: !small, height: tileHeight,
                                             fontSize: nameFont, nameLines: fitsOneLine ? 1 : (small ? 3 : 2))
                            }
                        }
                        if !extras.isEmpty {
                            HStack(spacing: 14) {
                                ForEach(Array(extras)) { extra in
                                    Text("\(Sprinklers.readingName(extra)): \(Sprinklers.readingValue(extra))")
                                        .lineLimit(1)
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(Theme.secondary)
                        }
                    }
                }
            }
        }
    }
}

/// A zone as a small tile: a still drop when off, a drop with a red "no"
/// sign while winterized, and falling water while it's watering.
struct ZoneMiniTile: View {
    let zone: HubEntity
    let winterized: Bool
    var showName = true
    /// A box around each zone. The one-cell tile leaves it off, since there's
    /// no room for eight boxes and the drops read fine on their own.
    var boxed = true
    var height: CGFloat = 32
    /// The name size chosen by the tile for all its zones, so they match.
    var fontSize: CGFloat? = nil
    /// How many lines the names may take, so the drop leaves room for them.
    var nameLines: Int? = nil

    /// The name's size follows the zone tile's height, so it stays readable
    /// on a big tile and still fits on a one-cell tile (Brian, 2026-12-03:
    /// names under the zones, sized to the tile).
    private var nameSize: CGFloat {
        guard showName else { return 0 }
        if let fontSize { return fontSize }
        // One size for every zone on the tile (no per-name shrinking), so
        // short and long names match.
        return max(9, min(14, height * 0.2))
    }

    /// The drop fills what's left above the name.
    private var iconScale: CGFloat {
        // Room for two lines of name under the drop.
        let lines = CGFloat(nameLines ?? (boxed ? 2 : 3))
        let room = height - (showName ? nameSize * 1.2 * lines + 3 : 0) - 6
        return max(0.55, min(1.6, room / 22))
    }

    var body: some View {
        let watering = zone.state == "on"
        VStack(spacing: showName ? 3 : 0) {
            Spacer(minLength: 0)
            ZoneDrop(watering: watering, winterized: winterized && !watering)
                .frame(width: 22, height: 22)
                .scaleEffect(iconScale)
                // Reserve the scaled size, so the name sits below the drop
                // instead of over it.
                .frame(width: 22 * iconScale, height: 22 * iconScale)
            if showName {
                Text(Sprinklers.shortName(zone))
                    .font(.system(size: nameSize, weight: .semibold))
                    .foregroundStyle(watering ? Theme.text : Theme.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(nameLines ?? (boxed ? 2 : 3))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, boxed ? 4 : 0)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
        .background(boxed ? (watering ? Theme.accent.opacity(0.18) : Color.white.opacity(0.05)) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(boxed ? (watering ? Theme.accent.opacity(0.6) : Theme.edge) : Color.clear, lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel("\(zone.name), \(watering ? "watering" : (winterized ? "winterized" : "off"))")
    }
}

struct ZoneDrop: View {
    let watering: Bool
    let winterized: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if watering && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                ZStack {
                    // The drop bobs and little drops fall beneath it.
                    Image(systemName: "drop.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.accent)
                        .offset(y: -3 + 2 * sin(time * 6))
                    ForEach(0..<3, id: \.self) { index in
                        let phase = (time * 1.4 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
                        Circle()
                            .fill(Theme.accent.opacity(1 - phase))
                            .frame(width: 3, height: 3)
                            .offset(x: Double(index - 1) * 5, y: 4 + phase * 9)
                    }
                }
            }
        } else {
            ZStack {
                Image(systemName: watering ? "drop.fill" : "drop")
                    .font(.system(size: 15))
                    .foregroundStyle(watering ? Theme.accent : Theme.secondary.opacity(winterized ? 0.5 : 0.8))
                if winterized {
                    // A red "no" sign over the drop.
                    Circle()
                        .strokeBorder(Theme.alert, lineWidth: 2)
                    Rectangle()
                        .fill(Theme.alert)
                        .frame(width: 2, height: 22)
                        .rotationEffect(.degrees(-45))
                }
            }
        }
    }
}
