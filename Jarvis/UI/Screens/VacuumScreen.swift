import SwiftUI

/// The robot vacuum (Brian's Tapo RV30 Max Plus, on the hub through Matter).
/// The Litter-Robot is also a "vacuum" on the hub, so it's left out.
@MainActor
enum Vacuum {
    static func device(_ hub: HubStore) -> HubEntity? {
        let vacuums = hub.list("vacuum").filter { hub.platforms[$0.entityId] != "litterrobot" }
        return vacuums.first { hub.platforms[$0.entityId] == "matter" } ?? vacuums.first
    }

    /// Another entity of the vacuum's device, by the end of its entity id.
    static func part(_ hub: HubStore, _ vacuum: HubEntity, domain: String, suffix: String) -> HubEntity? {
        let device = hub.deviceIds[vacuum.entityId]
        return hub.list(domain).first { entity in
            entity.entityId.hasSuffix(suffix)
                && (device == nil ? entity.entityId.contains(vacuum.entityId.split(separator: ".").last ?? "")
                                  : hub.deviceIds[entity.entityId] == device)
        }
    }

    static func battery(_ hub: HubStore, _ vacuum: HubEntity) -> Int? {
        guard let sensor = part(hub, vacuum, domain: "sensor", suffix: "_battery"),
              let value = Double(sensor.state) else { return nil }
        return Int(value.rounded())
    }

    static func mode(_ hub: HubStore, _ vacuum: HubEntity) -> HubEntity? {
        part(hub, vacuum, domain: "select", suffix: "_clean_mode")
    }

    /// The Matter operational state (docked, charging, running…) when the hub
    /// has it, otherwise the vacuum's own state.
    static func status(_ hub: HubStore, _ vacuum: HubEntity) -> String {
        if vacuum.isOffline { return "Offline" }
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

    static func isCleaning(_ hub: HubStore, _ vacuum: HubEntity) -> Bool {
        status(hub, vacuum) == "Cleaning" || vacuum.state == "cleaning"
    }

    /// A plain-words problem, or nil when there's none.
    static func problem(_ hub: HubStore, _ vacuum: HubEntity) -> String? {
        guard let error = part(hub, vacuum, domain: "sensor", suffix: "_operational_error")?.state,
              !["no_error", "unknown", "unavailable"].contains(error) else { return nil }
        let words = error.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    // Vacuum features the hub reports (supported_features bits).
    static func supports(_ vacuum: HubEntity, _ bit: Int) -> Bool {
        (Int(vacuum["supported_features"]?.double ?? 0) & bit) != 0
    }
    static let pauseBit = 4, stopBit = 8, dockBit = 16, locateBit = 512, startBit = 8192
}

struct VacuumTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        if let vacuum = Vacuum.device(hub) {
            let cleaning = Vacuum.isCleaning(hub, vacuum)
            VStack(alignment: .leading, spacing: 8) {
                Text(Vacuum.status(hub, vacuum))
                    .font(.headline)
                    .foregroundStyle(cleaning ? Theme.good : Theme.text)
                    .lineLimit(1)
                if let problem = Vacuum.problem(hub, vacuum) {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.alert)
                        .lineLimit(2)
                } else if let battery = Vacuum.battery(hub, vacuum), battery > 0 {
                    Label("\(battery)%", systemImage: "battery.75percent")
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: 12) {
                    if cleaning, Vacuum.supports(vacuum, Vacuum.pauseBit) {
                        labeled("pause.fill", "Pause") {
                            await hub.call("vacuum", "pause", entity: vacuum.entityId)
                        }
                    } else {
                        labeled("play.fill", "Start", tint: Theme.good.opacity(0.3)) {
                            await hub.call("vacuum", "start", entity: vacuum.entityId)
                        }
                    }
                    if Vacuum.supports(vacuum, Vacuum.dockBit) {
                        labeled("house.fill", "Dock") {
                            await hub.call("vacuum", "return_to_base", entity: vacuum.entityId)
                        }
                    }
                }
                .disabled(vacuum.isOffline)
            }
        } else {
            QuietTile(text: "Robot vacuum isn't on the hub yet")
        }
    }
    /// A round button with its word underneath (Brian, 2026-12-27).
    private func labeled(_ symbol: String, _ label: String, tint: Color = Theme.raised,
                         action: @escaping () async -> Void) -> some View {
        VStack(spacing: 3) {
            RoundButton(symbol: symbol, label: label, size: 36, tint: tint) { Task { await action() } }
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
        }
    }
}

struct VacuumScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        if let vacuum = Vacuum.device(hub) {
            let cleaning = Vacuum.isCleaning(hub, vacuum)
            Panel(padding: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        Image(systemName: "fan.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(cleaning ? Theme.good : Theme.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Vacuum.status(hub, vacuum))
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(Theme.text)
                            if let battery = Vacuum.battery(hub, vacuum), battery > 0 {
                                Text("Battery \(battery)%")
                                    .foregroundStyle(Theme.secondary)
                            }
                        }
                        Spacer()
                        if vacuum.isOffline { OfflineBadge() }
                    }
                    if let problem = Vacuum.problem(hub, vacuum) {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.alert)
                    }
                }
            }
            SectionTitle(text: "Controls")
            Panel {
                HStack(spacing: 18) {
                    control("play.fill", "Start", tint: Theme.good.opacity(0.3), show: !cleaning) {
                        await hub.call("vacuum", "start", entity: vacuum.entityId)
                    }
                    control("pause.fill", "Pause", show: cleaning && Vacuum.supports(vacuum, Vacuum.pauseBit)) {
                        await hub.call("vacuum", "pause", entity: vacuum.entityId)
                    }
                    control("stop.fill", "Stop", show: Vacuum.supports(vacuum, Vacuum.stopBit)) {
                        await hub.call("vacuum", "stop", entity: vacuum.entityId)
                    }
                    control("house.fill", "Dock", show: Vacuum.supports(vacuum, Vacuum.dockBit)) {
                        await hub.call("vacuum", "return_to_base", entity: vacuum.entityId)
                    }
                    control("speaker.wave.2.fill", "Find it", show: Vacuum.supports(vacuum, Vacuum.locateBit)) {
                        await hub.call("vacuum", "locate", entity: vacuum.entityId)
                    }
                }
                .disabled(vacuum.isOffline)
            }
            if let mode = Vacuum.mode(hub, vacuum) {
                SectionTitle(text: "Cleaning mode")
                Panel {
                    let options = mode["options"]?.array?.compactMap(\.string) ?? []
                    Picker("Cleaning mode", selection: Binding(
                        get: { mode.state },
                        set: { choice in
                            Task { await hub.call("select", "select_option", entity: mode.entityId, data: ["option": .string(choice)]) }
                        }
                    )) {
                        ForEach(options, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .disabled(vacuum.isOffline)
                }
            }
            Text("The hub doesn't get this vacuum's map, cleaning progress or rooms; those are in the Tapo app.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
        } else {
            NotConnectedNote(
                title: "Robot vacuum isn't on the hub",
                detail: "Add the vacuum to the hub through Matter and it will show here."
            )
        }
    }

    @ViewBuilder
    private func control(_ symbol: String, _ label: String, tint: Color = Theme.raised, show: Bool,
                         action: @escaping () async -> Void) -> some View {
        if show {
            VStack(spacing: 6) {
                RoundButton(symbol: symbol, label: label, tint: tint) { Task { await action() } }
                Text(label).font(.caption).foregroundStyle(Theme.secondary)
            }
        }
    }
}
