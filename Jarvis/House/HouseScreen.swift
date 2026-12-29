import SwiftUI

/// The 3D house (Brian approved the mockup 2026-12-28): pick a floor, see
/// what's on where, and tap a device to use it.
struct HouseScreen: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var floor: HouseFloor = .out
    @State private var camera = HouseCamera(.out)
    @State private var panel: HousePanel?
    @State private var opened: Area?
    @State private var lastDrag: CGSize = .zero
    @State private var lastPinch: CGFloat = 1

    var body: some View {
        if let plan = HousePlan.shared {
            TimelineView(.periodic(from: .now, by: 60)) { clock in
            GeometryReader { space in
                let wide = space.size.width > 700
                ZStack {
                    picture(space.size, at: clock.date)
                    names(plan, in: space.size, wide: wide)
                    pins(plan, in: space.size, wide: wide)
                    overlays(plan, wide: wide)
                }
            }
            }
            .background(DuskBackdrop())
            .sheet(item: $opened) { area in
                NavigationStack {
                    AreaScreen(area: area)
                        .navigationTitle(area.title)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { opened = nil }
                            }
                        }
                }
                .environment(hub)
                .preferredColorScheme(.dark)
                #if os(macOS)
                .frame(minWidth: 700, minHeight: 600)
                #endif
            }
            #if os(iOS)
            // Dragging turns the house, so it shouldn't also close the sheet;
            // Done does that.
            .interactiveDismissDisabled()
            #endif
        } else {
            Panel { Text("The house model is missing from this build.").foregroundStyle(Theme.secondary) }
                .padding(20)
        }
    }

    // MARK: The picture

    /// The camera as shown: it steps back a little while the alarm's box is up.
    private var view: HouseCamera {
        var view = camera
        view.fitsShield = House.shield(hub) != nil
        return view
    }

    private func picture(_ size: CGSize, at date: Date) -> some View {
        let scene = HouseSceneView(
            look: House.look(hub, floor: floor, at: date), camera: view, size: size,
            moves: !reduceMotion && scenePhase != .background,
            onDrag: { camera.drag(by: $0) }, onZoom: { camera.zoom(by: $0) }
        )
        .accessibilityElement()
        .accessibilityLabel("3D model of the house, \(floor.title)")
        #if os(macOS)
        return scene
        #else
        return scene
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { drag in
                        camera.drag(by: CGSize(width: drag.translation.width - lastDrag.width,
                                               height: drag.translation.height - lastDrag.height))
                        lastDrag = drag.translation
                    }
                    .onEnded { _ in lastDrag = .zero }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { pinch in
                        camera.zoom(by: lastPinch / max(pinch.magnification, 0.01))
                        lastPinch = pinch.magnification
                    }
                    .onEnded { _ in lastPinch = 1 }
            )
        #endif
    }

    /// The devices on this floor and where their pins go. Pins that would
    /// cover each other are nudged apart.
    private func pinSpots(_ plan: HousePlan, in size: CGSize, wide: Bool) -> [PlacedDevice] {
        let outside = floor == .out
        let devices = plan.devices.filter { outside ? $0.isOutside : $0.f == floor }
        let projected = view.project(devices.map { $0.position(outside: outside) }, in: size)
        var result: [PlacedDevice] = zip(devices, projected).compactMap { device, spot in
            // Once its place is off the screen, so is the pin.
            guard let spot, CGRect(origin: .zero, size: size).contains(spot) else { return nil }
            return PlacedDevice(device: device, home: spot, spot: spot)
        }
        let gap: CGFloat = wide ? 48 : 37
        for _ in 0..<12 {
            for a in result.indices {
                for b in result.indices where b > a {
                    var dx = result[b].spot.x - result[a].spot.x
                    let dy = result[b].spot.y - result[a].spot.y
                    var distance = hypot(dx, dy)
                    guard distance < gap else { continue }
                    if distance < 0.5 { dx = 1; distance = 1 }
                    let push = (gap - distance) / 2 / distance
                    result[a].spot.x -= dx * push
                    result[a].spot.y -= dy * push
                    result[b].spot.x += dx * push
                    result[b].spot.y += dy * push
                }
            }
        }
        for index in result.indices {
            result[index].spot.x = min(max(result[index].spot.x, 24), max(size.width - 24, 24))
            result[index].spot.y = min(max(result[index].spot.y, 24), max(size.height - 24, 24))
        }
        return result
    }

    /// Each name goes in the first part of its room that no pin covers.
    private func names(_ plan: HousePlan, in size: CGSize, wide: Bool) -> some View {
        let pins = pinSpots(plan, in: size, wide: wide).map(\.spot)
        let shown: [PlacedRoom] = plan.rooms
            .filter { $0.f == floor && $0.w * $0.d >= 60 }
            .compactMap { room in
                let spots = [0.5, 0.72, 0.28, 0.86, 0.14].map {
                    HousePlan.point(room.x + room.w / 2, room.y + room.d * $0, height: 0.2)
                }
                let choices = view.project(spots, in: size).compactMap { $0 }
                let clear = choices.first { choice in
                    !pins.contains { abs($0.x - choice.x) < 50 && abs($0.y - choice.y) < (wide ? 34 : 25) }
                }
                return (clear ?? choices.first).map { PlacedRoom(room: room, spot: $0) }
            }
        return ForEach(shown) { item in
            Text(item.room.name)
                .font(wide ? .subheadline.weight(.semibold) : .caption2.weight(.semibold))
                .foregroundStyle(Theme.text.opacity(0.8))
                .shadow(color: .black, radius: 3)
                .fixedSize()
                .position(item.spot)
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func pins(_ plan: HousePlan, in size: CGSize, wide: Bool) -> some View {
        let items = pinSpots(plan, in: size, wide: wide)
        // A pin that was nudged aside keeps a line to where its device is.
        Canvas { context, _ in
            for item in items where hypot(item.spot.x - item.home.x, item.spot.y - item.home.y) > 8 {
                var line = Path()
                line.move(to: item.home)
                line.addLine(to: item.spot)
                context.stroke(line, with: .color(.white.opacity(0.45)), lineWidth: 1.5)
                context.fill(Path(ellipseIn: CGRect(x: item.home.x - 3, y: item.home.y - 3, width: 6, height: 6)), with: .color(.white.opacity(0.8)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        ForEach(items) { item in
            let device = item.device
            let hidden = floor == .out && device.isAtBack == (cos(camera.turn) > 0)
            HousePin(device: device, selected: panel == .device(device.id), wide: wide) { tap(device) }
                .opacity(hidden ? 0.35 : 1)
                .position(item.spot)
        }
    }

    private func tap(_ device: HousePlan.Device) {
        // A light switches with the tap; everything else opens its panel first.
        if device.k == .light, hub.status == .connected,
           let entity = House.entity(hub, device), !entity.isOffline {
            Task { await hub.call(entity.domain, "toggle", entity: entity.entityId) }
        }
        panel = .device(device.id)
    }

    // MARK: Around the picture

    private func overlays(_ plan: HousePlan, wide: Bool) -> some View {
        VStack(spacing: 12) {
            chips
            if camera != HouseCamera(floor, narrow: !wide) {
                HStack {
                    Spacer(minLength: 0)
                    RoundButton(symbol: "arrow.counterclockwise", label: "Reset the view", size: 44) {
                        camera = HouseCamera(floor, narrow: !wide)
                    }
                    .help("Reset the view")
                }
            }
            Spacer(minLength: 0)
            if let panel {
                HStack {
                    if wide { Spacer(minLength: 0) }
                    HousePanelView(panel: panel, plan: plan, open: { opened = $0 }, close: { self.panel = nil })
                        .id(panel)
                        .frame(maxWidth: wide ? 380 : .infinity)
                }
            }
            floorPicker(wide: wide)
        }
        .padding(16)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if hub.status != .connected {
                    chip("Not connected to the hub", color: Theme.alert)
                }
                if hub.hasLoaded {
                    let on = House.thingsOn(hub).count
                    Button { panel = panel == .bedtime ? nil : .bedtime } label: {
                        chip(on == 0 ? "All off" : "\(on) on", color: on == 0 ? Theme.good : Theme.warm)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows what's still on")
                    if let door = Garage.doors(hub).first {
                        chip("Garage \(door.isOffline ? "not reporting" : door.state)", color: Garage.color(door.state))
                    }
                    if let alarm = House.alarm(hub) {
                        chip("Alarm \(alarm.lowercased())", color: SecuritySummaryTile.statusColor(hub: hub))
                    }
                    if GoogleAlarm.shared.isAvailable, let sensors = GoogleAlarm.shared.sensorSummary {
                        chip(sensors, color: GoogleAlarm.shared.openSensors.isEmpty ? Theme.good : Theme.warm)
                    }
                    if let thermostat = hub.list("climate").first, !thermostat.isOffline {
                        chip("\(formatTemperature(thermostat["current_temperature"]?.double)) inside", color: nil)
                    }
                }
            }
        }
        .scrollClipDisabled()
    }

    private func chip(_ text: String, color: Color?) -> some View {
        HStack(spacing: 8) {
            if let color { Circle().fill(color).frame(width: 9, height: 9) }
            Text(text).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text).lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background { TileSurface().clipShape(Capsule()) }
        .overlay(Capsule().strokeBorder(Theme.edge, lineWidth: 1))
        .contentShape(Capsule())
    }

    private func floorPicker(wide: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(HouseFloor.allCases) { item in
                Button {
                    floor = item
                    camera = HouseCamera(item, narrow: !wide)
                    panel = nil
                } label: {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background { if item == floor { Capsule().fill(Theme.accent) } }
                        .foregroundStyle(item == floor ? Theme.ground : Theme.text)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item == floor ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(maxWidth: 460)
        .jarvisGlass(Capsule())
    }
}

private struct PlacedDevice: Identifiable {
    let device: HousePlan.Device
    /// Where the device really is, and where its pin was nudged to.
    let home: CGPoint
    var spot: CGPoint
    var id: String { device.id }
}

private struct PlacedRoom: Identifiable {
    let room: HousePlan.Room
    let spot: CGPoint
    var id: String { room.id }
}

enum HousePanel: Hashable {
    case device(String)
    case bedtime
}

/// One device on the house: lit in its color while it's on.
private struct HousePin: View {
    @Environment(HubStore.self) private var hub
    let device: HousePlan.Device
    let selected: Bool
    /// Bigger, with its name under it, where there's room.
    let wide: Bool
    let action: () -> Void

    var body: some View {
        let on = House.isOn(hub, device)
        let color = device.k == .light || device.k == .garage ? Theme.warm : Theme.accent
        Button(action: action) {
            Image(systemName: House.symbol(hub, device))
                .font(.system(size: wide ? 18 : 15, weight: .medium))
                .foregroundStyle(on ? Theme.ground : Theme.heading)
                .frame(width: wide ? 44 : 34, height: wide ? 44 : 34)
                .background(on ? color : Color(hex: 0x161A26).opacity(0.85), in: Circle())
                .overlay(Circle().strokeBorder(selected ? Color.white : Color.white.opacity(0.25), lineWidth: selected ? 3 : 1))
                .shadow(color: on ? color.opacity(0.6) : .clear, radius: 10)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) {
            if wide || selected {
                Text(device.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.text)
                    .shadow(color: .black, radius: 3)
                    .fixedSize()
                    .offset(y: 47)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityLabel("\(device.name), \(House.status(hub, device))")
    }
}

/// The panel for a tapped device, or the "Before bed" list.
private struct HousePanelView: View {
    @Environment(HubStore.self) private var hub
    let panel: HousePanel
    let plan: HousePlan
    let open: (Area) -> Void
    let close: () -> Void
    @State private var live = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(Theme.text)
                    Text(subtitle).font(.subheadline).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 8)
                RoundButton(symbol: "xmark", label: "Close", size: 44, action: close)
            }
            switch panel {
            case .bedtime: bedtime
            case .device: if let device { controls(device) }
            }
        }
        .padding(16)
        .background { TileSurface().clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)) }
        .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).strokeBorder(Theme.edge, lineWidth: 1))
        // Live video ends after two minutes, to spare the battery cameras.
        .task(id: live) {
            guard live else { return }
            try? await Task.sleep(nanoseconds: 120 * 1_000_000_000)
            if !Task.isCancelled { live = false }
        }
    }

    private var device: HousePlan.Device? {
        guard case .device(let id) = panel else { return nil }
        return plan.devices.first { $0.id == id }
    }

    private var title: String { device?.name ?? "Before bed" }

    private var subtitle: String {
        guard let device else {
            return House.thingsOn(hub).isEmpty ? "Everything is off." : "Still on:"
        }
        // The pin is a car's usual spot; its status says where it really is.
        if device.k == .car { return House.status(hub, device) }
        return "\(plan.place(of: device)) · \(House.status(hub, device))"
    }

    @ViewBuilder
    private var bedtime: some View {
        let on = House.thingsOn(hub)
        ScrollView {
            VStack(spacing: 8) {
                ForEach(on) { entity in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entity.domain == "media_player" ? MediaText.name(entity, hub) : entity.name)
                                .foregroundStyle(Theme.text)
                            if let place = House.place(entity) {
                                Text(place).font(.caption).foregroundStyle(Theme.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        Button(entity.domain == "media_player" && !MediaText.canPower(entity) ? "Pause" : "Turn off") {
                            Task { await House.turnOff(hub, entity) }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .frame(maxHeight: min(CGFloat(on.count) * 52, 230))
        if !on.isEmpty {
            wideButton("Turn all of these off", filled: true) {
                Task { for entity in on { await House.turnOff(hub, entity) } }
            }
            .disabled(hub.status != .connected)
        }
    }

    @ViewBuilder
    private func controls(_ device: HousePlan.Device) -> some View {
        if let entity = House.entity(hub, device) {
            switch device.k {
            case .light:
                SwitchRow(entity: entity)
                if House.isKitchenLight(device) { kitchen }
            case .tv, .speaker:
                PlayerPanel(entity: entity)
            case .thermo:
                thermostat(entity)
            case .garage:
                GarageDoorControl(door: entity, compact: true)
            case .camera, .bell:
                video(entity)
            case .printer:
                ForEach(House.ink(hub), id: \.name) { ink in
                    HStack {
                        Text(ink.name).foregroundStyle(Theme.text)
                        Spacer(minLength: 8)
                        Text(ink.level).foregroundStyle(Theme.secondary)
                    }
                    .font(.subheadline)
                }
            case .vac, .litter, .car, .sprinkler, .sensor, .base:
                EmptyView()
            }
        }
        if device.k != .light && device.k != .tv && device.k != .speaker, let area = House.area(device) {
            wideButton("Open \(area.title)", filled: false) { open(area) }
        }
    }

    private var kitchen: some View {
        let lights = plan.devices.filter(House.isKitchenLight).compactMap { House.entity(hub, $0) }.filter { !$0.isOffline }
        let anyOn = lights.contains { $0.state == "on" }
        return wideButton(anyOn ? "Turn off all kitchen lights" : "Turn on all kitchen lights", filled: false) {
            Task {
                for light in lights { await hub.call(light.domain, anyOn ? "turn_off" : "turn_on", entity: light.entityId) }
            }
        }
        .disabled(hub.status != .connected || lights.isEmpty)
    }

    private func thermostat(_ entity: HubEntity) -> some View {
        HStack(spacing: 16) {
            RoundButton(symbol: "minus", label: "Lower the set point", size: 48) { ClimateControl.nudge(hub, entity, by: -1) }
            VStack(spacing: 0) {
                Text(formatTemperature(ClimateControl.target(entity)))
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text("Set to").font(.caption).foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity)
            RoundButton(symbol: "plus", label: "Raise the set point", size: 48) { ClimateControl.nudge(hub, entity, by: 1) }
        }
        .disabled(entity.isOffline || ClimateControl.target(entity) == nil)
    }

    @ViewBuilder
    private func video(_ entity: HubEntity) -> some View {
        let canGoLive = hub.liveOnlyCameras.contains(entity.entityId) && !entity.isOffline
        if live && canGoLive {
            CameraLiveView(entity: entity)
            wideButton("Stop", filled: false) { live = false }
        } else {
            Button { live = true } label: {
                CameraPicture(entity: entity, refreshSeconds: 60)
            }
            .buttonStyle(.plain)
            .disabled(!canGoLive)
            .accessibilityHint(canGoLive ? "Watches it live" : "")
        }
    }

    private func wideButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(filled ? Theme.accent : Theme.raised, in: Capsule())
                .foregroundStyle(filled ? Theme.ground : Theme.text)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The board tile: the house from the street, with its windows lit while
/// something on that floor is on and its garage door as it really is.
struct HouseTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // The sun moves on once a minute.
        TimelineView(.periodic(from: .now, by: 60)) { clock in
        GeometryReader { space in
            let look = self.look(at: clock.date)
            HouseSceneView(
                look: look,
                camera: HouseCamera(.out, fill: SIMD2(0.96, 0.96), fitsShield: look.shield != nil),
                size: space.size,
                moves: !reduceMotion && scenePhase != .background
            )
        }
        }
        // The picture runs under the tile's heading and out to its edges, so
        // the house is as large as the tile allows.
        .padding(EdgeInsets(top: -30, leading: -18, bottom: -14, trailing: -18))
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    private func look(at date: Date) -> HouseLook {
        var look = House.look(hub, floor: .out, at: date)
        look.showsLawn = false
        return look
    }

    private var label: String {
        guard hub.hasLoaded else { return "Waiting for the hub" }
        let on = House.thingsOn(hub).count
        let door = Garage.doors(hub).first.map { ", garage \($0.isOffline ? "not reporting" : $0.state)" } ?? ""
        let alarm = House.alarm(hub).map { ", alarm \($0.lowercased())" } ?? ""
        return (on == 0 ? "Everything off" : "\(on) on") + door + alarm
    }
}
