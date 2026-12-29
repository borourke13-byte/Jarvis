import SwiftUI

/// The 3D house (Brian approved the mockup 2026-12-28): pick a floor, see
/// what's on where, and tap a device to use it.
struct HouseScreen: View {
    @Environment(HubStore.self) private var hub
    @State private var floor: HouseFloor = .out
    @State private var camera = HouseCamera.home(for: .out)
    @State private var panel: HousePanel?
    @State private var opened: Area?
    @State private var lastDrag: CGSize = .zero
    @State private var lastPinch: CGFloat = 1

    var body: some View {
        if let plan = HousePlan.shared {
            GeometryReader { space in
                let wide = space.size.width > 700
                ZStack {
                    picture(space.size)
                    names(plan, in: space.size)
                    pins(plan, in: space.size, wide: wide)
                    overlays(plan, wide: wide)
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

    private func picture(_ size: CGSize) -> some View {
        let scene = HouseSceneView(
            look: House.look(hub, floor: floor), camera: camera, size: size,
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

    private func names(_ plan: HousePlan, in size: CGSize) -> some View {
        ForEach(plan.rooms.filter { $0.f == floor && $0.w * $0.d >= 60 }) { room in
            if let spot = camera.project(room.center, in: size) {
                Text(room.name)
                    .font(size.width > 700 ? .subheadline.weight(.semibold) : .caption2.weight(.semibold))
                    .foregroundStyle(Theme.text.opacity(0.75))
                    .shadow(color: .black, radius: 3)
                    .position(spot)
            }
        }
        .allowsHitTesting(false)
    }

    private func pins(_ plan: HousePlan, in size: CGSize, wide: Bool) -> some View {
        let outside = floor == .out
        return ForEach(plan.devices.filter { outside ? $0.isOutside : $0.f == floor }) { device in
            if let spot = camera.project(device.position(outside: outside), in: size) {
                let hidden = outside && device.isAtBack == (cos(camera.turn) > 0)
                HousePin(device: device, selected: panel == .device(device.id), showsName: wide) { tap(device) }
                    .opacity(hidden ? 0.35 : 1)
                    .position(x: min(max(spot.x, 26), max(size.width - 26, 26)),
                              y: min(max(spot.y, 26), max(size.height - 26, 26)))
            }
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
            Spacer(minLength: 0)
            if let panel {
                HStack {
                    if wide { Spacer(minLength: 0) }
                    HousePanelView(panel: panel, plan: plan, open: { opened = $0 }, close: { self.panel = nil })
                        .id(panel)
                        .frame(maxWidth: wide ? 380 : .infinity)
                }
            }
            floorPicker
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

    private var floorPicker: some View {
        HStack(spacing: 0) {
            ForEach(HouseFloor.allCases) { item in
                Button {
                    floor = item
                    camera = .home(for: item)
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

enum HousePanel: Hashable {
    case device(String)
    case bedtime
}

/// One device on the house: lit in its color while it's on.
private struct HousePin: View {
    @Environment(HubStore.self) private var hub
    let device: HousePlan.Device
    let selected: Bool
    let showsName: Bool
    let action: () -> Void

    var body: some View {
        let on = House.isOn(hub, device)
        let color = device.k == .light || device.k == .garage ? Theme.warm : Theme.accent
        Button(action: action) {
            Image(systemName: House.symbol(hub, device))
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(on ? Theme.ground : Theme.heading)
                .frame(width: 44, height: 44)
                .background(on ? color : Color(hex: 0x161A26).opacity(0.85), in: Circle())
                .overlay(Circle().strokeBorder(selected ? Color.white : Color.white.opacity(0.25), lineWidth: selected ? 3 : 1))
                .shadow(color: on ? color.opacity(0.6) : .clear, radius: 10)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) {
            if showsName || selected {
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
            case .vac, .litter, .car:
                EmptyView()
            }
        }
        if device.k != .light && device.k != .tv && device.k != .speaker {
            let area = House.area(device)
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

    var body: some View {
        GeometryReader { space in
            HouseSceneView(look: House.look(hub, floor: .out), camera: camera, size: space.size)
        }
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    private var camera: HouseCamera {
        var camera = HouseCamera.home(for: .out)
        camera.distance = 96
        return camera
    }

    private var label: String {
        guard hub.hasLoaded else { return "Waiting for the hub" }
        let on = House.thingsOn(hub).count
        let door = Garage.doors(hub).first.map { ", garage \($0.isOffline ? "not reporting" : $0.state)" } ?? ""
        return (on == 0 ? "Everything off" : "\(on) on") + door
    }
}
