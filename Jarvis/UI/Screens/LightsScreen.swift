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
                    Image(systemName: entity.state == "on" ? "lightbulb.fill" : "lightbulb")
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

    static func lights(_ hub: HubStore) -> [HubEntity] {
        hub.list("light").filter { isDevice(hub, $0) }
    }

    static func switches(_ hub: HubStore) -> [HubEntity] {
        hub.list("switch").filter { entity in
            guard isDevice(hub, entity) else { return false }
            let platform = hub.platforms[entity.entityId] ?? ""
            return switchPlatforms.contains(platform) || entity["device_class"]?.string == "outlet"
        }
    }

    static func all(_ hub: HubStore) -> [HubEntity] { lights(hub) + switches(hub) }

    private static func isDevice(_ hub: HubStore, _ entity: HubEntity) -> Bool {
        hub.entityCategories[entity.entityId] == nil && !hub.hiddenEntities.contains(entity.entityId)
    }
}
