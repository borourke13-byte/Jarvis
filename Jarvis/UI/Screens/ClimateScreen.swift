import SwiftUI

struct ClimateScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let thermostats = hub.list("climate")
        if thermostats.isEmpty {
            WaitingNote(empty: "No thermostat found in the hub.")
        }
        ForEach(thermostats) { thermostat in
            ThermostatPanel(entity: thermostat)
        }
        // The weather service's readings live on the Weather screen, not here (Brian, 2026-12-28).
        let sensors = hub.list("sensor").filter {
            ($0["device_class"]?.string == "temperature" || $0["device_class"]?.string == "humidity")
                && hub.platforms[$0.entityId] != "nws"
        }
        if !sensors.isEmpty {
            SectionTitle(text: "Sensors")
            Panel {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(sensors) { sensor in
                        HStack {
                            Text(sensor.name).foregroundStyle(Theme.text)
                            Spacer()
                            Text("\(sensor.state)\(sensor["unit_of_measurement"]?.string ?? "")")
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                }
            }
        }
    }
}

struct ThermostatPanel: View {
    @Environment(HubStore.self) private var hub
    let entity: HubEntity

    private var step: Double { entity["target_temp_step"]?.double ?? 1 }
    private var minimum: Double { entity["min_temp"]?.double ?? 45 }
    private var maximum: Double { entity["max_temp"]?.double ?? 92 }

    var body: some View {
        Panel(padding: 24) {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text(entity.name).font(.title2.weight(.semibold)).foregroundStyle(Theme.text)
                    if entity.isOffline { OfflineBadge() }
                    Spacer()
                    if let humidity = entity["current_humidity"]?.double {
                        Label("\(Int(humidity))%", systemImage: "humidity")
                            .foregroundStyle(Theme.secondary)
                    }
                }

                // Ring beside the controls when there's room, above them on a phone.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 28) {
                        ring.frame(width: 150, height: 150)
                        controls
                    }
                    VStack(spacing: 18) {
                        ring.frame(width: 130, height: 130)
                        controls
                    }
                    .frame(maxWidth: .infinity)
                }

                let modes = entity["hvac_modes"]?.stringArray ?? []
                if !modes.isEmpty {
                    // Heat / Cool / Off as one segmented control (Look A).
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Mode").font(.subheadline).foregroundStyle(Theme.secondary)
                        Picker("Mode", selection: Binding(
                            get: { entity.state },
                            set: { mode in
                                Task { await hub.call("climate", "set_hvac_mode", entity: entity.entityId, data: ["hvac_mode": .string(mode)]) }
                            })) {
                            ForEach(modes, id: \.self) { Text(modeName($0)).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.large)
                    }
                    .disabled(entity.isOffline)
                }
                let presets = entity["preset_modes"]?.stringArray ?? []
                if !presets.isEmpty {
                    choiceRow(title: "Comfort setting", options: presets, current: entity["preset_mode"]?.string ?? "", label: { Climate.presetName($0) }) { preset in
                        Task { await hub.call("climate", "set_preset_mode", entity: entity.entityId, data: ["preset_mode": .string(preset)]) }
                    }
                }
            }
        }
    }

    private var ring: some View {
        TemperatureRing(current: entity["current_temperature"]?.double,
                        target: entity["temperature"]?.double)
    }

    @ViewBuilder
    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(ClimateText.mode(entity))
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.text)
            if let low = entity["target_temp_low"]?.double, let high = entity["target_temp_high"]?.double {
                stepper(label: "Heat to", value: low) { newLow in
                    ["target_temp_low": .double(newLow), "target_temp_high": .double(high)]
                }
                stepper(label: "Cool to", value: high) { newHigh in
                    ["target_temp_low": .double(low), "target_temp_high": .double(newHigh)]
                }
            } else if let target = entity["temperature"]?.double {
                stepper(label: "Set to", value: target) { newTarget in
                    ["temperature": .double(newTarget)]
                }
            }
        }
    }

    private func stepper(label: String, value: Double, data: @escaping (Double) -> [String: JSONValue]) -> some View {
        HStack(spacing: 10) {
            Text(label).foregroundStyle(Theme.secondary).fixedSize().frame(minWidth: 56, alignment: .leading)
            RoundButton(symbol: "minus", label: "\(label) lower") {
                let new = max(minimum, value - step)
                Task { await hub.call("climate", "set_temperature", entity: entity.entityId, data: data(new)) }
            }
            Text(formatTemperature(value))
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minWidth: 56)
            RoundButton(symbol: "plus", label: "\(label) higher") {
                let new = min(maximum, value + step)
                Task { await hub.call("climate", "set_temperature", entity: entity.entityId, data: data(new)) }
            }
        }
        .disabled(entity.isOffline)
    }

    private func choiceRow(title: String, options: [String], current: String, label: @escaping (String) -> String, choose: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline).foregroundStyle(Theme.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options, id: \.self) { option in
                        Button { choose(option) } label: {
                            Text(label(option))
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 16)
                                .frame(height: 44)
                                .foregroundStyle(Theme.text)
                                .jarvisGlass(Capsule(), tint: option == current ? Theme.accent.opacity(0.6) : nil)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .disabled(entity.isOffline)
    }

    private func modeName(_ mode: String) -> String {
        switch mode {
        case "heat_cool": return "Heat and cool"
        case "fan_only": return "Fan only"
        default: return mode.capitalized
        }
    }
}

enum Climate {
    /// The ecobee comfort setting's name in Jarvis. Only the label changes;
    /// the ecobee keeps its own name (Brian, 2026-12-28: "Vacation").
    static func presetName(_ preset: String) -> String {
        switch preset.lowercased() {
        case "away_indefinitely": return "Vacation"
        default: return preset.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
