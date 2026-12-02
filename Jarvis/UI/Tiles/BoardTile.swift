import SwiftUI
import MapKit

/// One tile on the board. Tapping the tile opens the area's full screen;
/// buttons inside the tile act directly.
struct BoardTile: View {
    @Environment(HubStore.self) private var hub
    let area: Area
    let open: (Area) -> Void
    /// While the board is being arranged, taps don't open the area.
    var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: area.symbol)
                    .foregroundStyle(glow ?? Theme.heading)
                Text(area.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.heading)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let status = TileStatus.text(area, hub) {
                    Text(status)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(glow ?? Theme.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.secondary.opacity(0.6))
            }
            tileContent
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
        }
        .padding(18)
        // Exactly the space the board gives it: content that doesn't fit is
        // cut off rather than pushing into the next row.
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack(alignment: .topTrailing) {
                Theme.tile
                if area == .weather, let weather = hub.list("weather").first {
                    WeatherBackdrop(condition: weather.state)
                }
                // A soft light in the tile's corner while it's active.
                if let glow {
                    Circle()
                        .fill(glow)
                        .frame(width: 200, height: 200)
                        .blur(radius: 40)
                        .opacity(0.22)
                        .offset(x: 60, y: -60)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).strokeBorder(Theme.edge, lineWidth: 1))
        .shadow(color: (glow ?? .clear).opacity(0.45), radius: 22)
        .contentShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .onTapGesture { if !editing { open(area) } }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open \(area.title)") { open(area) }
    }

    /// The color the tile glows in, or nil when nothing is going on.
    private var glow: Color? { TileStatus.glow(area, hub) }

    @ViewBuilder
    private var tileContent: some View {
        switch area {
        case .climate: ClimateTile()
        case .security: SecurityTile()
        case .lights: LightsTile()
        case .weather: WeatherTile()
        case .cameras: CamerasTile()
        case .media: MediaTile()
        case .sprinklers: SprinklersTile()
        case .calendar: CalendarTile()
        case .cars: CarsTile()
        case .family: FamilyTile()
        }
    }
}

/// What each tile says in its heading, and the color it glows in.
@MainActor
enum TileStatus {
    static func glow(_ area: Area, _ hub: HubStore) -> Color? {
        switch area {
        case .climate:
            switch hub.list("climate").first?["hvac_action"]?.string {
            case "heating": return Theme.warm
            case "cooling": return Theme.accent
            default: return nil
            }
        case .media:
            return hub.list("media_player").contains { $0.state == "playing" } ? Theme.accent : nil
        case .lights:
            return Lighting.all(hub).contains { $0.state == "on" } ? Theme.warm : nil
        case .security:
            return hub.list("alarm_control_panel").first?.state == "triggered" ? Theme.alert : nil
        default:
            return nil
        }
    }

    static func text(_ area: Area, _ hub: HubStore) -> String? {
        switch area {
        case .climate:
            guard let thermostat = hub.list("climate").first else { return nil }
            switch thermostat["hvac_action"]?.string {
            case "heating": return "Heating"
            case "cooling": return "Cooling"
            default: return nil
            }
        case .media:
            let players = hub.list("media_player")
            if players.contains(where: { $0.state == "playing" }) { return "Playing" }
            let on = players.filter { !$0.isOffline && $0.state != "off" && $0.state != "standby" }.count
            return on == 0 ? nil : "\(on) on"
        default:
            return nil
        }
    }
}

struct QuietTile: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading) {
            Spacer(minLength: 0)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: Climate

struct ClimateTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        if let thermostat = hub.list("climate").first {
            let target = ClimateControl.target(thermostat)
            let heating = thermostat["hvac_action"]?.string == "heating"
            let details = size.height >= 2 || size.width >= 2
            GeometryReader { space in
                let buttonSize: CGFloat = 44 * min(size.scale, 1.3)
                let textRoom: CGFloat = details && size.width < 2 ? 46 : 0
                let dial = max(80, min(space.size.height - textRoom, space.size.width - buttonSize * 2 - 24, 300))
                let layout = size.width >= 2 && size.height == 1
                    ? AnyLayout(HStackLayout(spacing: 18))
                    : AnyLayout(VStackLayout(spacing: 8))
                layout {
                    HStack(spacing: 6) {
                        TileStepButton(symbol: "minus", label: "Lower the set point", filled: false, size: buttonSize) {
                            ClimateControl.nudge(hub, thermostat, by: -1)
                        }
                        Spacer(minLength: 0)
                        SetPointDial(target: target, current: thermostat["current_temperature"]?.double,
                                     color: heating ? Theme.warm : Theme.accent)
                            .frame(width: dial, height: dial)
                        Spacer(minLength: 0)
                        TileStepButton(symbol: "plus", label: "Raise the set point", filled: true, size: buttonSize) {
                            ClimateControl.nudge(hub, thermostat, by: 1)
                        }
                    }
                    .frame(maxWidth: size.width >= 2 && size.height == 1 ? dial + buttonSize * 2 + 40 : .infinity)
                    .disabled(thermostat.isOffline || target == nil)
                    if details {
                        ClimateDetails(thermostat: thermostat)
                    }
                }
                .frame(width: space.size.width, height: space.size.height)
            }
            .overlay(alignment: .bottomLeading) {
                ClimateActivity(thermostat: thermostat, size: 18 * size.scale)
            }
            .frame(maxHeight: .infinity)
        } else {
            QuietTile(text: hub.hasLoaded ? "No thermostat found" : "Waiting for the hub")
        }
    }
}

/// What the furnace is doing, as moving pictures: a turning fan while the fan
/// runs, a flickering flame while heating, a snowflake while cooling.
struct ClimateActivity: View {
    let thermostat: HubEntity
    var size: CGFloat = 18

    var body: some View {
        let action = thermostat["hvac_action"]?.string ?? ""
        // The ecobee reports its fan separately; heating and cooling run it too.
        let fanRunning = thermostat["fan"]?.string == "on" || ["heating", "cooling", "fan"].contains(action)
        HStack(spacing: 8) {
            SpinningFan(running: fanRunning, size: size)
            if action == "heating" {
                FlickerFlame(burning: true, size: size)
            } else if action == "cooling" {
                Image(systemName: "snowflake")
                    .font(.system(size: size))
                    .foregroundStyle(Theme.accent)
                    .accessibilityLabel("Cooling")
            }
        }
    }
}

/// The extra lines a bigger Climate tile shows: mode, set point, humidity
/// and comfort setting.
struct ClimateDetails: View {
    let thermostat: HubEntity

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if thermostat.isOffline { OfflineBadge() }
            Text(ClimateText.mode(thermostat))
                .font(.headline)
                .foregroundStyle(Theme.text)
            HStack(spacing: 12) {
                if !ClimateText.target(thermostat).isEmpty {
                    Text(ClimateText.target(thermostat))
                }
                if let humidity = thermostat["current_humidity"]?.double {
                    Label("\(Int(humidity))%", systemImage: "humidity")
                }
                if let preset = thermostat["preset_mode"]?.string, !preset.isEmpty, preset != "none" {
                    Text(preset.capitalized)
                }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.secondary)
            .lineLimit(1)
        }
    }
}

/// Moves the thermostat's set point one step. With a heat-and-cool range,
/// both ends move together so the gap between them stays the same.
@MainActor
enum ClimateControl {
    static func target(_ entity: HubEntity) -> Double? {
        if let target = entity["temperature"]?.double { return target }
        if let low = entity["target_temp_low"]?.double, let high = entity["target_temp_high"]?.double {
            return entity["hvac_action"]?.string == "cooling" ? high : low
        }
        return nil
    }

    static func nudge(_ hub: HubStore, _ entity: HubEntity, by direction: Double) {
        let step = (entity["target_temp_step"]?.double ?? 1) * direction
        let minimum = entity["min_temp"]?.double ?? 45
        let maximum = entity["max_temp"]?.double ?? 92
        func clamp(_ value: Double) -> Double { min(max(value + step, minimum), maximum) }
        var data: [String: JSONValue]
        if let target = entity["temperature"]?.double {
            data = ["temperature": .double(clamp(target))]
        } else if let low = entity["target_temp_low"]?.double, let high = entity["target_temp_high"]?.double {
            data = ["target_temp_low": .double(clamp(low)), "target_temp_high": .double(clamp(high))]
        } else {
            return
        }
        Task { await hub.call("climate", "set_temperature", entity: entity.entityId, data: data) }
    }
}

/// The set point in the middle of a three-quarter arc, lit up to the set point.
struct SetPointDial: View {
    let target: Double?
    let current: Double?
    let color: Color

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: 0.75 * fraction)
                .stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(135))
                .shadow(color: color, radius: 6)
            GeometryReader { space in
                let side = min(space.size.width, space.size.height)
                VStack(spacing: 0) {
                    Text(formatTemperature(target))
                        .font(.system(size: side * 0.3, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.text)
                        .minimumScaleFactor(0.6)
                    Text("inside \(formatTemperature(current))")
                        .font(.system(size: max(11, side * 0.1)))
                        .foregroundStyle(Theme.secondary)
                }
                .frame(width: space.size.width, height: space.size.height)
            }
        }
        .padding(5)
        .accessibilityElement()
        .accessibilityLabel("Set to \(formatTemperature(target)), inside \(formatTemperature(current))")
    }

    /// 60° to 85° fills the arc, as in the design.
    private var fraction: CGFloat {
        guard let target else { return 0 }
        return CGFloat(min(max((target - 60) / 25, 0), 1))
    }
}

/// A round minus or plus button used right on the tiles.
struct TileStepButton: View {
    let symbol: String
    let label: String
    var filled = false
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .frame(width: size, height: size)
                .background(filled ? Theme.warm : Color.white.opacity(0.08), in: Circle())
                .foregroundStyle(filled ? Theme.ground : Theme.text)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct TemperatureRing: View {
    let current: Double?
    let target: Double?

    var body: some View {
        ZStack {
            Circle().stroke(Theme.raised, lineWidth: 8)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(Theme.warm, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(formatTemperature(current))
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.text)
        }
        .accessibilityElement()
        .accessibilityLabel("Inside \(formatTemperature(current)), set to \(formatTemperature(target))")
    }

    /// Fills the ring by temperature between 50° and 90°.
    private var fraction: CGFloat {
        guard let current else { return 0 }
        return CGFloat(min(max((current - 50) / 40, 0.02), 1))
    }
}

enum ClimateText {
    static func mode(_ entity: HubEntity) -> String {
        if let action = entity["hvac_action"]?.string, action != "idle", action != "off" {
            return action.capitalized
        }
        switch entity.state {
        case "heat_cool": return "Heat and cool"
        case "off": return "Off"
        default: return entity.state.capitalized
        }
    }

    static func target(_ entity: HubEntity) -> String {
        if let low = entity["target_temp_low"]?.double, let high = entity["target_temp_high"]?.double {
            return "Set \(formatTemperature(low)) to \(formatTemperature(high))"
        }
        if let target = entity["temperature"]?.double {
            return "Set to \(formatTemperature(target))"
        }
        return ""
    }
}

// MARK: Security

struct SecurityTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        if let alarm = hub.list("alarm_control_panel").first {
            HStack(spacing: 14) {
                Image(systemName: alarm.state.hasPrefix("armed") ? "lock.shield.fill" : "shield")
                    .font(.system(size: 44 * size.scale))
                    .foregroundStyle(alarm.state.hasPrefix("armed") ? Theme.good : Theme.secondary)
                Text(AlarmText.state(alarm.state))
                    .font(.system(size: 20 * size.scale, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }
        } else {
            QuietTile(text: "Alarm not connected yet")
        }
    }
}

enum AlarmText {
    static func state(_ state: String) -> String {
        switch state {
        case "armed_away": return "Armed away"
        case "armed_home": return "Armed home"
        case "armed_night": return "Armed night"
        case "disarmed": return "Disarmed"
        case "arming": return "Arming…"
        case "pending": return "Entry delay"
        case "triggered": return "Alarm!"
        default: return state.capitalized
        }
    }
}

// MARK: Lights

struct LightsTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        let lights = Lighting.all(hub)
        if lights.isEmpty {
            QuietTile(text: "Cync plugs and switches aren't connected to the hub yet")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(lights.filter { $0.state == "on" }.count) on")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                    ForEach(lights.prefix(max(4, size.width * size.height * 4))) { light in
                        LightButton(entity: light)
                    }
                }
            }
        }
    }
}

struct LightButton: View {
    @Environment(HubStore.self) private var hub
    let entity: HubEntity

    var body: some View {
        Button {
            Task { await hub.call(entity.domain, "toggle", entity: entity.entityId) }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: entity.state == "on" ? "lightbulb.fill" : "lightbulb")
                    .font(.title3)
                Text(entity.name)
                    .font(.caption)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(entity.state == "on" ? Theme.warm.opacity(0.25) : Theme.raised,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .foregroundStyle(entity.state == "on" ? Theme.warm : Theme.secondary)
        }
        .buttonStyle(.plain)
        .disabled(entity.isOffline)
        .accessibilityLabel("\(entity.name), \(entity.state == "on" ? "on" : "off")")
    }
}

// MARK: Weather

struct WeatherTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        if let weather = hub.list("weather").first {
            if size.height == 1 && size.width >= 2 && !hub.forecast.isEmpty {
                // Wide but short: today on the left, the days ahead beside it.
                HStack(alignment: .center, spacing: 18) {
                    now(weather)
                    forecast
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    now(weather)
                    if size.isExpanded && !hub.forecast.isEmpty {
                        forecast
                    }
                }
            }
        } else {
            QuietTile(text: "Weather source not chosen yet")
        }
    }

    /// More days as the tile grows: across when wide, down when tall.
    @ViewBuilder
    private var forecast: some View {
        if size.width >= 2 {
            let count = min(hub.forecast.count, size.height == 1 ? size.width * 2 - 2 : size.width * 2 - 1, 7)
            HStack(spacing: 0) {
                ForEach(hub.forecast.prefix(count)) { day in
                    VStack(spacing: 4) {
                        Text(day.date.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.secondary)
                        Image(systemName: WeatherText.symbol(day.condition))
                            .symbolRenderingMode(.multicolor)
                        Text(formatTemperature(day.high))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.text)
                        Text(formatTemperature(day.low))
                            .font(.caption)
                            .foregroundStyle(Theme.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        } else {
            VStack(spacing: 8) {
                ForEach(hub.forecast.prefix(size.height * 3 - 2)) { day in
                    HStack {
                        Text(day.date.formatted(.dateTime.weekday(.abbreviated)))
                            .foregroundStyle(Theme.secondary)
                            .frame(width: 40, alignment: .leading)
                        Image(systemName: WeatherText.symbol(day.condition))
                            .symbolRenderingMode(.multicolor)
                        Spacer()
                        Text("\(formatTemperature(day.low)) / \(formatTemperature(day.high))")
                            .foregroundStyle(Theme.text)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private func now(_ weather: HubEntity) -> some View {
            HStack(spacing: 14) {
                Image(systemName: WeatherText.symbol(weather.state))
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 40 * size.scale))
                VStack(alignment: .leading, spacing: 2) {
                    Text(formatTemperature(weather["temperature"]?.double))
                        .font(.system(size: 34 * size.scale, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.text)
                    Text(WeatherText.condition(weather.state))
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                    if size.isExpanded {
                        HStack(spacing: 10) {
                            if let feels = weather["apparent_temperature"]?.double {
                                Text("Feels \(formatTemperature(feels))")
                            }
                            if let wind = weather["wind_speed"]?.double {
                                Label("\(Int(wind.rounded())) \(weather["wind_speed_unit"]?.string ?? "")", systemImage: "wind")
                            }
                            if let humidity = weather["humidity"]?.double {
                                Label("\(Int(humidity))%", systemImage: "humidity")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                    }
                }
            }
    }
}

enum WeatherText {
    static func condition(_ state: String) -> String {
        switch state {
        case "clear-night": return "Clear"
        case "partlycloudy": return "Partly cloudy"
        case "lightning-rainy": return "Thunderstorms"
        case "snowy-rainy": return "Sleet"
        case "windy-variant": return "Windy"
        default: return state.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    static func symbol(_ state: String) -> String {
        switch state {
        case "sunny": return "sun.max.fill"
        case "clear-night": return "moon.stars.fill"
        case "partlycloudy": return "cloud.sun.fill"
        case "cloudy": return "cloud.fill"
        case "rainy": return "cloud.rain.fill"
        case "pouring": return "cloud.heavyrain.fill"
        case "lightning", "lightning-rainy": return "cloud.bolt.rain.fill"
        case "snowy": return "cloud.snow.fill"
        case "snowy-rainy", "hail": return "cloud.sleet.fill"
        case "fog": return "cloud.fog.fill"
        case "windy", "windy-variant": return "wind"
        default: return "cloud.sun"
        }
    }
}

// MARK: Cameras

struct CamerasTile: View {
    @Environment(HubStore.self) private var hub
    @State private var chosen: String?
    @State private var live = false

    var body: some View {
        let cameras = hub.list("camera")
        if cameras.isEmpty {
            QuietTile(text: "Nest doorbell and cameras aren't connected yet")
        } else {
            let camera = cameras.first(where: { $0.entityId == chosen }) ?? cameras[0]
            let canGoLive = hub.liveOnlyCameras.contains(camera.entityId) && !camera.isOffline
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    if live && canGoLive {
                        CameraLiveView(entity: camera)
                            .id(camera.entityId)
                    } else {
                        Button {
                            if canGoLive { live = true }
                        } label: {
                            CameraPicture(entity: camera, refreshSeconds: 60)
                        }
                        .buttonStyle(.plain)
                        .disabled(!canGoLive)
                        .accessibilityHint(canGoLive ? "Watches it live" : "")
                    }
                    if live && canGoLive {
                        HStack(spacing: 6) {
                            PulsingDot()
                            Text("LIVE · \(camera.name)").font(.caption.weight(.bold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color(hex: 0x0F151C).opacity(0.8), in: Capsule())
                        .foregroundStyle(Theme.alert)
                        .padding(8)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 6) {
                    ForEach(cameras) { option in
                        let picked = option.entityId == camera.entityId
                        Button {
                            chosen = option.entityId
                        } label: {
                            Text(option.name)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 32)
                                .background(picked ? Theme.text : Color(hex: 0x243140), in: Capsule())
                                .foregroundStyle(picked ? Theme.ground : Theme.heading)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(picked ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                    if live && canGoLive {
                        Button("Stop") { live = false }
                            .buttonStyle(.plain)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 32)
                            .background(Color.white.opacity(0.08), in: Capsule())
                            .foregroundStyle(Theme.text)
                    }
                }
            }
            // Live video ends after two minutes, to spare the battery cameras.
            .task(id: live) {
                guard live else { return }
                try? await Task.sleep(nanoseconds: 120 * 1_000_000_000)
                live = false
            }
        }
    }
}

// MARK: TVs and Sonos

struct MediaTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        let players = hub.list("media_player")
        let speakers = players.filter { MediaText.isSpeaker($0, hub) }
        let tvs = players.filter { !MediaText.isSpeaker($0, hub) }
        if players.isEmpty {
            QuietTile(text: hub.hasLoaded ? "No TVs or speakers found" : "Waiting for the hub")
        } else {
            let speaker = speakers.first(where: { $0.state == "playing" }) ?? speakers.first
            let showTVs = speaker == nil || size.isExpanded
            let layout = size.width >= 2 && size.height == 1
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 18))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            layout {
                if let speaker { SpeakerControls(entity: speaker) }
                if showTVs && !tvs.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(tvs.prefix(speaker == nil ? 4 : max(1, size.height * 3 - 2))) { tv in
                            TVSwitch(entity: tv)
                        }
                    }
                }
            }
        }
    }
}

/// What's playing on the Sonos, with play, skip and volume right on the tile.
struct SpeakerControls: View {
    @Environment(HubStore.self) private var hub
    let entity: HubEntity

    var body: some View {
        let playing = entity.state == "playing"
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
            EqualizerBars(playing: playing)
            VStack(alignment: .leading, spacing: 2) {
                Text(entity["media_title"]?.string ?? (entity.isOffline ? "Unreachable" : entity.name))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(entity["media_artist"]?.string ?? (playing ? "" : (entity.state == "paused" ? "Paused" : entity.name)))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
            }
            HStack(spacing: 8) {
                TileRoundButton(symbol: "backward.fill", label: "Previous track", size: 36) {
                    Task { await hub.call("media_player", "media_previous_track", entity: entity.entityId) }
                }
                TileRoundButton(symbol: playing ? "pause.fill" : "play.fill", label: playing ? "Pause" : "Play",
                                size: 44, tint: Theme.accent) {
                    Task { await hub.call("media_player", "media_play_pause", entity: entity.entityId) }
                }
                TileRoundButton(symbol: "forward.fill", label: "Next track", size: 36) {
                    Task { await hub.call("media_player", "media_next_track", entity: entity.entityId) }
                }
                Spacer(minLength: 4)
                TileRoundButton(symbol: "minus", label: "Volume down", size: 32) {
                    Task { await hub.call("media_player", "volume_down", entity: entity.entityId) }
                }
                if let level = entity["volume_level"]?.double {
                    Capsule().fill(Color.white.opacity(0.1))
                        .frame(width: 44, height: 6)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Theme.text).frame(width: 44 * CGFloat(min(max(level, 0), 1)))
                        }
                        .accessibilityLabel("Volume \(Int(level * 100)) percent")
                }
                TileRoundButton(symbol: "plus", label: "Volume up", size: 32) {
                    Task { await hub.call("media_player", "volume_up", entity: entity.entityId) }
                }
            }
            .disabled(entity.isOffline)
        }
    }
}

/// One TV with an on/off switch.
struct TVSwitch: View {
    @Environment(HubStore.self) private var hub
    let entity: HubEntity

    var body: some View {
        let isOn = !entity.isOffline && entity.state != "off" && entity.state != "standby"
        Button {
            Task { await hub.call("media_player", isOn ? "turn_off" : "turn_on", entity: entity.entityId) }
        } label: {
            HStack {
                Text(entity.name)
                    .font(.caption)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(isOn ? "On" : "Off")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 40, height: 24)
                    .background(isOn ? Theme.text : Color(hex: 0x243140), in: Capsule())
                    .foregroundStyle(isOn ? Theme.ground : Theme.secondary)
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entity.name), \(isOn ? "on" : "off")")
        .accessibilityHint(isOn ? "Turns it off" : "Turns it on")
    }
}

/// A small round button for the tiles.
struct TileRoundButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 40
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .semibold))
                .frame(width: size, height: size)
                .background(tint ?? Color.white.opacity(0.08), in: Circle())
                .foregroundStyle(tint == nil ? Theme.text : Theme.ground)
                .shadow(color: (tint ?? .clear).opacity(0.6), radius: tint == nil ? 0 : 10)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

enum MediaText {
    @MainActor
    static func isSpeaker(_ entity: HubEntity, _ hub: HubStore) -> Bool {
        hub.platforms[entity.entityId] == "sonos" || entity.name.lowercased().contains("sonos")
            || entity.entityId.contains("sonos") || entity["device_class"]?.string == "speaker"
    }

    static func nowPlaying(_ player: HubEntity) -> String {
        if let title = player["media_title"]?.string {
            if let artist = player["media_artist"]?.string { return "\(title) · \(artist)" }
            return title
        }
        if let source = player["source"]?.string { return source }
        return player.state.capitalized
    }
}

// MARK: Calendar

/// Today when small, the week ahead when wider or taller, the month when big.
struct CalendarTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        if hub.list("calendar").isEmpty {
            QuietTile(text: hub.hasLoaded ? "No calendars found" : "Waiting for the hub")
        } else if hub.calendarsUnavailable {
            QuietTile(text: "The hub can't reach the family calendar")
        } else if size.isLarge {
            CalendarMonth(events: hub.upcomingEvents, showTitles: size.width >= 3 || size.height >= 3)
        } else if size.isExpanded {
            CalendarWeek(events: hub.upcomingEvents)
        } else {
            CalendarToday(events: hub.upcomingEvents)
        }
    }
}

private func eventTime(_ event: CalendarEvent) -> String {
    event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened)
}

/// A tear-off calendar page: the month on a red band, today's date big.
struct CalendarPage: View {
    var date = Date()
    var width: CGFloat = 70

    var body: some View {
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                .font(.system(size: width * 0.17, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, width * 0.05)
                .background(Theme.alert)
            Text(date.formatted(.dateTime.day()))
                .font(.system(size: width * 0.46, weight: .bold, design: .rounded))
                .foregroundStyle(Color(hex: 0x1C2632))
                .minimumScaleFactor(0.6)
                .padding(.top, width * 0.02)
            Text(date.formatted(.dateTime.weekday(.wide)))
                .font(.system(size: width * 0.13, weight: .semibold))
                .foregroundStyle(Color(hex: 0x5E7186))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.bottom, width * 0.06)
        }
        .frame(width: width)
        .background(Color(hex: 0xF2F5F8))
        .clipShape(RoundedRectangle(cornerRadius: width * 0.14, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
        .accessibilityElement()
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
    }
}

struct CalendarToday: View {
    let events: [CalendarEvent]

    var body: some View {
        let now = Date()
        let today = events.filter { Calendar.current.isDateInToday($0.start) && ($0.end ?? $0.start) > now }
        HStack(alignment: .top, spacing: 12) {
            CalendarPage(width: 64)
            VStack(alignment: .leading, spacing: 6) {
                if today.isEmpty {
                    Text("Nothing else today")
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                    if let next = events.first(where: { $0.start > now }) {
                        EventBlock(event: next, showDay: true)
                    }
                } else {
                    ForEach(today.prefix(2)) { event in
                        EventBlock(event: event)
                    }
                    if today.count > 2 {
                        Text("+\(today.count - 2) more")
                            .font(.caption)
                            .foregroundStyle(Theme.secondary)
                    }
                }
            }
        }
    }
}

/// An event as a colored block, the way a calendar app shows it.
struct EventBlock: View {
    let event: CalendarEvent
    var showDay = false
    var compact = false

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.summary)
                    .font(.system(size: compact ? 10 : 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(compact ? 2 : 1)
                Text((showDay ? event.start.formatted(.dateTime.weekday(.abbreviated)) + " " : "") + eventTime(event))
                    .font(.system(size: compact ? 9 : 11))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, compact ? 2 : 3)
        .padding(.trailing, 4)
        .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct EventLine: View {
    let event: CalendarEvent

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(eventTime(event))
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 62, alignment: .leading)
            Text(event.summary)
                .font(.subheadline)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
        }
    }
}

/// The next seven days, one line per event, grouped by day. Shows as many
/// lines as the tile has room for, then says how many more there are.
struct CalendarWeek: View {
    @Environment(\.tileSize) private var size
    let events: [CalendarEvent]

    var body: some View {
        if size.width >= 2 {
            CalendarWeekColumns(events: events)
        } else {
            CalendarWeekList(events: events)
        }
    }
}

/// The next seven days side by side, like a week page in a calendar.
struct CalendarWeekColumns: View {
    @Environment(\.tileSize) private var size
    let events: [CalendarEvent]

    var body: some View {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        let now = Date()
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let room = max(1, size.height * 3 - 1)
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.element) { index, day in
                let items = events.filter { calendar.isDate($0.start, inSameDayAs: day) && ($0.end ?? $0.start) > now }
                let isToday = index == 0
                VStack(spacing: 4) {
                    Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(isToday ? Theme.alert : Theme.secondary)
                    Text(day.formatted(.dateTime.day()))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(isToday ? .white : Theme.text)
                        .frame(width: 26, height: 26)
                        .background(isToday ? Theme.alert : Color.clear, in: Circle())
                    ForEach(items.prefix(room)) { event in
                        EventBlock(event: event, compact: true)
                    }
                    if items.count > room {
                        Text("+\(items.count - room)")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .overlay(alignment: .leading) {
                    if index > 0 { Rectangle().fill(Theme.edge).frame(width: 1) }
                }
            }
        }
    }
}

/// The next seven days as a list grouped by day, for a narrow, tall tile.
struct CalendarWeekList: View {
    @Environment(\.tileSize) private var size
    let events: [CalendarEvent]

    private enum Line: Identifiable {
        case day(Date)
        case event(CalendarEvent)
        var id: String {
            switch self {
            case .day(let date): return "day-\(date.timeIntervalSince1970)"
            case .event(let event): return event.id
            }
        }
    }

    var body: some View {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        let now = Date()
        var lines: [Line] = []
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            let items = events.filter { calendar.isDate($0.start, inSameDayAs: day) && ($0.end ?? $0.start) > now }
            if !items.isEmpty {
                lines.append(.day(day))
                lines += items.map { .event($0) }
            }
        }
        // About six lines fit in one row of the board, eight more per extra row.
        let room = max(3, 6 + (size.height - 1) * 8)
        let fits = lines.count <= room ? lines : Array(lines.prefix(room - 1))
        let hidden = lines.count - fits.count
        let hiddenEvents = lines.suffix(hidden).filter { if case .event = $0 { return true } else { return false } }.count
        return VStack(alignment: .leading, spacing: 4) {
            if lines.isEmpty {
                Text("Nothing in the next seven days")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
            }
            ForEach(fits) { line in
                switch line {
                case .day(let day):
                    Text(calendar.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(calendar.isDateInToday(day) ? Theme.alert : Theme.secondary)
                case .event(let event):
                    EventLine(event: event)
                }
            }
            if hiddenEvents > 0 {
                Text("and \(hiddenEvents) more this week")
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
            }
        }
    }
}

/// About a month at a glance: this week and the next four, so the days
/// ahead always show even at the end of a month. Rows share the tile's height.
struct CalendarMonth: View {
    let events: [CalendarEvent]
    /// Room for event names; otherwise each day shows dots.
    let showTitles: Bool

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let weeks: [[Date]] = (0..<5).map { week in
            (0..<7).compactMap { calendar.date(byAdding: .day, value: week * 7 + $0, to: weekStart) }
        }
        let last = weeks.last?.last ?? today
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let ordered = Array(symbols[(calendar.firstWeekday - 1)...] + symbols[..<(calendar.firstWeekday - 1)])
        let sameMonth = calendar.isDate(weekStart, equalTo: last, toGranularity: .month)
        let title = sameMonth
            ? weekStart.formatted(.dateTime.month(.wide).year())
            : "\(weekStart.formatted(.dateTime.month(.abbreviated))) – \(last.formatted(.dateTime.month(.abbreviated).year()))"
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.secondary)
            HStack(spacing: 3) {
                ForEach(Array(ordered.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.secondary.opacity(0.7))
                        .frame(maxWidth: .infinity)
                }
            }
            VStack(spacing: 1) {
                ForEach(weeks, id: \.self) { week in
                    HStack(alignment: .top, spacing: 1) {
                        ForEach(week, id: \.self) { day in
                            dayCell(day,
                                    isToday: calendar.isDate(day, inSameDayAs: today),
                                    isPast: day < today,
                                    startsMonth: calendar.component(.day, from: day) == 1,
                                    items: events.filter { calendar.isDate($0.start, inSameDayAs: day) })
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .background(Theme.edge)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .frame(maxHeight: .infinity)
        }
    }

    private func dayCell(_ day: Date, isToday: Bool, isPast: Bool, startsMonth: Bool, items: [CalendarEvent]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(startsMonth ? day.formatted(.dateTime.month(.abbreviated).day()) : day.formatted(.dateTime.day()))
                .font(.system(size: 11, weight: isToday || startsMonth ? .bold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isToday ? .white : (isPast ? Theme.secondary.opacity(0.5) : Theme.text))
                .frame(minWidth: 18, minHeight: 18)
                .padding(.horizontal, startsMonth ? 4 : 0)
                .background(isToday ? Theme.alert : Color.clear, in: Capsule())
            if showTitles {
                ForEach(items.prefix(2)) { event in
                    Text(event.summary)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .padding(.horizontal, 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.accent.opacity(0.35), in: RoundedRectangle(cornerRadius: 3))
                }
                if items.count > 2 {
                    Text("+\(items.count - 2)")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.secondary)
                }
            } else if !items.isEmpty {
                HStack(spacing: 2) {
                    ForEach(0..<min(items.count, 3), id: \.self) { _ in
                        Circle().fill(Theme.accent).frame(width: 5, height: 5)
                    }
                }
                .padding(.leading, 3)
            }
        }
        .padding(3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isPast ? Color(hex: 0x111820) : Color(hex: 0x18212B))
    }
}

// MARK: Family

struct FamilyTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        let people = FamilyList.people(hub)
        let pets = FamilyList.pets(hub)
        if people.isEmpty && pets.isEmpty {
            QuietTile(text: hub.hasLoaded ? "No family members found" : "Waiting for the hub")
        } else {
            let located = (people + pets).filter { $0["latitude"]?.double != nil && $0["longitude"]?.double != nil }
            // A big tile gets a map beside or above the list.
            let showMap = size.isLarge && !located.isEmpty
            let layout = size.width >= 3
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            layout {
                if showMap {
                    FamilyMiniMap(people: people, pets: pets, located: located)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .frame(minHeight: 120)
                }
                VStack(alignment: .leading, spacing: 8) {
                    let room = showMap && size.width < 3 ? 4 : max(4, size.height * 4)
                    ForEach(people.prefix(max(1, room - min(pets.count, 1)))) { person in
                        FamilyRow(entity: person, isPet: false)
                    }
                    ForEach(pets.prefix(size.isExpanded ? pets.count : 1)) { pet in
                        FamilyRow(entity: pet, isPet: true)
                    }
                }
                .frame(maxWidth: size.width >= 3 ? 320 : .infinity, alignment: .leading)
            }
        }
    }
}

/// A small map of where everyone is, for a big Family tile.
struct FamilyMiniMap: View {
    let people: [HubEntity]
    let pets: [HubEntity]
    let located: [HubEntity]

    var body: some View {
        Map(initialPosition: .region(FamilyList.mapRegion(located)), interactionModes: []) {
            ForEach(located) { entity in
                let isPet = pets.contains(entity)
                Annotation(isPet ? FamilyList.petName(entity) : FamilyList.personName(entity), coordinate: CLLocationCoordinate2D(
                    latitude: entity["latitude"]?.double ?? 0,
                    longitude: entity["longitude"]?.double ?? 0
                )) {
                    Circle()
                        .fill(isPet ? Theme.warm : Theme.accent)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
        }
        // Fits everyone again whenever someone moves.
        .id(located.map { "\($0["latitude"]?.double ?? 0),\($0["longitude"]?.double ?? 0)" }.joined())
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .allowsHitTesting(false)
    }
}

struct FamilyRow: View {
    let entity: HubEntity
    let isPet: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isPet {
                Image(systemName: "pawprint.fill")
                    .font(.caption)
                    .foregroundStyle(entity.state == "home" ? Theme.good : Theme.warm)
                    .frame(width: 9)
            } else {
                Circle()
                    .fill(FamilyList.isHome(entity) ? Theme.good : Theme.secondary.opacity(0.5))
                    .frame(width: 9, height: 9)
            }
            Text(isPet ? FamilyList.petName(entity) : FamilyList.personName(entity))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(FamilyList.whereabouts(entity, isPet: isPet))
                .font(.caption)
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
        }
    }
}

@MainActor
enum FamilyList {
    /// Family members, located by their iPhones from the hub's Apple
    /// (iCloud) connection. Brian asked for iPhones only, so iPads, Macs and
    /// watches are left out. Without any, falls back to people set up in the hub.
    static func people(_ hub: HubStore) -> [HubEntity] {
        let phones = hub.list(platform: "icloud", domain: "device_tracker")
            .filter { $0.name.localizedCaseInsensitiveContains("iphone")
                || ($0["device_name"]?.string ?? "").localizedCaseInsensitiveContains("iphone") }
        if !phones.isEmpty { return phones.sorted { personName($0) < personName($1) } }
        return hub.list("person")
    }

    /// The person's name, not the phone's: "Brian's iPhone 17 Pro" and
    /// "iPhone (Gillian)" both read as the person's first name.
    static func personName(_ entity: HubEntity) -> String {
        for text in [entity.name, entity["device_name"]?.string ?? ""] {
            if let owner = ownerName(in: text) { return owner }
        }
        if let owner = entity["owner_fullname"]?.string, let first = owner.split(separator: " ").first {
            return String(first)
        }
        return entity.name
    }

    private static func ownerName(in text: String) -> String? {
        guard let phone = text.range(of: "iphone", options: .caseInsensitive) else { return nil }
        var before = String(text[..<phone.lowerBound]).trimmingCharacters(in: .whitespaces)
        for possessive in ["'s", "’s", "s'", "s’"] where before.lowercased().hasSuffix(possessive) {
            before = String(before.dropLast(possessive.count))
        }
        before = before.trimmingCharacters(in: CharacterSet.whitespaces.union(.punctuationCharacters))
        if !before.isEmpty { return before }
        let after = text[phone.upperBound...]
        if let open = after.firstIndex(of: "("), let close = after.lastIndex(of: ")"), open < close {
            let inside = after[after.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            if !inside.isEmpty { return inside }
        }
        return nil
    }

    static func isHome(_ entity: HubEntity) -> Bool {
        FamilyPlaces.shared.isHome(entity, name: personName(entity))
    }

    /// Dogs wearing a Fi collar, from the community TryFi connector.
    static func pets(_ hub: HubStore) -> [HubEntity] {
        hub.list(platform: "tryfi", domain: "device_tracker")
    }

    /// A pet's sensor whose id contains one of the words, such as "battery".
    static func petSensor(_ hub: HubStore, pet: HubEntity, matching words: [String]) -> HubEntity? {
        let sensors = hub.siblings(of: pet).filter { $0.domain == "sensor" }
        for word in words {
            if let match = sensors.first(where: { $0.entityId.contains(word) }) { return match }
        }
        return nil
    }

    /// "Benji Tracker" reads as "Benji".
    static func petName(_ pet: HubEntity) -> String {
        let name = pet.name
        if name.hasSuffix(" Tracker") { return String(name.dropLast(" Tracker".count)) }
        return name
    }

    /// For people: "Home", a hub place, or the street address. For pets:
    /// home or away as the collar reports it.
    static func whereabouts(_ entity: HubEntity, isPet: Bool = false) -> String {
        if !isPet { return FamilyPlaces.shared.whereabouts(entity, name: personName(entity)) }
        switch entity.state {
        case "home": return "Home"
        case "not_home": return "Away"
        case "unavailable", "unknown": return "Unknown"
        default: return entity.state
        }
    }
}
