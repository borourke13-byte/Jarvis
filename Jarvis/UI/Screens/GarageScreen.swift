import SwiftUI

/// The garage door, its camera and its keypad, as the hub reports them.
///
/// The door is any hub cover marked as a garage door, so it doesn't matter
/// which connector brings it in. The camera and keypad are found beside it:
/// on the door's own device, or made by a myQ connector.
@MainActor
enum Garage {
    static func doors(_ hub: HubStore) -> [HubEntity] {
        hub.list("cover").filter {
            $0["device_class"]?.string == "garage" && !hub.hiddenEntities.contains($0.entityId)
        }
    }

    /// Everything that belongs to the garage door system, without the doors.
    private static func parts(_ hub: HubStore) -> [HubEntity] {
        let doors = Self.doors(hub)
        let doorIds = Set(doors.map(\.entityId))
        let devices = Set(doors.compactMap { hub.deviceIds[$0.entityId] })
        return hub.entities.values.filter { entity in
            guard !doorIds.contains(entity.entityId), !hub.hiddenEntities.contains(entity.entityId) else { return false }
            if let device = hub.deviceIds[entity.entityId], devices.contains(device) { return true }
            return hub.platforms[entity.entityId]?.localizedCaseInsensitiveContains("myq") == true
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func cameras(_ hub: HubStore) -> [HubEntity] {
        parts(hub).filter { $0.domain == "camera" }
    }

    /// The keypad's readings: everything on a device with "keypad" in one of
    /// its names, except its video and its controls.
    static func keypadReadings(_ hub: HubStore) -> [HubEntity] {
        let parts = Self.parts(hub)
        let named = parts.filter {
            $0.name.localizedCaseInsensitiveContains("keypad") || $0.entityId.localizedCaseInsensitiveContains("keypad")
        }
        // A keypad reading can sit on the door's own device; that doesn't
        // make the door's other readings the keypad's.
        let doorDevices = Set(doors(hub).compactMap { hub.deviceIds[$0.entityId] })
        let devices = Set(named.compactMap { hub.deviceIds[$0.entityId] }).subtracting(doorDevices)
        let ids = Set(named.map(\.entityId))
        return parts.filter { entity in
            guard ["sensor", "binary_sensor", "event"].contains(entity.domain),
                  !inner.contains(where: { entity.entityId.hasSuffix($0) }) else { return false }
            return ids.contains(entity.entityId) || hub.deviceIds[entity.entityId].map(devices.contains) == true
        }
    }

    /// The connector's own workings (its video session), not news for the house.
    private static let inner = ["_session_state", "_session_problem", "_streaming", "_video_transport",
                                "_snapshot_time", "_battery_sample_time"]

    /// The control that asks the keypad for its battery and power now.
    static func keypadRefresh(_ hub: HubStore) -> HubEntity? {
        parts(hub).first { $0.domain == "button" && $0.entityId.contains("keypad") && $0.entityId.contains("battery") }
    }

    /// "Battery" rather than "Garage Keypad Battery".
    static func keypadLabel(_ entity: HubEntity) -> String {
        if entity.domain == "event" { return "Doorbell last pressed" }
        if entity.entityId.hasSuffix("_reported_power_state") { return "Power" }
        guard let range = entity.name.range(of: "keypad ", options: .caseInsensitive) else { return entity.name }
        return String(entity.name[range.upperBound...])
    }

    /// True when the hub reports a fault on the door itself.
    static func hasFault(_ hub: HubStore, _ door: HubEntity) -> Bool {
        hub.siblings(of: door).contains {
            $0.domain == "binary_sensor" && $0["device_class"]?.string == "problem" && $0.state == "on"
        }
    }

    /// A reading in words, such as "82%", "Connected" or "5 minutes ago".
    static func text(_ entity: HubEntity) -> String {
        if entity.domain == "event" && entity.state == "unknown" { return "None recorded" }
        if entity.isOffline { return "Not reporting" }
        let kind = entity["device_class"]?.string
        if entity.domain == "event" || kind == "timestamp" {
            return HubDate.parse(entity.state)?.relativeText ?? entity.state
        }
        if entity.domain == "binary_sensor" {
            let on = entity.state == "on"
            switch kind {
            case "battery": return on ? "Low" : "OK"
            case "connectivity": return on ? "Connected" : "Disconnected"
            case "problem": return on ? "Problem" : "OK"
            case "motion", "occupancy": return on ? "Motion" : "Clear"
            case "tamper": return on ? "Tampering" : "OK"
            default: return on ? "On" : "Off"
            }
        }
        let unit = entity["unit_of_measurement"]?.string ?? ""
        if unit.isEmpty { return entity.state.replacingOccurrences(of: "_", with: " ").capitalized }
        return unit == "%" ? "\(entity.state)%" : "\(entity.state) \(unit)"
    }

    /// Green closed, orange open, blue moving, grey when the hub can't say.
    static func color(_ state: String) -> Color {
        switch state {
        case "closed": return Theme.good
        case "open": return Theme.warm
        case "opening", "closing": return Theme.accent
        default: return Theme.secondary
        }
    }

    /// The board tile's glow: the least settled door wins.
    static func glow(_ hub: HubStore) -> Color? {
        let states = doors(hub).map(\.state)
        for state in ["opening", "closing", "open"] where states.contains(state) { return color(state) }
        return !states.isEmpty && states.allSatisfy { $0 == "closed" } ? Theme.good : nil
    }

    /// Whether the door offers a command, from the hub's cover feature flags
    /// (1 is open, 2 is close).
    static func supports(_ door: HubEntity, open: Bool) -> Bool {
        guard let features = door["supported_features"]?.int else { return false }
        return features & (open ? 1 : 2) != 0
    }
}

/// The door picture, its state, and the one button that fits that state.
/// Opening asks first; closing is one tap (the design Brian approved
/// 2026-12-24).
struct GarageDoorControl: View {
    @Environment(HubStore.self) private var hub
    let door: HubEntity
    /// The board's version: the picture sits beside the words.
    var compact = false

    @State private var asking = false
    /// "open" or "closed" from the tap until the hub reports a settled door.
    @State private var target: String?
    @State private var problem: String?

    /// myQ connectors can take half a minute to notice the door has moved.
    private static let patience: UInt64 = 60

    private var state: String {
        guard !door.isOffline, let target, door.state != target else { return door.state }
        return target == "open" ? "opening" : "closing"
    }

    private var stateText: String {
        switch state {
        case "closed": return "Closed"
        case "open": return "Open"
        case "opening": return "Opening…"
        case "closing": return "Closing…"
        default: return "Not reporting"
        }
    }

    private var since: String? {
        guard ["open", "closed"].contains(state), let changed = door.lastChanged else { return nil }
        if Calendar.current.isDateInToday(changed) {
            return "Since \(changed.formatted(date: .omitted, time: .shortened))"
        }
        return "Since \(changed.formatted(.dateTime.month(.abbreviated).day().hour().minute()))"
    }

    var body: some View {
        let color = Garage.color(state)
        let isUp = state == "open" || state == "opening"
        VStack(alignment: compact ? .leading : .center, spacing: compact ? 8 : 14) {
            if compact {
                HStack(spacing: 12) {
                    GarageDoorPicture(isUp: isUp, glow: color)
                        .frame(width: 58, height: 46)
                    words(color)
                }
            } else {
                GarageDoorPicture(isUp: isUp, glow: color)
                    .frame(maxWidth: 520)
                    .frame(height: 210)
                words(color)
            }
            controls
        }
        .frame(maxWidth: .infinity, alignment: compact ? .leading : .center)
        .onChange(of: door.state) { _, now in
            // Settled, whichever way it went: a door that hits something
            // goes back up, and Jarvis must not keep saying "Closing".
            if now == "open" || now == "closed" {
                target = nil
                problem = nil
            }
            asking = false
        }
        .task(id: asking) {
            // A forgotten question shouldn't leave the door one tap from open.
            guard asking else { return }
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if !Task.isCancelled { asking = false }
        }
        .task(id: target) {
            guard let waitingFor = target else { return }
            try? await Task.sleep(nanoseconds: Self.patience * 1_000_000_000)
            guard !Task.isCancelled, target == waitingFor else { return }
            target = nil
            problem = "The hub hasn't confirmed the door moved. Check the door."
        }
    }

    private func words(_ color: Color) -> some View {
        VStack(alignment: compact ? .leading : .center, spacing: 2) {
            Text(stateText)
                .font(.system(size: compact ? 20 : 32, weight: .bold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let line = problem ?? since {
                Text(line)
                    .font(compact ? .caption : .subheadline)
                    .foregroundStyle(problem == nil ? Theme.secondary : Theme.alert)
                    .lineLimit(compact ? 2 : 3)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(compact ? .leading : .center)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(door.name): \(stateText)")
    }

    @ViewBuilder
    private var controls: some View {
        // What the hub last said may be old while it's out of reach.
        let ready = hub.status == .connected && !door.isOffline
        if asking {
            HStack(spacing: 8) {
                pill("Cancel", fill: Color.white.opacity(0.1), ink: Theme.text) { asking = false }
                pill("Yes, open", fill: Theme.warm, ink: Theme.ground) { move(to: "open") }
                    .accessibilityHint("Opens \(door.name)")
            }
            .disabled(!ready)
        } else if state == "closed", Garage.supports(door, open: true) {
            pill("Open door", fill: Theme.text, ink: Theme.ground) { asking = true }
                .disabled(!ready)
                .opacity(ready ? 1 : 0.5)
        } else if state == "open", Garage.supports(door, open: false) {
            pill("Close door", fill: Theme.warm, ink: Theme.ground) { move(to: "closed") }
                .disabled(!ready)
                .opacity(ready ? 1 : 0.5)
        }
    }

    private func pill(_ title: String, fill: Color, ink: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 4)
                .frame(maxWidth: compact ? .infinity : 520)
                .frame(height: compact ? 44 : 50)
                .background(fill, in: Capsule())
                .foregroundStyle(ink)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func move(to wanted: String) {
        asking = false
        problem = nil
        target = wanted
        Task {
            do {
                try await hub.request([
                    "type": "call_service",
                    "domain": "cover",
                    "service": .string(wanted == "open" ? "open_cover" : "close_cover"),
                    "target": ["entity_id": .string(door.entityId)],
                ])
            } catch {
                target = nil
                problem = "That didn't work: \(error.localizedDescription)"
            }
        }
    }
}

/// A sectional door that slides up to show a lit garage.
struct GarageDoorPicture: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isUp: Bool
    let glow: Color

    var body: some View {
        GeometryReader { space in
            let frame = max(4, space.size.height * 0.05)
            let height = space.size.height - frame
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: frame * 1.4, style: .continuous)
                    .fill(Color(hex: 0x2A3948))
                    .shadow(color: glow.opacity(0.5), radius: frame * 1.4)
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(hex: 0xF7C98A), Color(hex: 0x8A5F36), Color(hex: 0x2B2119)],
                                   startPoint: .top, endPoint: .bottom)
                    panels(height: height)
                        // The bottom edge stays in view when it's open.
                        .offset(y: isUp ? -height * 0.86 : 0)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 2), value: isUp)
                }
                .frame(width: space.size.width - frame * 2, height: height)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: frame / 2, topTrailingRadius: frame / 2))
            }
        }
        .accessibilityHidden(true)
    }

    private func panels(height: CGFloat) -> some View {
        let row = height / 4
        return VStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { index in
                HStack(spacing: row * 0.2) {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: row * 0.06, style: .continuous)
                            .fill(index == 0 ? Color(hex: 0x22303D) : Color.white.opacity(0.09))
                    }
                }
                .padding(row * 0.17)
                .frame(height: row)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Theme.ground.opacity(0.75)).frame(height: max(1, row * 0.03))
                }
            }
        }
        .background(Color(hex: 0x56697C))
    }
}

// MARK: Board tile

/// The Garage tile: the door first, then the cars when there's room.
/// Without a garage door in the hub it's the cars alone.
struct GarageTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        if let door = Garage.doors(hub).first {
            if !size.isExpanded {
                GarageDoorControl(door: door, compact: true)
            } else if size.height == 1 {
                HStack(alignment: .top, spacing: 16) {
                    GarageDoorControl(door: door, compact: true)
                    Rectangle().fill(Theme.edge).frame(width: 1)
                    CarsTile()
                        .environment(\.tileSize, TileSize(width: max(1, size.width - 1), height: 1))
                        .frame(maxWidth: .infinity)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    GarageDoorControl(door: door, compact: true)
                    Rectangle().fill(Theme.edge).frame(height: 1)
                    CarsTile()
                        .environment(\.tileSize, TileSize(width: size.width, height: size.height - 1))
                }
            }
        } else {
            CarsTile()
        }
    }
}

// MARK: Opened screen

struct GarageScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let doors = Garage.doors(hub)
        if doors.isEmpty {
            NotConnectedNote(
                title: "No garage door found in the hub",
                detail: "The door, its camera and its keypad appear here once the hub lists a garage door."
            )
        } else {
            // Side by side on iPad and Mac, one under the other on iPhone.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Theme.gap) {
                    doorPanels(doors).frame(minWidth: 340, idealWidth: 340, maxWidth: .infinity)
                    extras.frame(minWidth: 340, idealWidth: 340, maxWidth: .infinity)
                }
                VStack(spacing: Theme.gap) {
                    doorPanels(doors)
                    extras
                }
            }
        }
        SectionTitle(text: "Cars")
        CarsScreen()
    }

    private func doorPanels(_ doors: [HubEntity]) -> some View {
        VStack(spacing: Theme.gap) {
            ForEach(doors) { door in
                Panel {
                    VStack(alignment: .leading, spacing: 14) {
                        Label(doors.count == 1 ? "Garage door" : door.name, systemImage: "door.garage.closed")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.heading)
                        GarageDoorControl(door: door)
                        if Garage.hasFault(hub, door) {
                            Label("The opener reports a fault. Check the myQ app.", systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.alert)
                        }
                    }
                }
            }
        }
    }

    private var extras: some View {
        VStack(spacing: Theme.gap) {
            GarageCameraPanel()
            GarageKeypadPanel()
        }
    }
}

struct GarageCameraPanel: View {
    @Environment(HubStore.self) private var hub
    /// Only one live stream at a time.
    @State private var watching: String?

    var body: some View {
        let cameras = Garage.cameras(hub)
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                Label(cameras.count > 1 ? "Garage cameras" : "Garage camera", systemImage: "video")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.heading)
                if cameras.isEmpty {
                    Text("The hub doesn't list a camera for the garage door.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
                ForEach(cameras) { camera in
                    let canGoLive = hub.liveOnlyCameras.contains(camera.entityId) && !camera.isOffline
                    if watching == camera.entityId && canGoLive {
                        CameraLiveView(entity: camera)
                        Button("Stop") { watching = nil }
                            .buttonStyle(.bordered)
                    } else {
                        Button { watching = camera.entityId } label: {
                            // Each picture comes from myQ's service, so ask gently.
                            CameraPicture(entity: camera, refreshSeconds: 60, tryStill: true)
                        }
                        .buttonStyle(.plain)
                        .disabled(!canGoLive)
                        if canGoLive {
                            Text("Tap for live video")
                                .font(.caption)
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                }
            }
        }
        // Live video ends after two minutes, as on the Cameras tile.
        .task(id: watching) {
            guard watching != nil else { return }
            try? await Task.sleep(nanoseconds: 120 * 1_000_000_000)
            if !Task.isCancelled { watching = nil }
        }
    }
}

struct GarageKeypadPanel: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let readings = Garage.keypadReadings(hub)
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                Label("Keypad", systemImage: "circle.grid.3x3")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.heading)
                if readings.isEmpty {
                    Text("The hub doesn't give any readings for the keypad.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                } else {
                    ForEach(readings) { reading in
                        HStack(alignment: .firstTextBaseline) {
                            Text(Garage.keypadLabel(reading)).foregroundStyle(Theme.secondary)
                            Spacer(minLength: 12)
                            Text(Garage.text(reading))
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.text)
                                .multilineTextAlignment(.trailing)
                        }
                        .font(.subheadline)
                    }
                }
                if let refresh = Garage.keypadRefresh(hub), refresh.state != "unavailable" {
                    Button("Refresh battery") {
                        Task { await hub.call("button", "press", entity: refresh.entityId) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(hub.status != .connected)
                }
            }
        }
    }
}
