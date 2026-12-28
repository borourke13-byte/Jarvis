import SwiftUI

struct LightsScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let lights = Lighting.lights(hub)
        let switches = Lighting.switches(hub)
        NotConnectedNote(
            title: "Cync plugs and switches aren't connected yet",
            detail: "The hub's Cync connector only supports bulbs and light strips, so other ways in are being looked at. Lights and plugs the hub already has are listed below."
        )
        if !lights.isEmpty {
            SectionTitle(text: "Lights")
            ForEach(lights) { light in SwitchRow(entity: light) }
        }
        if !switches.isEmpty {
            SectionTitle(text: "Switches and plugs")
            ForEach(switches) { item in SwitchRow(entity: item) }
        }
    }
}

struct SwitchRow: View {
    @Environment(HubStore.self) private var hub
    let entity: HubEntity
    @State private var brightness: Double = 0
    @State private var dragging = false

    private var supportsBrightness: Bool {
        let modes = entity["supported_color_modes"]?.stringArray ?? []
        return entity.domain == "light" && modes.contains { $0 != "onoff" }
    }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: Lighting.symbol(hub, entity))
                        .foregroundStyle(entity.state == "on" ? Theme.warm : Theme.secondary)
                    Text(entity.name).foregroundStyle(Theme.text)
                    if entity.isOffline { OfflineBadge() }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { entity.state == "on" },
                        set: { on in
                            Task { await hub.call(entity.domain, on ? "turn_on" : "turn_off", entity: entity.entityId) }
                        }
                    ))
                    .labelsHidden()
                    .disabled(entity.isOffline)
                    .accessibilityLabel(entity.name)
                }
                if supportsBrightness && entity.state == "on" {
                    Slider(value: $brightness, in: 1...100, step: 1, onEditingChanged: { editing in
                        dragging = editing
                        if !editing {
                            Task { await hub.call("light", "turn_on", entity: entity.entityId, data: ["brightness_pct": .int(Int(brightness))]) }
                        }
                    })
                    .accessibilityLabel("\(entity.name) brightness")
                }
            }
        }
        .onAppear(perform: syncBrightness)
        .onChange(of: entity) { _, _ in syncBrightness() }
    }

    private func syncBrightness() {
        guard !dragging, let value = entity["brightness"]?.double else { return }
        brightness = max(1, (value / 255 * 100).rounded())
    }
}

/// What counts as a light or plug in Jarvis. Many connectors add their own
/// on/off settings to the hub (Nest, Rain Bird, the router and so on), so a
/// plain switch only counts when it comes from a lighting connector or the
/// hub marks it as an outlet.
@MainActor
enum Lighting {
    /// Connectors whose switches are real wall switches or plugs.
    /// "matter" covers Cync devices joined to the hub through Matter.
    static let switchPlatforms: Set<String> = ["cync", "cync_lights", "matter"]

    /// Room lights. The dog's collar light moved to Pets (Brian, 2026-12-27).
    static func lights(_ hub: HubStore) -> [HubEntity] {
        hub.list("light").filter { isDevice(hub, $0) && !isCollar(hub, $0) }
    }

    static func isCollar(_ hub: HubStore, _ entity: HubEntity) -> Bool {
        hub.platforms[entity.entityId] == "tryfi" || entity.name.lowercased().contains("collar")
    }

    static func switches(_ hub: HubStore) -> [HubEntity] {
        hub.list("switch").filter { entity in
            guard isDevice(hub, entity) else { return false }
            let platform = hub.platforms[entity.entityId] ?? ""
            return switchPlatforms.contains(platform) || entity["device_class"]?.string == "outlet"
        }
    }

    static func all(_ hub: HubStore) -> [HubEntity] { lights(hub) + switches(hub) }

    /// The oven light gets an oven and the dog's collar light a paw print
    /// (Brian, 2026-12-03); everything else a bulb.
    static func symbol(_ hub: HubStore, _ entity: HubEntity) -> String {
        let on = entity.state == "on"
        let name = entity.name.lowercased()
        if isOven(entity) { return "oven.fill" }
        if hub.platforms[entity.entityId] == "tryfi" || name.contains("collar") { return "pawprint.fill" }
        if entity.domain == "switch" { return on ? "powerplug.fill" : "powerplug" }
        return on ? "lightbulb.fill" : "lightbulb"
    }

    /// The light over the range ("Range Light" in the hub). Brian calls it
    /// the oven light.
    static func isOven(_ entity: HubEntity) -> Bool {
        let text = (entity.name + " " + entity.entityId).lowercased()
        return ["oven", "range", "stove"].contains { text.contains($0) }
    }

    /// A short label for a small tile: "Range Light" reads "Oven",
    /// "Benji Collar light" reads "Collar".
    static func shortName(_ hub: HubStore, _ entity: HubEntity) -> String {
        if isOven(entity) { return "Oven" }
        if hub.platforms[entity.entityId] == "tryfi" || entity.name.lowercased().contains("collar") {
            return "Collar"
        }
        // "Kitchen Plug - 1" reads "Kitchen 1", "Living Room Plug - 2" reads
        // "Living 2" (Brian, 2026-12-27).
        if let match = entity.name.firstMatch(of: /^(.+?)(?: Room)? Plug\s*-?\s*(\d+)$/) {
            return "\(match.1) \(match.2)"
        }
        var name = entity.name
        for suffix in [" LED Light", " Light", " light", " Lights", " lights"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
            break
        }
        return name.isEmpty ? entity.name : name
    }

    private static func isDevice(_ hub: HubStore, _ entity: HubEntity) -> Bool {
        hub.entityCategories[entity.entityId] == nil && !hub.hiddenEntities.contains(entity.entityId)
    }
}
