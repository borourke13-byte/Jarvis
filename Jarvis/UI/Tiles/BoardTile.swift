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
                // The full title when it fits, otherwise the short one
                // ("Lights" for "Lights and switches").
                ViewThatFits(in: .horizontal) {
                    Text(area.title).fixedSize()
                    Text(area.shortTitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.heading)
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
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                // The Security tile's lock glows past its edge; the tile's own
                // rounded clip below still keeps it inside the tile. The
                // House picture also runs to the tile's edges.
                .clipped(if: area != .security && area != .house)
        }
        .padding(18)
        // Exactly the space the board gives it: content that doesn't fit is
        // cut off rather than pushing into the next tile. minWidth 0 keeps a
        // wide child from making the whole tile wider than its cell.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack(alignment: .topTrailing) {
                TileSurface()
                if area == .weather, let weather = hub.weatherEntity {
                    WeatherBackdrop(condition: hub.weatherCondition ?? weather.state)
                }
                if area == .security {
                    SecurityWash()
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
        case .house: EmptyView()  // not on the board
        case .climate: ClimateTile()
        case .security: SecurityTile()
        case .lights: LightsTile()
        case .weather: WeatherTile()
        case .cameras: CamerasTile()
        case .media: MediaTile()
        case .sprinklers: SprinklersTile()
        case .calendar: CalendarTile()
        case .cars: GarageTile()
        case .family: FamilyTile()
        case .appliances: AppliancesTile()
        case .pets: PetsTile()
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
            return MediaText.players(hub).contains { $0.state == "playing" } ? Theme.accent : nil
        case .lights:
            return Lighting.all(hub).contains { $0.state == "on" } ? Theme.warm : nil
        case .security:
            let google = GoogleAlarm.shared
            if google.hasStatus { return google.armState == .alarm || google.armState == .preAlarm ? Theme.alert : nil }
            if !google.openSensors.isEmpty { return Theme.warm }
            return hub.list("alarm_control_panel").first?.state == "triggered" ? Theme.alert : nil
        case .cars:
            return Garage.glow(hub)
        case .pets:
            if !Pets.haloAlerts(hub).isEmpty { return Theme.alert }
            guard let robot = Pets.litterRobot(hub) else { return nil }
            return Pets.robotNeedsAttention(hub, robot) ? Theme.alert : nil
        case .appliances:
            return Appliances.glow(hub)
        default:
            return nil
        }
    }

    static func text(_ area: Area, _ hub: HubStore) -> String? {
        switch area {
        case .house: return nil  // not on the board
        case .climate:
            guard let thermostat = hub.list("climate").first else { return nil }
            switch thermostat["hvac_action"]?.string {
            case "heating": return "Heating"
            case "cooling": return "Cooling"
            default: return nil
            }
        case .media:
            let players = MediaText.players(hub)
            if players.contains(where: { $0.state == "playing" }) { return "Playing" }
            let on = players.filter { MediaText.isActive($0) }.count
            return on == 0 ? nil : "\(on) on"
        case .appliances:
            return Appliances.status(hub)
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
                // Buttons shrink on a narrow tile so the dial and both buttons fit.
                // The row is button, spacing, dial, spacing, button (24 pt of spacing in all).
                let buttonSize: CGFloat = max(30, min(44 * min(size.scale, 1.3), (space.size.width - 72 - 24) / 2))
                let textRoom: CGFloat = details && size.width < 2 ? 46 : 0
                // Side by side with the details, the dial group takes at most
                // about 55% of the width so the words beside it fit.
                let beside = size.width >= 2 && size.height == 1
                let rowWidth = beside ? space.size.width * 0.55 : space.size.width
                let dial = max(56, min(space.size.height - textRoom, rowWidth - buttonSize * 2 - 24, 300))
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
                    .frame(maxWidth: beside ? dial + buttonSize * 2 + 24 : .infinity)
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
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            HStack(spacing: 10) {
                if !ClimateText.target(thermostat).isEmpty {
                    Text(ClimateText.target(thermostat))
                }
                if let humidity = thermostat["current_humidity"]?.double {
                    Label("\(Int(humidity))%", systemImage: "humidity")
                }
                if let preset = thermostat["preset_mode"]?.string, !preset.isEmpty, preset != "none" {
                    Text(Climate.presetName(preset))
                }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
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
        // The set point inside the ring.
        VStack(spacing: 2) {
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
                    Text(formatTemperature(target))
                        .font(.system(size: side * 0.32, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, side * 0.14)
                        .frame(width: space.size.width, height: space.size.height)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .padding(5)
            // No indoor temperature under the ring (Brian, 2026-12-02).
        }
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
    @State private var tapCount = 0

    var body: some View {
        Button { tapCount += 1; action() } label: {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .frame(width: size, height: size)
                .foregroundStyle(Theme.text)
                .jarvisGlass(Circle(), tint: filled ? Theme.warm.opacity(0.6) : nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .sensoryFeedback(.increase, trigger: tapCount)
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
        let google = GoogleAlarm.shared
        if (hub.alarmMirror.map { !$0.isOffline } ?? false) || (google.isAvailable && !google.sensors.isEmpty) {
            SecuritySummaryTile()
        } else if google.hasStatus {
            HStack(spacing: size.isExpanded ? 14 : 8) {
                Image(systemName: google.symbol)
                    .font(.system(size: (size.isExpanded ? 44 : 32) * size.scale))
                    .foregroundStyle(google.stateColor)
                Text(google.stateText)
                    .font(.system(size: 20 * size.scale, weight: .semibold))
                    .foregroundStyle(google.armState == .disarmed ? Theme.text : google.stateColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        } else if google.link == .needsReconnect {
            QuietTile(text: "Reconnect Google Home in Settings")
        } else if google.isAvailable, hub.list("alarm_control_panel").isEmpty, !google.sensors.isEmpty {
            GoogleSensorsTile()
        } else if google.isAvailable, hub.list("alarm_control_panel").isEmpty {
            QuietTile(text: google.tileHint)
        } else if let alarm = hub.list("alarm_control_panel").first {
            HStack(spacing: size.isExpanded ? 14 : 8) {
                Image(systemName: alarm.state.hasPrefix("armed") ? "lock.shield.fill" : "shield")
                    .font(.system(size: (size.isExpanded ? 44 : 32) * size.scale))
                    .foregroundStyle(alarm.state.hasPrefix("armed") ? Theme.good : Theme.secondary)
                Text(AlarmText.state(alarm.state))
                    .font(.system(size: 20 * size.scale, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        } else {
            QuietTile(text: "Alarm not connected yet")
        }
    }
}

/// The board's Security tile ("Shield"): a glowing shield in the alarm's
/// colour with one dot per door, window and motion sensor around it (green
/// closed or clear, orange open or motion), and beside it the alarm state and
/// what's open. Status only, no buttons.
struct SecuritySummaryTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size
    private var google: GoogleAlarm { GoogleAlarm.shared }

    static let closedGreen = Color(hex: 0x6FD3A0)
    static let openOrange = Color(hex: 0xF7A25B)
    static let disarmedBlue = Color(hex: 0x5BB8F5)

    /// The alarm word and its colour: from the hub's "Alarm armed" switch,
    /// else Google Home, else nothing.
    private var status: (text: String, color: Color)? {
        if google.hasStatus, google.armState == .alarm || google.armState == .preAlarm {
            return (google.stateText, Theme.alert)
        }
        if let mirror = hub.alarmMirror, !mirror.isOffline {
            return mirror.state == "on" ? ("Armed", Self.closedGreen) : ("Disarmed", Self.disarmedBlue)
        }
        if google.hasStatus {
            switch google.armState {
            case .disarmed: return ("Disarmed", Self.disarmedBlue)
            case .armed: return (google.stateText, Self.closedGreen)
            default: return (google.stateText, google.stateColor)
            }
        }
        return nil
    }

    /// The status colour on its own, for the tile's background wash.
    @MainActor static func statusColor(hub: HubStore) -> Color {
        let google = GoogleAlarm.shared
        if google.hasStatus, google.armState == .alarm || google.armState == .preAlarm { return Theme.alert }
        if let mirror = hub.alarmMirror, !mirror.isOffline { return mirror.state == "on" ? closedGreen : disarmedBlue }
        if google.hasStatus { return google.armState == .disarmed ? disarmedBlue : (google.armState == .armed ? closedGreen : google.stateColor) }
        return Theme.secondary
    }

    /// "Patio Door open · Motion in Basement", or nil when all is quiet.
    private var openSummary: String? {
        var parts: [String] = []
        for (kind, plural) in [(GoogleAlarm.Sensor.Kind.door, "doors"), (.window, "windows")] {
            let open = google.sensors.filter { $0.kind == kind && $0.active == true }
            if open.count == 1 { parts.append("\(open[0].name) open") }
            if open.count > 1 { parts.append("\(open.count) \(plural) open") }
        }
        let moving = google.motionSensors
        if moving.count == 1 {
            var place = moving[0].name
            for suffix in [" Motion Sensor", " Motion", " Sensor"] where place.hasSuffix(suffix) && place.count > suffix.count {
                place = String(place.dropLast(suffix.count))
            }
            parts.append("Motion in \(place)")
        } else if moving.count > 1 {
            parts.append("Motion in \(moving.count) places")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        let color = status?.color ?? Theme.secondary
        let k = size.scale
        GeometryReader { geo in
            // A 1x1 tile on iPhone is about 120 points across; there the
            // lock and the word shrink so the bars still fit underneath.
            let compact = geo.size.width < 250
            let side = compact ? min(46 * k, geo.size.height * 0.42) : min(64 * k, geo.size.height * 0.5)
            VStack(alignment: .leading, spacing: (compact ? 8 : 12) * k) {
                HStack(alignment: .center, spacing: (compact ? 10 : 14) * k) {
                    LockBadge(color: color, side: side)
                    VStack(alignment: .leading, spacing: 2 * k) {
                        Text(status?.text ?? "Alarm")
                            .font(.system(size: (compact ? 22 : 30) * k, weight: .bold))
                            .foregroundStyle(color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        summary
                            .font(.system(size: (compact ? 11 : 12) * k, weight: .medium))
                            .lineLimit(compact ? 3 : 2)
                            .minimumScaleFactor(0.8)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                bottomRow
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    /// Grey when all is quiet, orange naming what's open or moving.
    @ViewBuilder private var summary: some View {
        if !google.isAvailable {
            EmptyView()
        } else if let open = openSummary {
            Text(open).foregroundStyle(Self.openOrange)
        } else if !google.sensors.isEmpty {
            Text("All doors and windows closed").foregroundStyle(Theme.secondary)
        }
    }

    /// The sensor bars, or a line saying why there are none.
    @ViewBuilder private var bottomRow: some View {
        if !google.isAvailable {
            note("Door and window sensors show on the iPhone", color: Theme.secondary)
        } else if google.sensors.isEmpty && google.link == .notConnected {
            note("Google Home signed out · Connect in Settings", color: Self.openOrange)
        } else if google.sensors.isEmpty && google.link == .needsReconnect {
            note("Reconnect Google Home in Settings", color: Self.openOrange)
        } else if google.sensors.isEmpty {
            note("No sensors shared yet", color: Theme.secondary)
        } else {
            SensorBars(sensors: google.sensors, scale: size.scale)
        }
    }

    private func note(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 12 * size.scale, weight: .medium))
            .foregroundStyle(color)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A soft blurred circle of the alarm's colour behind the Security tile's
/// top-left corner, under the lock.
private struct SecurityWash: View {
    @Environment(HubStore.self) private var hub
    var body: some View {
        GeometryReader { _ in
            Circle()
                .fill(SecuritySummaryTile.statusColor(hub: hub))
                .frame(width: 180, height: 180)
                .blur(radius: 45)
                .opacity(0.25)
                .offset(x: -40, y: 0)
        }
        .allowsHitTesting(false)
    }
}

private extension View {
    @ViewBuilder func clipped(if condition: Bool) -> some View {
        if condition { clipped() } else { self }
    }
}

/// Option D's lock: a rounded square with a faint fill, an inset outline and
/// a glow in the status colour, slowly breathing.
private struct LockBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let color: Color
    let side: CGFloat
    @State private var bright = false

    var body: some View {
        let k = side / 64
        ZStack {
            RoundedRectangle(cornerRadius: 20 * k, style: .continuous)
                .fill(Color.white.opacity(0.05))
            RoundedRectangle(cornerRadius: 20 * k, style: .continuous)
                .strokeBorder(color.opacity(0.9), lineWidth: 1)
            Image(systemName: "lock.fill")
                .font(.system(size: 32 * k, weight: .regular))
                .foregroundStyle(color)
        }
        .frame(width: side, height: side)
        .shadow(color: color.opacity(0.55), radius: 24 * k)
        .opacity(reduceMotion ? 1 : (bright ? 1 : 0.55))
        .animation(reduceMotion ? nil : .easeInOut(duration: 3).repeatForever(autoreverses: true), value: bright)
        .onAppear { bright = true }
        .accessibilityHidden(true)
    }
}

/// Three groups of small bars, one bar per sensor, each group as wide as its
/// share of the sensors: doors, windows, motion.
private struct SensorBars: View {
    let sensors: [GoogleAlarm.Sensor]
    let scale: CGFloat

    private var groups: [(name: String, icon: String, items: [GoogleAlarm.Sensor])] {
        [("Doors", "door.left.hand.closed", sensors.filter { $0.kind == .door }),
         ("Windows", "window.vertical.closed", sensors.filter { $0.kind == .window }),
         ("Motion", "figure.walk", sensors.filter { $0.kind == .motion })]
            .filter { !$0.items.isEmpty }
    }

    var body: some View {
        let groups = groups
        let total = max(groups.reduce(0) { $0 + $1.items.count }, 1)
        GeometryReader { geo in
            let gap = 10 * scale
            let usable = geo.size.width - gap * CGFloat(max(groups.count - 1, 0))
            // Every group gets room for its caption; the rest is shared out
            // by how many sensors each has.
            let floor = min(34 * scale, usable / CGFloat(max(groups.count, 1)))
            let spare = max(usable - floor * CGFloat(groups.count), 0)
            let showIcons = geo.size.width >= 250
            HStack(alignment: .top, spacing: gap) {
                ForEach(groups, id: \.name) { group in
                    VStack(alignment: .leading, spacing: 5 * scale) {
                        HStack(spacing: 3 * scale) {
                            ForEach(group.items) { sensor in
                                let color = sensor.active == true ? SecuritySummaryTile.openOrange
                                    : (sensor.active == false ? SecuritySummaryTile.closedGreen : Theme.secondary)
                                RoundedRectangle(cornerRadius: 4 * scale, style: .continuous)
                                    .fill(color)
                                    .frame(height: 14 * scale)
                                    .frame(maxWidth: .infinity)
                                    .shadow(color: color.opacity(sensor.active == true ? 0.6 : 0.35), radius: 4 * scale)
                            }
                        }
                        HStack(spacing: 3 * scale) {
                            if showIcons { Image(systemName: group.icon) }
                            Text(group.name)
                        }
                        .font(.system(size: 10 * scale, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    }
                    .frame(width: floor + spare * CGFloat(group.items.count) / CGFloat(total), alignment: .leading)
                }
            }
        }
        .frame(height: (14 + 5 + 14) * scale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(groups.map { g in
            let open = g.items.filter { $0.active == true }.count
            return "\(g.name): \(open == 0 ? "all clear" : "\(open) open")"
        }.joined(separator: ", "))
    }
}

/// The alarm's armed state as copied into the hub by Google Home
/// automations (every device, home or away). Status only, no buttons.
struct MirrorAlarmTile: View {
    @Environment(\.tileSize) private var size
    let entity: HubEntity
    private var google: GoogleAlarm { GoogleAlarm.shared }

    var body: some View {
        let armed = entity.state == "on"
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: size.isExpanded ? 14 : 8) {
                Image(systemName: armed ? "lock.shield.fill" : "shield")
                    .font(.system(size: (size.isExpanded ? 44 : 32) * size.scale))
                    .foregroundStyle(armed ? Theme.good : Theme.secondary)
                Text(armed ? "Armed" : "Disarmed")
                    .font(.system(size: 20 * size.scale, weight: .semibold))
                    .foregroundStyle(armed ? Theme.good : Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            if google.isAvailable, let summary = google.sensorSummary {
                Label(summary, systemImage: google.openSensors.isEmpty ? "door.left.hand.closed" : "door.left.hand.open")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(google.openSensors.isEmpty ? Theme.secondary : Theme.warm)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if size.isExpanded, let changed = entity.lastChanged {
                Spacer(minLength: 0)
                Text("Since \(changed.relativeText), via Google Home")
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// The AT&T door, window and motion sensors as Google reports them
/// (iPhone and iPad), when Google doesn't share the alarm panel itself.
struct GoogleSensorsTile: View {
    @Environment(\.tileSize) private var size
    private var google: GoogleAlarm { GoogleAlarm.shared }

    var body: some View {
        let open = google.openSensors
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: size.isExpanded ? 12 : 8) {
                Image(systemName: open.isEmpty ? "door.left.hand.closed" : "door.left.hand.open")
                    .font(.system(size: (size.isExpanded ? 36 : 26) * size.scale))
                    .foregroundStyle(open.isEmpty ? Theme.good : Theme.warm)
                Text(google.sensorSummary ?? "")
                    .font(.system(size: 18 * size.scale, weight: .semibold))
                    .foregroundStyle(open.isEmpty ? Theme.good : Theme.warm)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
            }
            if let motion = google.motionSummary {
                Label(motion, systemImage: "figure.walk.motion")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.warm)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else if size.isExpanded {
                Label("No motion", systemImage: "figure.stand")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
            }
            if size.isExpanded {
                Spacer(minLength: 0)
                Text("Doors and windows via Google Home")
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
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
            VStack(alignment: .leading, spacing: 8) {
                Text("\(lights.filter { $0.state == "on" }.count) on")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                // Every light always shows (Brian, 2026-12-27): two across per
                // tile cell, more across only if rows would get under 24 pt;
                // buttons shrink to fit, never taller than 72.
                GeometryReader { space in
                    let count = lights.count
                    let columns: Int = {
                        var columns = max(1, min(count, max(2, size.width * 2)))
                        while columns < count {
                            let rows = CGFloat((count + columns - 1) / columns)
                            if rows * 24 + (rows - 1) * 6 <= space.size.height { break }
                            columns += 1
                        }
                        return columns
                    }()
                    let rows = (count + columns - 1) / columns
                    let height = max(20, min(72, (space.size.height - CGFloat(rows - 1) * 6) / CGFloat(rows)))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
                        ForEach(lights) { light in
                            LightButton(entity: light, height: height)
                        }
                    }
                }
            }
        }
    }
}

struct LightButton: View {
    @Environment(HubStore.self) private var hub
    let entity: HubEntity
    var height: CGFloat = 60

    var body: some View {
        let on = entity.state == "on"
        Button {
            Task { await hub.call(entity.domain, "toggle", entity: entity.entityId) }
        } label: {
            Group {
                if height < 44 {
                    // Short rows: icon beside the name.
                    HStack(spacing: 4) {
                        Image(systemName: Lighting.symbol(hub, entity))
                            .font(.system(size: 12))
                        Text(Lighting.shortName(hub, entity))
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                } else {
                    VStack(spacing: 3) {
                        Image(systemName: Lighting.symbol(hub, entity))
                            .font(.system(size: max(14, min(22, height * 0.32))))
                        Text(Lighting.shortName(hub, entity))
                            .font(.system(size: max(10, min(13, height * 0.2)), weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .background(on ? Theme.warm.opacity(0.25) : Theme.raised,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .foregroundStyle(on ? Theme.warm : Theme.secondary)
        }
        .buttonStyle(.plain)
        .disabled(entity.isOffline)
        .accessibilityLabel("\(entity.name), \(on ? "on" : "off")")
    }
}

// MARK: Weather

struct WeatherTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        if let weather = hub.weatherEntity {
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
            QuietTile(text: "No weather on the hub")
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
            let condition = hub.weatherCondition ?? weather.state
            return HStack(spacing: 14) {
                Image(systemName: WeatherText.symbol(condition))
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 40 * size.scale))
                VStack(alignment: .leading, spacing: 2) {
                    Text(formatTemperature(weather["temperature"]?.double))
                        .font(.system(size: 34 * size.scale, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.text)
                    Text(WeatherText.condition(condition))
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

@MainActor
enum WeatherText {
    /// In Brian's words (2026-12-31): Foggy, Heavy Rain, Flurries.
    static func condition(_ state: String) -> String {
        switch state {
        case "clear-night": return "Clear"
        case "partlycloudy": return "Partly Cloudy"
        case "mostlycloudy": return "Mostly Cloudy"
        case "fog": return "Foggy"
        case "pouring": return "Heavy Rain"
        case "flurries": return "Flurries"
        case "lightning", "lightning-rainy": return "Thunderstorms"
        // Smoke, haze, heat and such: the station says which.
        case "exceptional": return StationReport.shared.currentWords ?? "Unusual Weather"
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
        case "cloudy", "mostlycloudy": return "cloud.fill"
        case "rainy": return "cloud.rain.fill"
        case "pouring": return "cloud.heavyrain.fill"
        case "lightning", "lightning-rainy": return "cloud.bolt.rain.fill"
        case "snowy", "flurries": return "cloud.snow.fill"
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
        let cameras = hub.cameras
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
                            CameraPicture(entity: camera, refreshSeconds: 60, fill: true)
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
        let players = MediaText.players(hub)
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
            // Its own name, so it doesn't read as one of the TVs below.
            Label(MediaText.name(entity, hub), systemImage: "hifispeaker.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(playing ? Theme.accent : Theme.secondary)
            HStack(alignment: .bottom, spacing: 10) {
            if playing { EqualizerBars(playing: true) }
            VStack(alignment: .leading, spacing: 2) {
                Text(entity.isOffline ? "Unreachable" : (entity["media_title"]?.string ?? "Nothing playing"))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(playing ? (entity["media_artist"]?.string ?? "") : (entity.state == "paused" ? "Paused" : "Idle"))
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
                Text(MediaText.name(entity, hub))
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
        .accessibilityLabel("\(MediaText.name(entity, hub)), \(isOn ? "on" : "off")")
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
    /// TVs and speakers, each once. The hub reaches some TVs through two
    /// connectors (LG's own and Google Cast), which gives two entries with the
    /// same name; keep the one that's reachable, preferring LG's connector
    /// because it can switch inputs and power.
    @MainActor
    static func players(_ hub: HubStore) -> [HubEntity] {
        func rank(_ entity: HubEntity) -> Int {
            var score = entity.isOffline ? 0 : 10
            switch hub.platforms[entity.entityId] {
            case "webostv", "sonos": score += 3
            case "androidtv_remote", "samsungtv", "smartthings": score += 2
            case "cast": score += 1
            default: break
            }
            return score
        }
        // One entry per TV even when the hub sees it through two connectors
        // (the basement LG via webOS and Google Cast, Brian 2026-12-27): names
        // are compared by letters and digits only, so dashes and spaces that
        // differ between connectors don't split them.
        let groups = Dictionary(grouping: hub.list("media_player")) {
            String($0.name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        }
        // A Google Cast copy of a TV another connector already lists, with a
        // different name ("Smart TV Pro" is the basement TCL, Brian 2026-12-27),
        // is left out when the registry gives both the same maker and model.
        let otherModels = Set(hub.list("media_player").compactMap { entity -> String? in
            guard hub.platforms[entity.entityId] != "cast", let device = hub.deviceIds[entity.entityId] else { return nil }
            return hub.deviceMakeModel[device]
        })
        return groups.values
            .compactMap { $0.max { rank($0) < rank($1) } }
            .filter { player in
                guard hub.platforms[player.entityId] == "cast", let device = hub.deviceIds[player.entityId],
                      let model = hub.deviceMakeModel[device] else { return true }
                return !otherModels.contains(model)
            }
            .sorted { name($0, hub).localizedCaseInsensitiveCompare(name($1, hub)) == .orderedAscending }
    }

    /// The name shown for a TV or speaker. Brian asked (2026-12-11) for the
    /// Sonos, which the hub calls "Living Room", to read "Sonos".
    @MainActor
    static func name(_ entity: HubEntity, _ hub: HubStore) -> String {
        if hub.platforms[entity.entityId] == "sonos" || entity.entityId.contains("sonos") { return "Sonos" }
        return entity.name
    }

    @MainActor
    static func isSpeaker(_ entity: HubEntity, _ hub: HubStore) -> Bool {
        hub.platforms[entity.entityId] == "sonos" || entity.name.lowercased().contains("sonos")
            || entity.entityId.contains("sonos") || entity["device_class"]?.string == "speaker"
    }

    /// The hub can switch it on or off (TURN_ON 128 / TURN_OFF 256). The
    /// Sonos can't: it never reports "off", only idle, paused or playing.
    static func canPower(_ player: HubEntity) -> Bool {
        (Int(player["supported_features"]?.double ?? 0) & (128 | 256)) != 0
    }

    /// Counts as "on": a TV that isn't off, or a speaker that's playing
    /// (Brian, 2026-12-27: the paused Sonos read as always on).
    static func isActive(_ player: HubEntity) -> Bool {
        if player.isOffline { return false }
        if !canPower(player) { return player.state == "playing" }
        return player.state != "off" && player.state != "standby"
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
            QuietTile(text: "Calendar is paused on the hub. It usually comes back on its own.")
        } else if !hub.calendarLoaded {
            QuietTile(text: "Loading the calendar…")
        } else {
            CalendarMonthTile(events: hub.upcomingEvents)
        }
    }
}

/// Calendar option A (picked by Brian 2026-12-01): this month as a grid with
/// a dot under each day that has events. Tapping a day picks it; a bigger
/// tile lists the picked day's events beside or under the grid.
struct CalendarMonthTile: View {
    @Environment(\.tileSize) private var size
    let events: [CalendarEvent]
    @State private var selected = Calendar.current.startOfDay(for: Date())

    var body: some View {
        let calendar = Calendar.current
        let items = events.filter { calendar.isDate($0.start, inSameDayAs: selected) }
        let showList = size.isExpanded
        let layout = size.width >= 3 || (size.width >= 2 && size.height == 1)
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 14))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(selected.formatted(.dateTime.month(.wide)))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.heading)
                Spacer()
                // "Today · 2 events", or "Dec 3 · 1 event" for another day.
                // A one-cell tile drops the word "events" to stay on one line.
                let day = calendar.isDateInToday(selected) ? "Today" : selected.formatted(.dateTime.month(.abbreviated).day())
                let count = size.isExpanded ? (items.count == 1 ? "1 event" : "\(items.count) events") : "\(items.count)"
                Text("\(day) · \(count)")
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
            layout {
                // One row of the board leaves room for only small day cells.
                MonthDots(selected: $selected, events: events,
                          cellHeight: size.height == 1 ? 13 : (size.height >= 3 && !showList ? 46 : 30))
                    .frame(maxWidth: size.width >= 3 ? 340 : .infinity)
                if showList {
                    DayEventList(day: selected, events: items, compact: true)
                }
            }
        }
    }
}

/// A month grid in the Glow style: rounded day cells, the picked day filled
/// in blue, today tinted, a dot per event under the number.
struct MonthDots: View {
    @Binding var selected: Date
    let events: [CalendarEvent]
    var cellHeight: CGFloat = 34

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let month = calendar.dateInterval(of: .month, for: selected) ?? DateInterval(start: today, duration: 0)
        let count = calendar.range(of: .day, in: .month, for: month.start)?.count ?? 30
        let lead = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
        let days: [Date?] = Array(repeating: nil, count: lead)
            + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: month.start) }
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let ordered = Array(symbols[(calendar.firstWeekday - 1)...] + symbols[..<(calendar.firstWeekday - 1)])
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
        LazyVGrid(columns: columns, spacing: cellHeight < 20 ? 0 : 2) {
            ForEach(Array(ordered.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.system(size: cellHeight < 20 ? 8 : 10, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x5E7186))
            }
            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                if let day {
                    let isSelected = calendar.isDate(day, inSameDayAs: selected)
                    let isToday = calendar.isDate(day, inSameDayAs: today)
                    let count = events.filter { calendar.isDate($0.start, inSameDayAs: day) }.count
                    Button {
                        selected = day
                    } label: {
                        VStack(spacing: 3) {
                            Text(day.formatted(.dateTime.day()))
                                .font(.system(size: cellHeight > 40 ? 16 : (cellHeight < 20 ? 10 : 13),
                                              weight: cellHeight < 20 && count > 0 ? .bold : .semibold))
                                // Too small for dots: days with events are blue instead.
                                .foregroundStyle(isSelected ? Theme.ground
                                                 : (cellHeight < 20 && count > 0 ? Theme.accent
                                                    : (day < today ? Color(hex: 0x5E7186) : Theme.text)))
                            if cellHeight >= 20 {
                            HStack(spacing: 2) {
                                ForEach(0..<min(count, 3), id: \.self) { _ in
                                    Circle()
                                        .fill(isSelected ? Theme.ground : Theme.accent)
                                        .frame(width: 5, height: 5)
                                }
                            }
                            .frame(height: 5)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: cellHeight)
                        .background(isSelected ? Theme.accent : (isToday ? Theme.accent.opacity(0.16) : Color.clear),
                                    in: RoundedRectangle(cornerRadius: cellHeight < 20 ? 5 : 12, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide).month(.wide).day())), \(count) events")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                } else {
                    Color.clear.frame(height: cellHeight)
                }
            }
        }
    }
}

/// The events of one day as rows with a colored bar, or "Nothing planned".
struct DayEventList: View {
    let day: Date
    let events: [CalendarEvent]
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            if !compact {
                Text(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
            }
            if events.isEmpty {
                Text(day > (Calendar.current.date(byAdding: .day, value: 41, to: Calendar.current.startOfDay(for: Date())) ?? Date())
                     ? "Jarvis reads six weeks ahead" : "Nothing planned")
                    .font(compact ? .caption : .subheadline)
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, minHeight: compact ? 34 : 52)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
            ForEach(events) { event in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Theme.accent)
                        .frame(width: 4)
                        .shadow(color: Theme.accent, radius: 5)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.summary)
                            .font(.system(size: compact ? 12 : 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(compact ? 1 : 2)
                        Text(event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened)
                             + (event.end.map { " – " + $0.formatted(date: .omitted, time: .shortened) } ?? ""))
                            .font(.system(size: compact ? 10 : 12))
                            .foregroundStyle(Theme.secondary)
                        if !compact, let location = event.location, !location.isEmpty {
                            Label(location, systemImage: "mappin").font(.caption).foregroundStyle(Theme.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, compact ? 5 : 8)
                .padding(.horizontal, compact ? 8 : 12)
                .frame(minHeight: compact ? 0 : 52)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .fixedSize(horizontal: false, vertical: true)
            }
        }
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
            let mapBeside = size.width >= 3
            let layout = mapBeside
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            // Rows the list has room for, and whether each row has room for a
            // second line (how long ago, phone or collar battery).
            let listRows = showMap && !mapBeside ? max(1, size.height - 1) : size.height
            // Detailed rows take more room, so they're used only when everyone fits.
            let total = people.count + pets.count
            let detailed = size.isExpanded && listRows * 3 >= total
            layout {
                if showMap {
                    FamilyMiniMap(people: people, pets: pets, located: located)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .frame(minHeight: 120)
                }
                VStack(alignment: .leading, spacing: 0) {
                    let all = people.map { ($0, false) } + pets.map { ($0, true) }
                    let fits = detailed ? listRows * 3 : listRows * 4
                    // When not everyone fits, the last row says how many more.
                    let room = all.count > fits ? max(1, fits - 1) : fits
                    ForEach(all.prefix(max(1, room)), id: \.0.entityId) { entry in
                        FamilyRow(entity: entry.0, isPet: entry.1, detailed: detailed)
                            // Rows share the height evenly.
                            .frame(maxHeight: size.isExpanded ? .infinity : nil, alignment: .center)
                        if size.isExpanded && entry.0.entityId != all.prefix(max(1, room)).last?.0.entityId {
                            Divider().overlay(Theme.edge)
                        }
                    }
                    if all.count > room {
                        Text("+\(all.count - room) more · tap to see all")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                            .padding(.top, 4)
                    }
                }
                .frame(maxWidth: mapBeside && showMap ? 340 : .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }
}

/// A small map of where everyone is, for a big Family tile.
struct FamilyMiniMap: View {
    let people: [HubEntity]
    let pets: [HubEntity]
    let located: [HubEntity]
    @State private var cameraTick = 0

    var body: some View {
        GeometryReader { geo in
        MapReader { proxy in
        let groups = FamilyScreen.groups(located)
        Map(initialPosition: .region(FamilyList.mapRegion(located)), interactionModes: []) {
            // Same as the Family screen: a bubble for two or more at one
            // place (all their names in it), a single face for someone alone.
            ForEach(groups) { group in
                let placement = cameraTick >= 0 ? FamilyMarker.placement(group, among: groups, proxy: proxy, mapSize: geo.size, compact: true) : .init()
                Annotation("", coordinate: group.coordinate, anchor: FamilyMarker.anchor(group, placement)) {
                    FamilyMarker(group: group, pets: pets, place: "", focused: nil, placement: placement, compact: true)
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .onMapCameraChange(frequency: .onEnd) { _ in cameraTick += 1 }
        }
        }
        // Fits everyone again whenever someone moves.
        .id(located.map { "\($0["latitude"]?.double ?? 0),\($0["longitude"]?.double ?? 0)" }.joined())
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .allowsHitTesting(false)
    }
}

struct FamilyRow: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size
    let entity: HubEntity
    let isPet: Bool
    var detailed = false

    var body: some View {
        let home = isPet ? entity.state == "home" : FamilyList.isHome(entity)
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(home ? Theme.good.opacity(0.2) : Color.white.opacity(0.06))
                Image(systemName: isPet ? "pawprint.fill" : "person.fill")
                    .font(.system(size: detailed ? 13 : 10))
                    .foregroundStyle(home ? Theme.good : Theme.secondary)
            }
            .frame(width: detailed ? 30 : 20, height: detailed ? 30 : 20)
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(isPet ? FamilyList.petName(entity) : FamilyList.personName(entity))
                        .font(.system(size: detailed ? 15 : 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 6)
                    Text(FamilyList.whereabouts(entity, isPet: isPet))
                        .font(.system(size: detailed ? 13 : 11))
                        .foregroundStyle(home ? Theme.good : Theme.secondary)
                        .lineLimit(1)
                }
                if detailed {
                    HStack(spacing: 10) {
                        if let since = entity.lastChanged {
                            Text("since \(since.relativeText)")
                        }
                        Spacer(minLength: 4)
                        if let battery = battery {
                            Label("\(battery)%", systemImage: batterySymbol(battery))
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(Theme.secondary.opacity(0.85))
                    .lineLimit(1)
                }
            }
        }
    }

    /// The phone's battery from the hub's Apple connection, or the dog's
    /// collar battery from Fi.
    private var battery: Int? {
        if isPet {
            return FamilyList.petSensor(hub, pet: entity, matching: ["battery"]).flatMap { Double($0.state) }.map { Int($0.rounded()) }
        }
        return (entity["battery_level"]?.double ?? entity["battery"]?.double).map { Int($0.rounded()) }
    }

    private func batterySymbol(_ level: Int) -> String {
        switch level {
        case ..<15: return "battery.0percent"
        case ..<40: return "battery.25percent"
        case ..<65: return "battery.50percent"
        case ..<90: return "battery.75percent"
        default: return "battery.100percent"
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
            // Brian's work phone (the hub's "COU-iPhone"), left out at his request 2026-12-11.
            .filter { rawPersonName($0).caseInsensitiveCompare("COU") != .orderedSame }
        if !phones.isEmpty { return phones.sorted { personName($0) < personName($1) } }
        return hub.list("person")
    }

    /// The person's name, not the phone's: "Brian's iPhone 17 Pro" and
    /// "iPhone (Gillian)" both read as the person's first name.
    static func personName(_ entity: HubEntity) -> String {
        rawPersonName(entity)
    }

    private static func rawPersonName(_ entity: HubEntity) -> String {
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
        !isStale(entity) && FamilyPlaces.shared.isHome(entity, name: personName(entity))
    }

    /// The hub's iCloud connection normally refreshes a phone every few
    /// minutes. A phone it hasn't refreshed in over an hour may have moved,
    /// so its place is shown as "last seen" (Gillian, 2026-12-03: shown at
    /// her house 18 hours after she left).
    static let staleAfter: TimeInterval = 60 * 60

    static func isStale(_ entity: HubEntity) -> Bool {
        guard let updated = entity.lastUpdated else { return false }
        return Date().timeIntervalSince(updated) > staleAfter
    }

    /// "3 h", "2 d": how long since the hub last heard from the phone.
    static func shortAge(_ date: Date) -> String {
        let minutes = max(0, Int(Date().timeIntervalSince(date) / 60))
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 48 * 60 { return "\(minutes / 60) h" }
        return "\(minutes / (24 * 60)) d"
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
        if !isPet {
            let place = FamilyPlaces.shared.whereabouts(entity, name: personName(entity))
            if isStale(entity), let updated = entity.lastUpdated, place != "Unknown" {
                return "\(place) · \(shortAge(updated)) ago"
            }
            return place
        }
        switch entity.state {
        case "home": return "Home"
        case "not_home": return "Away"
        case "unavailable", "unknown": return "Unknown"
        default: return entity.state
        }
    }
}
