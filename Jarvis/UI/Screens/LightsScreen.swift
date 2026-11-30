import SwiftUI

struct LightsScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let lights = hub.list("light")
        let switches = hub.list("switch").filter { !Sprinklers.isZone(hub)($0) && hub.platforms[$0.entityId] != "tryfi" }
        NotConnectedNote(
            title: "Cync plugs and switches aren't connected yet",
            detail: "The hub's Cync connector only supports bulbs and light strips, so other ways in are being looked at. Anything the hub can already switch is listed below."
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
