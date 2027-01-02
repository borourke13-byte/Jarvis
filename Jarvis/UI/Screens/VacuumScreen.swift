import SwiftUI

/// The robot vacuum (Brian's Tapo RV30 Max Plus). The hub has it twice: the
/// community Tapo connector (tapo_rv30: map, progress, history, consumables)
/// and Matter (basic status and commands, kept as the fallback). Jarvis shows
/// one robot: Tapo while it answers, otherwise Matter. The Litter-Robot is
/// also a "vacuum" on the hub, so it's left out.
/// Jarvis only reads and uses the normal vacuum actions; never tapo_rv30's
/// raw, setup or map-edit actions (a user lost saved maps that way).
@MainActor
enum Vacuum {
    static func all(_ hub: HubStore) -> [HubEntity] {
        hub.list("vacuum").filter { hub.platforms[$0.entityId] != "litterrobot" }
    }

    static func device(_ hub: HubStore) -> HubEntity? {
        if let sample = Stove.sampleVacuum(hub) { return sample }
        let vacuums = all(hub)
        let tapo = vacuums.first { hub.platforms[$0.entityId] == "tapo_rv30" }
        if let tapo, !tapo.isOffline { return tapo }
        return vacuums.first { hub.platforms[$0.entityId] == "matter" && !$0.isOffline } ?? tapo ?? vacuums.first
    }

    static func isTapo(_ hub: HubStore, _ vacuum: HubEntity) -> Bool {
        hub.platforms[vacuum.entityId] == "tapo_rv30"
    }

    /// Entities of the vacuum's device (both connectors share it), Tapo's first.
    static func parts(_ hub: HubStore, _ vacuum: HubEntity) -> [HubEntity] {
        var parts = hub.siblings(of: vacuum)
        if parts.isEmpty {
            let stem = String(vacuum.entityId.split(separator: ".").last ?? "")
            parts = hub.entities.values.filter { $0.entityId != vacuum.entityId && $0.entityId.contains(stem) }
        }
        return parts.sorted { (hub.platforms[$0.entityId] == "tapo_rv30" ? 0 : 1) < (hub.platforms[$1.entityId] == "tapo_rv30" ? 0 : 1) }
    }

    /// A part by domain and the end of its entity id; the "_2" the hub adds
    /// to a repeated name counts as the same ending.
    /// The vacuum's name in entity ids, e.g. "basenment_robot_vacuum".
    static func stem(_ vacuum: HubEntity) -> String {
        let id = String(vacuum.entityId.split(separator: ".").last ?? "")
        return id.hasSuffix("_2") ? String(id.dropLast(2)) : id
    }

    /// A part by domain and the end of its entity id: the exact id first
    /// (so "_status" doesn't find "_planner_status"), then any id with that
    /// ending. The "_2" the hub adds to a repeated name counts as the same id.
    static func part(_ hub: HubStore, _ vacuum: HubEntity, domain: String, suffix: String,
                     platform: String? = nil) -> HubEntity? {
        let candidates = parts(hub, vacuum).filter { entity in
            entity.domain == domain && !entity.isOffline
                && (platform == nil || hub.platforms[entity.entityId] == platform)
        }
        func bare(_ entity: HubEntity) -> String {
            entity.entityId.hasSuffix("_2") ? String(entity.entityId.dropLast(2)) : entity.entityId
        }
        let exact = "\(domain).\(stem(vacuum))\(suffix)"
        return candidates.first { bare($0) == exact } ?? candidates.first { bare($0).hasSuffix(suffix) }
    }

    static func number(_ entity: HubEntity?) -> Double? { entity.flatMap { Double($0.state) } }

    static func battery(_ hub: HubStore, _ vacuum: HubEntity) -> Int? {
        guard let value = number(part(hub, vacuum, domain: "sensor", suffix: "_battery")), value > 0 else { return nil }
        return Int(value.rounded())
    }

    static func isCleaning(_ hub: HubStore, _ vacuum: HubEntity) -> Bool {
        if vacuum.state == "cleaning" { return true }
        let operational = part(hub, vacuum, domain: "sensor", suffix: "_operational_state")?.state
        return operational == "running"
    }

    static func status(_ hub: HubStore, _ vacuum: HubEntity) -> String {
        if vacuum.isOffline { return "Offline" }
        if isTapo(hub, vacuum), let text = part(hub, vacuum, domain: "sensor", suffix: "_status", platform: "tapo_rv30")?.state,
           !["unknown", "unavailable", ""].contains(text) {
            return text.prefix(1).uppercased() + text.dropFirst()
        }
        let operational = part(hub, vacuum, domain: "sensor", suffix: "_operational_state")?.state
        switch operational ?? vacuum.state {
        case "running", "cleaning": return "Cleaning"
        case "paused": return "Paused"
        case "seeking_charger", "returning": return "Returning to dock"
        case "charging": return "Charging"
        case "docked": return "Docked"
        case "error": return "Needs attention"
        case "stopped", "idle": return "Idle"
        default: return vacuum.state.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// A plain-words problem, or nil when there's none.
    static func problem(_ hub: HubStore, _ vacuum: HubEntity) -> String? {
        if let error = part(hub, vacuum, domain: "sensor", suffix: "_error", platform: "tapo_rv30")?.state,
           !["ok", "none", "unknown", "unavailable", ""].contains(error.lowercased()) {
            return error
        }
        guard let error = part(hub, vacuum, domain: "sensor", suffix: "_operational_error")?.state,
              !["no_error", "unknown", "unavailable"].contains(error) else { return nil }
        let words = error.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// How far through the current clean, only while cleaning (the connector
    /// leaves the last value, or 0, in between).
    static func progress(_ hub: HubStore, _ vacuum: HubEntity) -> Int? {
        guard isCleaning(hub, vacuum),
              let value = number(part(hub, vacuum, domain: "sensor", suffix: "_clean_progress")) else { return nil }
        return Int(value.rounded())
    }

    static func room(_ hub: HubStore, _ vacuum: HubEntity) -> String? {
        guard isCleaning(hub, vacuum), let room = part(hub, vacuum, domain: "sensor", suffix: "_current_room")?.state,
              !["unknown", "unavailable", ""].contains(room) else { return nil }
        return room
    }

    static func map(_ hub: HubStore, _ vacuum: HubEntity) -> HubEntity? {
        part(hub, vacuum, domain: "image", suffix: "_map_image")
    }

    /// Parts that wear out: the connector gives each hours left and percent used.
    static func consumables(_ hub: HubStore, _ vacuum: HubEntity) -> [HubEntity] {
        parts(hub, vacuum)
            .filter { $0.domain == "sensor" && $0["limit_hours"] != nil && !$0.isOffline }
            .sorted { $0.name < $1.name }
    }

    static func shortName(_ entity: HubEntity) -> String {
        var name = entity.name
        for prefix in ["Robot Vacuum ", "Robot vacuum "] where name.hasPrefix(prefix) { name = String(name.dropFirst(prefix.count)) }
        for suffix in [" Remaining", " remaining"] where name.hasSuffix(suffix) { name = String(name.dropLast(suffix.count)) }
        return name
    }

    static func supports(_ vacuum: HubEntity, _ bit: Int) -> Bool {
        (Int(vacuum["supported_features"]?.double ?? 0) & bit) != 0
    }
    static let pauseBit = 4, stopBit = 8, dockBit = 16, fanSpeedBit = 32, locateBit = 512, startBit = 8192
}

/// The vacuum's live map from the hub (a transparent picture of the rooms,
/// path, dock and robot), fetched again whenever the hub redraws it.
struct VacuumMap: View {
    @Environment(HubStore.self) private var hub
    let image: HubEntity
    @State private var picture: PlatformImage?

    var body: some View {
        Group {
            if let picture {
                #if os(macOS)
                Image(nsImage: picture).resizable().scaledToFit()
                #else
                Image(uiImage: picture).resizable().scaledToFit()
                #endif
            } else {
                Color.clear
            }
        }
        .task(id: image.state) { await load() }
        .accessibilityLabel("Cleaning map")
    }

    private func load() async {
        guard let link = image["entity_picture"]?.string, let parts = URLComponents(string: link),
              let data = try? await hub.restGet(parts.path, query: parts.queryItems ?? []),
              let fresh = PlatformImage(data: data) else { return }
        picture = fresh
    }
}

/// The vacuum's part of the Appliances page.
struct VacuumScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        if let vacuum = Vacuum.device(hub) {
            Panel {
                VStack(alignment: .leading, spacing: 14) {
                    summary(vacuum)
                    if let map = Vacuum.map(hub, vacuum) {
                        VacuumMap(image: map)
                            .frame(maxWidth: .infinity, minHeight: 200, maxHeight: 460)
                    }
                    controls(vacuum)
                    settings(vacuum)
                    history(vacuum)
                    consumables(vacuum)
                }
            }
            Text(Vacuum.isTapo(hub, vacuum)
                 ? "From the Tapo connector on the hub. Rooms and map edits stay in the Tapo app."
                 : "From Matter on the hub (the Tapo connector isn't answering). Map and progress are in the Tapo app.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
        } else {
            NotConnectedNote(
                title: "Robot vacuum isn't on the hub",
                detail: "Add the vacuum to the hub and it will show here."
            )
        }
    }

    @ViewBuilder
    private func summary(_ vacuum: HubEntity) -> some View {
        HStack(spacing: 14) {
            Image(systemName: Vacuum.filledSymbol)
                .font(.system(size: 34))
                .foregroundStyle(Vacuum.isCleaning(hub, vacuum) ? Theme.good : Theme.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(Vacuum.status(hub, vacuum))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.text)
                if let battery = Vacuum.battery(hub, vacuum) {
                    Text("Battery \(battery)%")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
            }
            Spacer(minLength: 0)
            if vacuum.isOffline { OfflineBadge() }
        }
        if let progress = Vacuum.progress(hub, vacuum) {
            ProgressView(value: Double(progress), total: 100).tint(Theme.good)
            Text("\(progress)% done\(Vacuum.room(hub, vacuum).map { " · now in \($0)" } ?? "")")
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
        }
        if let problem = Vacuum.problem(hub, vacuum) {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.alert)
        }
    }

    private func controls(_ vacuum: HubEntity) -> some View {
        let cleaning = Vacuum.isCleaning(hub, vacuum)
        return PillRows(spacing: 10) {
            if !cleaning { control("play.fill", "Start", "start", vacuum) }
            if cleaning && Vacuum.supports(vacuum, Vacuum.pauseBit) { control("pause.fill", "Pause", "pause", vacuum) }
            if Vacuum.supports(vacuum, Vacuum.stopBit) { control("stop.fill", "Stop", "stop", vacuum) }
            if Vacuum.supports(vacuum, Vacuum.dockBit) { control("house.fill", "Dock", "return_to_base", vacuum) }
            if Vacuum.supports(vacuum, Vacuum.locateBit) { control("speaker.wave.2.fill", "Find it", "locate", vacuum) }
        }
        .disabled(vacuum.isOffline)
        .opacity(vacuum.isOffline ? 0.5 : 1)
    }

    private func control(_ symbol: String, _ title: String, _ service: String, _ vacuum: HubEntity) -> some View {
        PillButton(title: title, symbol: symbol) {
            Task { await hub.call("vacuum", service, entity: vacuum.entityId) }
        }
    }

    /// Suction and water with the Tapo connector; Matter's combined clean
    /// mode otherwise.
    @ViewBuilder
    private func settings(_ vacuum: HubEntity) -> some View {
        let speeds = vacuum["fan_speed_list"]?.array?.compactMap(\.string) ?? []
        let water = Vacuum.part(hub, vacuum, domain: "select", suffix: "_water_level", platform: "tapo_rv30")
        let mode = Vacuum.part(hub, vacuum, domain: "select", suffix: "_clean_mode", platform: "matter")
        let hasSuction = Vacuum.supports(vacuum, Vacuum.fanSpeedBit) && !speeds.isEmpty
        if hasSuction || water != nil {
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                if hasSuction {
                    row("Suction") {
                        Picker("Suction", selection: Binding(
                            get: { vacuum["fan_speed"]?.string ?? "" },
                            set: { speed in
                                Task { await hub.call("vacuum", "set_fan_speed", entity: vacuum.entityId, data: ["fan_speed": .string(speed)]) }
                            }
                        )) { ForEach(speeds, id: \.self) { Text($0).tag($0) } }
                    }
                }
                if let water { selectRow("Mop water", water) }
            }
            .disabled(vacuum.isOffline)
        } else if let mode {
            Divider()
            selectRow("Cleaning mode", mode).disabled(vacuum.isOffline)
        }
    }

    @ViewBuilder
    private func history(_ vacuum: HubEntity) -> some View {
        let last = Vacuum.part(hub, vacuum, domain: "sensor", suffix: "_last_clean", platform: "tapo_rv30")
        let runs = Vacuum.part(hub, vacuum, domain: "sensor", suffix: "_total_cleans", platform: "tapo_rv30")
        let hours = Vacuum.part(hub, vacuum, domain: "sensor", suffix: "_total_cleaning_time", platform: "tapo_rv30")
        let area = Vacuum.part(hub, vacuum, domain: "sensor", suffix: "_total_area_cleaned", platform: "tapo_rv30")
        if last != nil || runs != nil {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if let last, let date = HubDate.parse(last.state) {
                    let minutes = last["minutes"]?.double.map { " · \(Int($0.rounded())) min" } ?? ""
                    let squareFeet = last["area_m2"]?.double.map { " · \(Int(($0 * 10.7639).rounded())) sq ft" } ?? ""
                    Text("Last clean \(date.formatted(date: .abbreviated, time: .shortened))\(minutes)\(squareFeet)")
                }
                let totals = [
                    runs.map { "\($0.state) cleans" },
                    hours.flatMap { Vacuum.number($0) }.map { String(format: "%.1f hours", $0) },
                    area.map { "\($0.state) \(($0["unit_of_measurement"]?.string ?? "").replacingOccurrences(of: "ft²", with: "sq ft"))" },
                ].compactMap { $0 }
                if !totals.isEmpty {
                    Text("In all: " + totals.joined(separator: " · "))
                }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.secondary)
        }
    }

    /// Parts that wear out, with the hours they have left.
    @ViewBuilder
    private func consumables(_ vacuum: HubEntity) -> some View {
        let consumables = Vacuum.consumables(hub, vacuum)
        if !consumables.isEmpty {
            Divider()
            VStack(spacing: 10) {
                ForEach(consumables) { part in
                    let used = part["percent_used"]?.double ?? 0
                    HStack {
                        Text(Vacuum.shortName(part)).foregroundStyle(Theme.text)
                        Spacer()
                        Text("\(Int((Vacuum.number(part) ?? 0).rounded())) h left")
                            .foregroundStyle(used >= 90 ? Theme.alert : Theme.secondary)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.text)
            Spacer()
            content().labelsHidden().fixedSize()
        }
    }

    private func selectRow(_ title: String, _ select: HubEntity) -> some View {
        let options = select["options"]?.array?.compactMap(\.string) ?? []
        return row(title) {
            Picker(title, selection: Binding(
                get: { select.state },
                set: { choice in
                    Task { await hub.call("select", "select_option", entity: select.entityId, data: ["option": .string(choice)]) }
                }
            )) { ForEach(options, id: \.self) { Text($0.prefix(1).uppercased() + $0.dropFirst()).tag($0) } }
        }
    }
}

extension Vacuum {
    /// The filled robot vacuum for the status card; a filled disc before iOS 18 / macOS 15.
    static var filledSymbol: String {
        if #available(iOS 18, macOS 15, *) { return "robotic.vacuum.fill" }
        return "circle.circle.fill"
    }
}
