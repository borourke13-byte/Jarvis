import SwiftUI

/// The 3D house (Brian approved the mockup 2026-12-28): pick a floor, see
/// what's on where, and tap a device or a room to use it. It's also the home
/// screen in House view (approved 2026-12-29), where it turns to the front
/// door when someone rings and to a garage door that was left open.
struct HouseScreen: View {
    /// Shown as the home screen, with the greeting, alerts and the strip.
    var isHome = false
    /// Opens a full screen. Nil shows it in a sheet over the house.
    var openArea: ((Area) -> Void)?
    var openSettings: (() -> Void)?

    @Environment(HubStore.self) private var hub
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("greetingName") private var greetingName = ""
    @State private var floor: HouseFloor = .out
    @State private var focus: HouseFocus?
    @State private var camera = HouseCamera(.out)
    @State private var panel: HousePanel?
    @State private var opened: Area?
    @State private var touch = HouseTouch()
    @State private var lastPinch: CGFloat = 1
    /// How much of the picture the bars above and below it cover.
    @State private var topBars: CGFloat = 0
    @State private var bottomBars: CGFloat = 0

    /// How long the garage door may stand open before the house brings it up.
    private static let openTooLong: TimeInterval = 10 * 60
    private static let panelWidth: CGFloat = 380

    var body: some View {
        if let plan = HousePlan.shared {
            TimelineView(.periodic(from: .now, by: 60)) { clock in
            GeometryReader { space in
                let wide = space.size.width > 700
                let look = House.look(hub, floor: floor, at: clock.date)
                ZStack {
                    HouseStage(pose: view(in: space.size, wide: wide).pose(in: space.size)) { pose in
                        picture(plan, look: look, pose: pose, in: space.size, wide: wide)
                        names(plan, pose: pose, in: space.size, wide: wide)
                        pins(plan, pose: pose, in: space.size, wide: wide)
                    }
                    overlays(plan, wide: wide, height: space.size.height)
                }
                .onChange(of: clock.date, initial: true) { notice(plan, wide: wide) }
                .onChange(of: hub.doorbellRing) { notice(plan, wide: wide) }
                .onChange(of: scenePhase) { notice(plan, wide: wide) }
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

    // MARK: Moving around

    /// Moves the camera, and the pins with it.
    private func glide(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.7), change)
    }

    private func start(_ floor: HouseFloor, _ focus: HouseFocus?, wide: Bool) -> HouseCamera {
        switch focus {
        case .room(let id):
            guard let room = HousePlan.shared?.room(id: id) else { break }
            return HouseCamera(room: room, narrow: !wide)
        case .frontDoor: return .frontDoor
        case .garageDoor: return .garageDoor
        case nil: break
        }
        return HouseCamera(floor, narrow: !wide)
    }

    private func go(_ floor: HouseFloor, _ focus: HouseFocus? = nil, panel: HousePanel? = nil, wide: Bool) {
        let change = {
            self.floor = floor
            self.focus = focus
            self.panel = panel
            camera = start(floor, focus, wide: wide)
        }
        // A different floor is a different picture, so there's nothing to glide through.
        if floor == self.floor { glide(change) } else { change() }
    }

    private func closePanel(wide: Bool) {
        if case .garageOpen = panel { House.leftOpen = garageDoor?.lastChanged }
        if focus == nil {
            glide { panel = nil }
        } else {
            go(floor, wide: wide)
        }
    }

    private func openDevice(_ device: HousePlan.Device, wide: Bool) {
        let panel = HousePanel.device(device.id)
        if device.k == .garage {
            go(.out, .garageDoor, panel: panel, wide: wide)
        } else if floor == .out ? !device.isOutside : device.f != floor {
            go(device.f, panel: panel, wide: wide)
        } else {
            glide { self.panel = panel }
        }
    }

    /// A tap on the picture itself: into a floor from outside, into a room from
    /// its floor, and back out again.
    private func tap(_ point: CGPoint, _ plan: HousePlan, pose: HousePose, in size: CGSize, wide: Bool) {
        #if os(iOS)
        // The pins don't take touches themselves, so a slide that starts on
        // one turns the house and never presses it.
        func reach(_ item: PlacedDevice) -> CGFloat { hypot(item.spot.x - point.x, item.spot.y - point.y) }
        if let nearest = pinSpots(plan, pose: pose, in: size, wide: wide).min(by: { reach($0) < reach($1) }), reach(nearest) <= 22 {
            return tap(nearest.device, wide: wide)
        }
        #endif
        if floor == .out {
            if focus != nil { return closePanel(wide: wide) }
            switch pose.outsidePart(point, in: size) {
            case .garageDoor: if let door = plan.devices.first(where: { $0.k == .garage }) { openDevice(door, wide: wide) }
            case .upstairs: go(.up, wide: wide)
            case .firstFloor: go(.first, wide: wide)
            case nil: if panel != nil { closePanel(wide: wide) }
            }
            return
        }
        if let spot = pose.floorSpot(point, in: size), let room = plan.room(at: spot, on: floor), focus != .room(room.id) {
            go(floor, .room(room.id), panel: .room(room.id), wide: wide)
        } else if panel != nil {
            closePanel(wide: wide)
        }
    }

    private var garageDoor: HubEntity? { Garage.doors(hub).first }

    /// On the home screen, turns the house to what needs someone now.
    private func notice(_ plan: HousePlan, wide: Bool) {
        guard isHome, scenePhase != .background else { return }
        #if DEBUG
        // For checking these views, since a ring or an open door can't be
        // staged: "-JarvisHouseMoment ring", "garage", "bedtime" or a room's name.
        if let sample = UserDefaults.standard.string(forKey: "JarvisHouseMoment"), House.answeredRing == nil {
            House.answeredRing = .distantPast
            switch sample {
            case "ring": return go(.out, .frontDoor, panel: .doorbell(.now), wide: wide)
            case "garage": return go(.out, .garageDoor, panel: .garageOpen, wide: wide)
            case "bedtime": return glide { panel = .bedtime }
            default:
                guard let room = (plan.rooms + HousePlan.extraRooms).first(where: { $0.name == sample }) else { return }
                return go(room.f, .room(room.id), panel: .room(room.id), wide: wide)
            }
        }
        #endif
        if let ring = hub.doorbellRing, ring.at != House.answeredRing, Date().timeIntervalSince(ring.at) < 60 {
            House.answeredRing = ring.at
            return go(.out, ring.atGarage ? .garageDoor : .frontDoor, panel: .doorbell(ring.at), wide: wide)
        }
        // The garage waits while someone is using the house for something else.
        guard panel == nil, focus == nil, hub.status == .connected, let door = garageDoor, door.state == "open",
              let since = door.lastChanged, since != House.leftOpen,
              Date().timeIntervalSince(since) >= Self.openTooLong else { return }
        go(.out, .garageDoor, panel: .garageOpen, wide: wide)
    }

    // MARK: The picture

    /// The camera as shown: it steps back a little while the alarm's box is
    /// up, and keeps the house clear of the bars and the panel.
    private func view(in size: CGSize, wide: Bool) -> HouseCamera {
        var view = camera
        view.fitsShield = House.shield(hub) != nil
        let side = wide && panel != nil ? Self.panelWidth + 16 : 0
        view.keepClear(EdgeInsets(top: topBars, leading: 0, bottom: bottomBars, trailing: side), in: size)
        return view
    }

    private func picture(_ plan: HousePlan, look: HouseLook, pose: HousePose, in size: CGSize, wide: Bool) -> some View {
        let scene = HouseSceneView(
            look: look, pose: pose,
            moves: !reduceMotion && scenePhase != .background,
            onDrag: { camera.drag(by: $0) }, onZoom: { camera.zoom(by: $0) },
            onTap: { tap($0, plan, pose: pose, in: size, wide: wide) }
        )
        .accessibilityElement()
        .accessibilityLabel("3D model of the house, \(floor.title)")
        #if os(macOS)
        return scene
        #else
        return scene
            .contentShape(Rectangle())
            // One gesture for both, so a slide can never also count as a tap.
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if touch.from != drag.startLocation || touch.done {
                            touch = HouseTouch(from: drag.startLocation)
                        }
                        if !touch.slid {
                            guard hypot(drag.translation.width, drag.translation.height) >= 8 else { return }
                            touch.slid = true
                            touch.last = drag.translation
                        }
                        camera.drag(by: CGSize(width: drag.translation.width - touch.last.width,
                                               height: drag.translation.height - touch.last.height))
                        touch.last = drag.translation
                    }
                    .onEnded { drag in
                        let isTap = !touch.slid && !touch.pinched && hypot(drag.translation.width, drag.translation.height) < 8
                        touch.done = true
                        if isTap { tap(drag.startLocation, plan, pose: pose, in: size, wide: wide) }
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { pinch in
                        touch.pinched = true
                        camera.zoom(by: lastPinch / max(pinch.magnification, 0.01))
                        lastPinch = pinch.magnification
                    }
                    .onEnded { _ in lastPinch = 1 }
            )
        #endif
    }

    private func isSelected(_ device: HousePlan.Device) -> Bool {
        switch panel {
        case .device(let id): return id == device.id
        case .doorbell: return device.id == (focus == .garageDoor ? "keypad" : "bell")
        case .garageOpen: return device.k == .garage
        default: return false
        }
    }

    /// The devices in view: a room's own while in it, otherwise the floor's.
    private func shownDevices(_ plan: HousePlan) -> [HousePlan.Device] {
        if case .room(let id) = focus, let room = plan.room(id: id) { return plan.devices(in: room) }
        // What sits out in the yard is far off the floor's edge.
        return plan.devices.filter { floor == .out ? $0.isOutside : $0.f == floor && $0.y > -1 && $0.y < 46 }
    }

    /// Where the pins go. Pins that would cover each other are nudged apart.
    /// A device that's off is only a dot, so what's on stands out.
    private func pinSpots(_ plan: HousePlan, pose: HousePose, in size: CGSize, wide: Bool) -> [PlacedDevice] {
        let outside = floor == .out
        let devices = shownDevices(plan)
        var inRoom = false
        if case .room = focus { inRoom = true }
        let projected = pose.project(devices.map { $0.position(outside: outside) }, in: size)
        var result: [PlacedDevice] = zip(devices, projected).compactMap { device, spot in
            // Once its place is off the screen, so is the pin.
            guard let spot, CGRect(origin: .zero, size: size).contains(spot) else { return nil }
            let full = inRoom || isSelected(device) || House.isOn(hub, device) || (outside && device.k == .garage)
            return PlacedDevice(device: device, quiet: !full, home: spot, spot: spot)
        }
        func room(_ item: PlacedDevice) -> CGFloat { item.quiet ? 15 : (wide ? 24 : 18.5) }
        for _ in 0..<12 {
            for a in result.indices {
                for b in result.indices where b > a {
                    var dx = result[b].spot.x - result[a].spot.x
                    let dy = result[b].spot.y - result[a].spot.y
                    var distance = hypot(dx, dy)
                    let gap = room(result[a]) + room(result[b])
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
    private func names(_ plan: HousePlan, pose: HousePose, in size: CGSize, wide: Bool) -> some View {
        let pins = pinSpots(plan, pose: pose, in: size, wide: wide).map(\.spot)
        let shown: [PlacedRoom] = plan.rooms
            .filter { $0.f == floor && ($0.w * $0.d >= 60 || focus == .room($0.id)) }
            .compactMap { room in
                let spots = [0.5, 0.72, 0.28, 0.86, 0.14].map {
                    HousePlan.point(room.x + room.w / 2, room.y + room.d * $0, height: 0.2)
                }
                let choices = pose.project(spots, in: size).compactMap { $0 }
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
    private func pins(_ plan: HousePlan, pose: HousePose, in size: CGSize, wide: Bool) -> some View {
        let items = pinSpots(plan, pose: pose, in: size, wide: wide)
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
            HousePin(device: device, selected: isSelected(device), quiet: item.quiet, wide: wide) { tap(device, wide: wide) }
                .opacity(hidden ? 0.35 : 1)
                .position(item.spot)
        }
    }

    private func tap(_ device: HousePlan.Device, wide: Bool) {
        // A light switches with the tap; everything else opens its panel first.
        if device.k == .light, hub.status == .connected,
           let entity = House.entity(hub, device), !entity.isOffline {
            Task { await hub.call(entity.domain, "toggle", entity: entity.entityId) }
            // The room's own panel already shows its lights.
            if case .room = panel { return }
        }
        openDevice(device, wide: wide)
    }

    // MARK: Around the picture

    private func overlays(_ plan: HousePlan, wide: Bool, height: CGFloat) -> some View {
        VStack(spacing: 12) {
            VStack(spacing: 12) {
                // An open panel on a phone leaves room for the house only if
                // everything above it steps aside until it's closed.
                if wide || panel == nil {
                    if isHome {
                        header(wide: wide)
                        AlertBanner()
                        HaloBreachBanner()
                        if !hidesSetup { ConnectionBanner(openSettings: openSettings) }
                        ConnectionsBanner(openSettings: openSettings)
                    }
                    chips(plan, wide: wide)
                }
            }
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height + 16 } action: { height in
                if topBars == 0 { topBars = height } else { glide { topBars = height } }
            }
            HStack(alignment: .top) {
                Spacer(minLength: 0)
                if wide, panel != nil {
                    panelView(plan, wide: wide).frame(width: Self.panelWidth)
                } else if panel == nil, camera != start(floor, nil, wide: wide) {
                    resetButton(wide: wide)
                }
            }
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                if !wide, panel != nil {
                    // On a phone the panel takes the place of the bars.
                    panelView(plan, wide: wide)
                } else {
                    floorPicker(wide: wide)
                    // With banners up on a phone, the strip gives its space to
                    // the house until they're gone.
                    if isHome, wide || topBars < height * 0.48 { HomeStrip(wide: wide, open: open) }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height + 16 } action: { height in
                if bottomBars == 0 { bottomBars = height } else { glide { bottomBars = height } }
            }
        }
        .padding(16)
    }

    private func open(_ area: Area) {
        if let openArea { openArea(area) } else { opened = area }
    }

    @ViewBuilder
    private func panelView(_ plan: HousePlan, wide: Bool) -> some View {
        if let panel {
            HousePanelView(panel: panel, plan: plan, open: open,
                           openDevice: { openDevice($0, wide: wide) }, close: { closePanel(wide: wide) })
                .id(panel)
        }
    }

    private func resetButton(wide: Bool) -> some View {
        RoundButton(symbol: "arrow.counterclockwise", label: "Reset the view", size: 44) {
            glide { camera = start(floor, nil, wide: wide) }
        }
        .help("Reset the view")
    }

    @ViewBuilder
    private func header(wide: Bool) -> some View {
        let greeting = Text(Greeting.text(hub: hub, chosenName: greetingName))
            .font((wide ? Font.title : .title2).weight(.semibold))
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        let date = Text(Date().formatted(.dateTime.weekday(.wide).month(.wide).day().hour().minute()))
            .font(.subheadline)
            .foregroundStyle(Theme.secondary)
        let title = VStack(alignment: .leading, spacing: 2) { greeting; date }
        if wide {
            HStack(spacing: 12) {
                title
                Spacer(minLength: 8)
                HomeStyleSwitch()
                AlertBell()
                HomeSettingsButton(openSettings: openSettings)
            }
        } else {
            // On a phone the date gets its own line, so the bell and gear
            // beside the greeting never cut it off.
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    greeting
                    Spacer(minLength: 8)
                    AlertBell()
                    HomeSettingsButton(openSettings: openSettings)
                }
                date.padding(.top, -6)
                HomeStyleSwitch()
            }
        }
    }

    /// The simulator's sample readings stand in for a hub that's set up.
    private var hidesSetup: Bool {
        #if DEBUG
        return sampleReadings
        #else
        return false
        #endif
    }

    /// On a phone they're stacked two across so none has to be scrolled to
    /// (Brian, 2026-12-29). The doors and windows line is too long for half.
    @ViewBuilder
    private func chips(_ plan: HousePlan, wide: Bool) -> some View {
        if wide {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    connectionChip
                    readingChips(plan, wide: wide)
                    sensorsChip
                }
            }
            .scrollClipDisabled()
        } else {
            VStack(spacing: 8) {
                connectionChip
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                    readingChips(plan, wide: wide)
                }
                sensorsChip
            }
            .environment(\.chipFills, true)
        }
    }

    #if DEBUG
    /// The simulator has no hub: "-JarvisHouseSample YES" shows long readings.
    private var sampleReadings: Bool {
        hub.status == .notSetUp && UserDefaults.standard.bool(forKey: "JarvisHouseSample")
    }
    #endif

    @ViewBuilder
    private var connectionChip: some View {
        // On the home screen the banner says so.
        if hub.status != .connected, !isHome {
            HouseChip(text: "Not connected to the hub", color: Theme.alert)
        }
    }

    @ViewBuilder
    private func readingChips(_ plan: HousePlan, wide: Bool) -> some View {
        #if DEBUG
        if sampleReadings {
            HouseChip(text: "12 lights, 2 plugs, 3 TVs and Sonos on", short: "18 devices on", color: Theme.warm)
            ForEach(["Garage not reporting", "Alarm disarmed", "70° inside"], id: \.self) {
                HouseChip(text: $0, color: Theme.good)
            }
        }
        #endif
        if hub.hasLoaded {
            let things = House.thingsOn(hub)
            let on = House.summary(hub, things)
            Button {
                if panel == .bedtime { closePanel(wide: wide) } else { glide { panel = .bedtime } }
            } label: {
                HouseChip(text: on ?? "Lights and TVs off", short: House.count(things), color: on == nil ? Theme.good : Theme.warm)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows what's still on")
            if let door = garageDoor {
                deviceChip("Garage \(door.isOffline ? "not reporting" : door.state)", color: Garage.color(door.state), .garage, plan, wide: wide)
            }
            if let alarm = House.alarm(hub) {
                HouseChip(text: "Alarm \(alarm.lowercased())", color: SecuritySummaryTile.statusColor(hub: hub))
            }
            if let thermostat = hub.list("climate").first, !thermostat.isOffline {
                deviceChip("\(formatTemperature(thermostat["current_temperature"]?.double)) inside", color: nil, .thermo, plan, wide: wide)
            }
        }
    }

    @ViewBuilder
    private var sensorsChip: some View {
        #if DEBUG
        if sampleReadings { HouseChip(text: "Living Room Window 1 and Kitchen Window open", color: Theme.warm) }
        #endif
        if hub.hasLoaded, GoogleAlarm.shared.isAvailable, let sensors = GoogleAlarm.shared.sensorSummary {
            HouseChip(text: sensors, color: GoogleAlarm.shared.openSensors.isEmpty ? Theme.good : Theme.warm)
        }
    }

    /// A reading that opens its device.
    private func deviceChip(_ text: String, color: Color?, _ kind: HousePlan.Device.Kind, _ plan: HousePlan, wide: Bool) -> some View {
        Button {
            if let device = plan.devices.first(where: { $0.k == kind }) { openDevice(device, wide: wide) }
        } label: {
            HouseChip(text: text, color: color)
        }
        .buttonStyle(.plain)
    }

    private func floorPicker(wide: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(HouseFloor.allCases) { item in
                Button {
                    go(item, wide: wide)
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

private extension EnvironmentValues {
    /// Whether the readings above the house stretch to fill their column.
    @Entry var chipFills = false
}

/// One reading above the house.
private struct HouseChip: View {
    @Environment(\.chipFills) private var fills
    let text: String
    /// Said instead when the text doesn't fit on one line.
    var short: String?
    let color: Color?

    var body: some View {
        HStack(spacing: 8) {
            if let color { Circle().fill(color).frame(width: 9, height: 9) }
            if let short, fills {
                ViewThatFits(in: .horizontal) {
                    line(text)
                    line(short)
                }
            } else {
                line(text)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .frame(maxWidth: fills ? .infinity : nil, alignment: .leading)
        .background { TileSurface().clipShape(Capsule()) }
        .overlay(Capsule().strokeBorder(Theme.edge, lineWidth: 1))
        .contentShape(Capsule())
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }
}

/// One finger on the picture, from touching down to lifting off.
private struct HouseTouch {
    /// Where it came down. A different place means a new touch, even if the
    /// system never said that the last one ended.
    var from: CGPoint?
    var last: CGSize = .zero
    var slid = false
    var pinched = false
    var done = false
}

private struct PlacedDevice: Identifiable {
    let device: HousePlan.Device
    /// Only a dot, because it's off.
    let quiet: Bool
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
    case room(String)
    case bedtime
    /// When someone rang, so a second ring starts its own video.
    case doorbell(Date)
    case garageOpen
}

/// What the camera has moved in on.
enum HouseFocus: Hashable {
    case room(String)
    case frontDoor, garageDoor
}

/// One device on the house: lit in its color while it's on.
private struct HousePin: View {
    @Environment(HubStore.self) private var hub
    let device: HousePlan.Device
    let selected: Bool
    let quiet: Bool
    /// Bigger, with its name under it, where there's room.
    let wide: Bool
    let action: () -> Void

    var body: some View {
        press
        .help(device.name)
        .overlay(alignment: .top) {
            if !quiet && (wide || selected) {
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

    @ViewBuilder
    private var press: some View {
        #if os(iOS)
        // HouseScreen's own tap finds the pin; this is for VoiceOver.
        face
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
        #else
        Button(action: action) { face }.buttonStyle(.plain)
        #endif
    }

    private var face: some View {
        let on = House.isOn(hub, device)
        let color = device.k == .light || device.k == .garage ? Theme.warm : Theme.accent
        return Group {
            if quiet {
                Circle()
                    .fill(Theme.heading.opacity(0.8))
                    .overlay(Circle().strokeBorder(Theme.ground.opacity(0.7), lineWidth: 2))
                    .frame(width: 14, height: 14)
                    .frame(width: 32, height: 32)
            } else {
                Image(systemName: House.symbol(hub, device))
                    .font(.system(size: wide ? 18 : 15, weight: .medium))
                    .foregroundStyle(on ? Theme.ground : Theme.heading)
                    .frame(width: wide ? 44 : 34, height: wide ? 44 : 34)
                    .background(on ? color : Color(hex: 0x161A26).opacity(0.85), in: Circle())
                    .overlay(Circle().strokeBorder(selected ? Color.white : Color.white.opacity(0.25), lineWidth: selected ? 3 : 1))
                    .shadow(color: on ? color.opacity(0.6) : .clear, radius: 10)
                    .frame(width: 44, height: 44)
            }
        }
        .contentShape(Circle())
    }
}

/// The panel for a tapped device or room, the "Before bed" list, or
/// something that needs someone now.
private struct HousePanelView: View {
    @Environment(HubStore.self) private var hub
    let panel: HousePanel
    let plan: HousePlan
    let open: (Area) -> Void
    let openDevice: (HousePlan.Device) -> Void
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
            case .room: if let room { roomList(room) }
            case .doorbell: doorbell
            case .garageOpen: garageOpen
            }
        }
        .padding(16)
        .background { TileSurface().clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)) }
        .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).strokeBorder(Theme.edge, lineWidth: 1))
        .onAppear { if case .doorbell = panel { live = true } }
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

    private var room: HousePlan.Room? {
        guard case .room(let id) = panel else { return nil }
        return plan.room(id: id)
    }

    private var garageDoor: HubEntity? { Garage.doors(hub).first }

    private var title: String {
        switch panel {
        case .device: return device?.name ?? "Device"
        case .room: return room?.name ?? "Room"
        case .bedtime: return "Before bed"
        case .doorbell: return hub.doorbellRing?.atGarage == true ? "Someone is at the garage keypad" : "Someone is at the front door"
        case .garageOpen:
            return garageDoor?.state == "open" ? "The garage door is still open" : "Garage door"
        }
    }

    private var subtitle: String {
        switch panel {
        case .device:
            guard let device else { return "" }
            // The pin is a car's usual spot; its status says where it really is.
            if device.k == .car { return House.status(hub, device) }
            return "\(plan.place(of: device)) · \(House.status(hub, device))"
        case .room:
            guard let room else { return "" }
            if plan.devices(in: room).isEmpty { return "No devices in this room yet." }
            return House.summary(hub, House.thingsOn(hub, in: room, plan)) ?? "Everything is off"
        case .bedtime: return House.thingsOn(hub).isEmpty ? "Everything is off." : "Still on:"
        case .doorbell(let at): return "Rang at \(at.formatted(date: .omitted, time: .shortened))"
        case .garageOpen:
            guard let door = garageDoor, door.state == "open", let since = door.lastChanged else { return "" }
            return "It opened \(since.relativeText)."
        }
    }

    // MARK: A room

    @ViewBuilder
    private func roomList(_ room: HousePlan.Room) -> some View {
        let devices = plan.devices(in: room)
        let on = House.thingsOn(hub, in: room, plan)
        ScrollView {
            VStack(spacing: 8) {
                ForEach(devices) { device in
                    HStack(spacing: 12) {
                        Image(systemName: House.symbol(hub, device))
                            .foregroundStyle(House.isOn(hub, device) ? Theme.warm : Theme.secondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(device.name).foregroundStyle(Theme.text)
                            Text(House.status(hub, device)).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        roomControl(device)
                    }
                    .frame(minHeight: 44)
                }
            }
        }
        .frame(maxHeight: min(CGFloat(devices.count) * 54, 270))
        if !on.isEmpty {
            wideButton("Turn this room off", filled: true) {
                Task { for entity in on { await House.turnOff(hub, entity) } }
            }
            .disabled(hub.status != .connected)
        }
    }

    @ViewBuilder
    private func roomControl(_ device: HousePlan.Device) -> some View {
        let entity = House.entity(hub, device)
        if device.k == .light, let entity {
            Toggle(device.name, isOn: Binding(
                get: { entity.state == "on" },
                set: { on in Task { await hub.call(entity.domain, on ? "turn_on" : "turn_off", entity: entity.entityId) } }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(entity.isOffline || hub.status != .connected)
        } else if device.k == .tv || device.k == .speaker, let entity, House.isOn(hub, device) {
            Button(MediaText.canPower(entity) ? "Turn off" : "Pause") {
                Task { await House.turnOff(hub, entity) }
            }
            .buttonStyle(.bordered)
            .disabled(hub.status != .connected)
        } else {
            Button("Open") { openDevice(device) }
                .buttonStyle(.bordered)
                .accessibilityLabel("Open \(device.name)")
        }
    }

    // MARK: Needs someone now

    @ViewBuilder
    private var doorbell: some View {
        let id = hub.doorbellRing?.atGarage == true ? "keypad" : "bell"
        if let camera = hub.doorbellRing?.camera.flatMap({ hub.entities[$0] })
            ?? plan.devices.first(where: { $0.id == id }).flatMap({ House.entity(hub, $0) }) {
            video(camera)
        } else {
            Text("Its video isn't on the hub right now.").font(.subheadline).foregroundStyle(Theme.secondary)
        }
        wideButton("Done", filled: true, action: close)
    }

    @ViewBuilder
    private var garageOpen: some View {
        if let door = garageDoor {
            GarageDoorControl(door: door, compact: true)
            wideButton(door.state == "open" ? "Leave it open" : "Done", filled: false, action: close)
        }
    }

    // MARK: Before bed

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
        if let door = garageDoor {
            // Shown, but never part of "turn it all off".
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Garage door").foregroundStyle(Theme.text)
                    Text(door.isOffline ? "Not reporting" : door.state.capitalized)
                        .font(.caption)
                        .foregroundStyle(Garage.color(door.state))
                }
                Spacer(minLength: 8)
                if door.state != "closed", let device = plan.devices.first(where: { $0.k == .garage }) {
                    Button("See the door") { openDevice(device) }.buttonStyle(.bordered)
                }
            }
            .frame(minHeight: 44)
        }
        if !on.isEmpty {
            wideButton("Good night, turn it all off", filled: true) {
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
                pose: HouseCamera(.out, fill: SIMD2(0.96, 0.96), fitsShield: look.shield != nil).pose(in: space.size),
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
        let on = House.summary(hub, House.thingsOn(hub))
        let door = Garage.doors(hub).first.map { ", garage \($0.isOffline ? "not reporting" : $0.state)" } ?? ""
        let alarm = House.alarm(hub).map { ", alarm \($0.lowercased())" } ?? ""
        return (on ?? "Lights and TVs off") + door + alarm
    }
}
