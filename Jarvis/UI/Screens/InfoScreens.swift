import SwiftUI
import MapKit

// MARK: Weather

/// The weather symbol, temperature and condition.
struct WeatherNow: View {
    @Environment(HubStore.self) private var hub
    let weather: HubEntity

    var body: some View {
        let condition = hub.weatherCondition ?? weather.state
        HStack(spacing: 18) {
            Image(systemName: WeatherText.symbol(condition))
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 56))
            VStack(alignment: .leading, spacing: 4) {
                Text(formatTemperature(weather["temperature"]?.double))
                    .lineLimit(1)
                    .fixedSize() // keep the degree sign on the number's line
                    .font(.system(size: 54, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.text)
                Text(WeatherText.condition(condition))
                    .font(.title3)
                    .foregroundStyle(Theme.secondary)
            }
        }
    }
}

/// Every reading the hub has: feels-like, wind with direction and gusts,
/// humidity, dew point, pressure and visibility. The NWS weather entity
/// carries wind, humidity, pressure and visibility; feels-like (wind chill
/// or heat index), gusts and dew point come from the NWS sensors, which the
/// hub adds switched off, so they show once they're turned on there.
struct WeatherDetails: View {
    @Environment(HubStore.self) private var hub
    let weather: HubEntity
    let alignment: HorizontalAlignment

    /// An NWS sensor's reading, by the end of its entity id (e.g. "wind_chill").
    private func sensor(_ suffix: String) -> HubEntity? {
        hub.list(platform: "nws", domain: "sensor").first {
            $0.entityId.hasSuffix(suffix) && Double($0.state) != nil
        }
    }

    private func number(_ entity: HubEntity?) -> Double? {
        entity.flatMap { Double($0.state) }
    }

    private static func compass(_ degrees: Double) -> String {
        let points = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let index = Int(((degrees.truncatingRemainder(dividingBy: 360) + 360 + 22.5) / 45).rounded(.down)) % 8
        return points[index]
    }

    private var feelsLike: Double? {
        number(sensor("wind_chill")) ?? number(sensor("heat_index")) ?? weather["apparent_temperature"]?.double
    }

    private var windText: String? {
        guard let wind = weather["wind_speed"]?.double ?? number(sensor("wind_speed")) else { return nil }
        let unit = weather["wind_speed_unit"]?.string ?? sensor("wind_speed")?["unit_of_measurement"]?.string ?? ""
        var text = "Wind \(Int(wind.rounded())) \(unit)"
        if let bearing = weather["wind_bearing"]?.double ?? number(sensor("wind_direction")) {
            text += " from the \(Self.compass(bearing))"
        }
        if let gust = weather["wind_gust_speed"]?.double ?? number(sensor("wind_gust")), gust > wind {
            text += ", gusts \(Int(gust.rounded()))"
        }
        return text
    }

    private var pressureText: String? {
        guard let pressure = weather["pressure"]?.double else { return nil }
        let unit = weather["pressure_unit"]?.string ?? ""
        let shown = pressure < 100 ? String(format: "%.2f", pressure) : "\(Int(pressure.rounded()))"
        return "Pressure \(shown) \(unit)"
    }

    private var visibilityText: String? {
        guard let visibility = weather["visibility"]?.double else { return nil }
        let unit = weather["visibility_unit"]?.string ?? ""
        let shown = visibility < 10 ? String(format: "%.1f", visibility) : "\(Int(visibility.rounded()))"
        return "Visibility \(shown) \(unit)"
    }

    var body: some View {
        VStack(alignment: alignment, spacing: 8) {
            if let feels = feelsLike {
                Label("Feels like \(formatTemperature(feels))", systemImage: "thermometer.medium")
            }
            if let windText {
                Label(windText, systemImage: "wind")
            }
            if let humidity = weather["humidity"]?.double ?? number(sensor("relative_humidity")) {
                Label("\(Int(humidity.rounded()))% humidity", systemImage: "humidity")
            }
            if let dew = weather["dew_point"]?.double ?? number(sensor("dew_point")) {
                Label("Dew point \(formatTemperature(dew))", systemImage: "drop")
            }
            if let pressureText {
                Label(pressureText, systemImage: "gauge.with.dots.needle.50percent")
            }
            if let visibilityText {
                Label(visibilityText, systemImage: "eye")
            }
        }
        .font(.subheadline)
        .foregroundStyle(Theme.secondary)
    }
}

struct WeatherScreen: View {
    @Environment(HubStore.self) private var hub

    private func dayName(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? "Today" : date.formatted(.dateTime.weekday(.abbreviated))
    }

    private func rain(_ day: ForecastDay) -> some View {
        Label("\(Int(day.precipitationChance ?? 0))%", systemImage: "drop.fill")
            .font(.caption)
            .foregroundStyle(Theme.accent)
            .accessibilityLabel("\(Int(day.precipitationChance ?? 0)) percent chance of rain")
    }

    var body: some View {
        if let weather = hub.weatherEntity {
            Panel(padding: 24) {
                // Details beside the temperature when there's room, below it on a phone.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 24) {
                        WeatherNow(weather: weather)
                        Spacer()
                        WeatherDetails(weather: weather, alignment: .trailing)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        WeatherNow(weather: weather)
                        WeatherDetails(weather: weather, alignment: .leading)
                    }
                }
            }
            SectionTitle(text: "Radar")
            Panel(padding: 12) {
                RadarLoop()
            }
            if !hub.forecast.isEmpty {
                SectionTitle(text: "Next five days")
                // Five cards side by side when they fit, one row per day on a phone.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.gap) {
                        ForEach(hub.forecast.prefix(5)) { day in
                            Panel(padding: 14) {
                                VStack(spacing: 8) {
                                    Text(dayName(day.date))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Theme.heading)
                                    Image(systemName: WeatherText.symbol(day.condition))
                                        .symbolRenderingMode(.multicolor)
                                        .font(.system(size: 30))
                                        .frame(height: 36)
                                    Text(formatTemperature(day.high))
                                        .lineLimit(1)
                                        .fixedSize() // keep the degree sign on the number's line
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(Theme.text)
                                    Text(formatTemperature(day.low))
                                        .lineLimit(1)
                                        .fixedSize() // keep the degree sign on the number's line
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.secondary)
                                    rain(day)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .frame(minWidth: 96)
                        }
                    }
                    Panel(padding: 16) {
                        VStack(spacing: 12) {
                            ForEach(hub.forecast.prefix(5)) { day in
                                HStack(spacing: 12) {
                                    Text(dayName(day.date))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Theme.heading)
                                        .frame(width: 52, alignment: .leading)
                                    Image(systemName: WeatherText.symbol(day.condition))
                                        .symbolRenderingMode(.multicolor)
                                        .font(.system(size: 22))
                                        .frame(width: 32)
                                    rain(day)
                                    Spacer(minLength: 4)
                                    Text(formatTemperature(day.low))
                                        .lineLimit(1)
                                        .fixedSize() // keep the degree sign on the number's line
                                        .foregroundStyle(Theme.secondary)
                                    Text(formatTemperature(day.high))
                                        .lineLimit(1)
                                        .fixedSize() // keep the degree sign on the number's line
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(Theme.text)
                                }
                            }
                        }
                    }
                }
            }
            Text(hub.weatherIsNWS
                 ? "From the National Weather Service station \(weather.name.split(separator: " ").last.map(String.init) ?? ""). Days pair the daytime high with that night's low."
                 : "From the hub's weather service (\(weather.name)). The National Weather Service isn't on the hub.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
        } else {
            NotConnectedNote(
                title: "No weather on the hub",
                detail: "Add the National Weather Service on the hub to see Powell's weather here."
            )
        }
    }
}

// MARK: Cameras

struct CamerasScreen: View {
    @Environment(HubStore.self) private var hub
    /// Every camera that can stream goes live when the screen opens
    /// (Brian, 2026-12-28), and stops when he leaves it.
    @State private var watching: Set<String> = []
    /// Shown for a minute after someone presses the doorbell.
    @State private var ringBanner = false

    var body: some View {
        content
            .onAppear {
                watching = Set(hub.cameras.filter { hub.liveOnlyCameras.contains($0.entityId) && !$0.isOffline }.map(\.entityId))
                answer(hub.doorbellRing)
            }
            .onDisappear { watching = [] }
            // The hub's camera list can arrive after the screen opens.
            .onChange(of: hub.liveOnlyCameras) { old, new in
                watching.formUnion(hub.cameras.filter { new.subtracting(old).contains($0.entityId) && !$0.isOffline }.map(\.entityId))
            }
            .onChange(of: hub.doorbellRing) { _, ring in answer(ring) }
    }

    /// Starts the doorbell's live view and shows the banner for a recent press.
    private func answer(_ ring: HubStore.DoorbellRing?) {
        guard let ring, Date().timeIntervalSince(ring.at) < 60 else { return }
        if let camera = ring.camera, hub.liveOnlyCameras.contains(camera) { watching.insert(camera) }
        ringBanner = true
        Task {
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            if hub.doorbellRing == ring { ringBanner = false }
        }
    }

    @ViewBuilder
    private var content: some View {
        let cameras = hub.cameras
        if ringBanner {
            HStack(spacing: 10) {
                Image(systemName: "bell.fill")
                Text(hub.doorbellRing?.atGarage == true ? "Someone's at the garage keypad" : "Someone's at the front door").font(.headline)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Theme.warm.opacity(0.18), in: Capsule())
            .foregroundStyle(Theme.warm)
            .padding(.bottom, 4)
        }
        if cameras.isEmpty {
            NotConnectedNote(
                title: "No cameras connected yet",
                detail: "Cameras will appear here once they're hooked up to the hub."
            )
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: Theme.gap)], spacing: Theme.gap) {
                ForEach(cameras) { camera in
                    VStack(alignment: .leading, spacing: 8) {
                        if watching.contains(camera.entityId) {
                            CameraLiveView(entity: camera)
                        } else {
                            Button {
                                if hub.liveOnlyCameras.contains(camera.entityId) && !camera.isOffline { watching.insert(camera.entityId) }
                            } label: {
                                CameraPicture(entity: camera, refreshSeconds: 10)
                            }
                            .buttonStyle(.plain)
                            .disabled(!hub.liveOnlyCameras.contains(camera.entityId) || camera.isOffline)
                        }
                        HStack {
                            Text(camera.name).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text)
                            if camera.isOffline { OfflineBadge() }
                            Spacer()
                            if watching.contains(camera.entityId) {
                                Button("Stop") { watching.remove(camera.entityId) }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }
            Text(cameras.contains(where: { hub.liveOnlyCameras.contains($0.entityId) })
                 ? "Live while this screen is open; leaving it stops the video. Live video uses the battery cameras' charge faster. Cameras without live video refresh every 10 seconds."
                 : "Pictures refresh every 10 seconds.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: Calendar

struct CalendarScreen: View {
    @Environment(HubStore.self) private var hub
    @State private var selected = Calendar.current.startOfDay(for: Date())

    /// Moves to the first of the next or previous month, or to today in this one.
    private func step(_ months: Int) {
        let calendar = Calendar.current
        guard let moved = calendar.date(byAdding: .month, value: months, to: selected),
              let first = calendar.dateInterval(of: .month, for: moved)?.start else { return }
        selected = calendar.isDate(first, equalTo: Date(), toGranularity: .month) ? calendar.startOfDay(for: Date()) : first
    }

    var body: some View {
        if hub.list("calendar").isEmpty {
            WaitingNote(empty: "No calendars found in the hub.")
        } else if hub.calendarsUnavailable {
            NotConnectedNote(
                title: "Calendar is paused on the hub",
                detail: "The hub's iCloud calendar connection drops now and then and usually comes back on its own. Events return here by themselves as soon as it does."
            )
        } else if !hub.calendarLoaded {
            WaitingNote(empty: "Loading the calendar…")
        } else {
            HStack {
                RoundButton(symbol: "chevron.left", label: "Previous month", size: 36) { step(-1) }
                    .disabled(Calendar.current.isDate(selected, equalTo: Date(), toGranularity: .month))
                Text(selected.formatted(.dateTime.month(.wide).year()))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity)
                RoundButton(symbol: "chevron.right", label: "Next month", size: 36) { step(1) }
                    .disabled(!Calendar.current.isDate(selected, equalTo: Date(), toGranularity: .month))
            }
            Panel(padding: 14) {
                MonthDots(selected: $selected, events: hub.upcomingEvents, cellHeight: 46)
            }
            .frame(maxWidth: 640)
            Panel(padding: 14) {
                DayEventList(day: selected,
                             events: hub.upcomingEvents.filter { Calendar.current.isDate($0.start, inSameDayAs: selected) })
            }
            .frame(maxWidth: 640)
        }
        Text("View only · add events in Apple Calendar")
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
    }
}

// MARK: Family

struct FamilyScreen: View {
    @Environment(HubStore.self) private var hub
    /// The map's view: everyone at first, or one person after their name is tapped.
    @State private var camera: MapCameraPosition?
    /// Who the map is zoomed in on, if anyone.
    @State private var focused: String?
    /// Bumped when the map stops moving, so bubbles re-check what they'd cover.
    @State private var cameraTick = 0
    struct PinGroup: Identifiable {
        let id: String
        let coordinate: CLLocationCoordinate2D
        let members: [HubEntity]
    }

    /// Puts everyone at the same place into one group: the same named place
    /// in the hub (such as home), or within 150 m of each other. The group's
    /// bubble points at the first member's exact spot.
    static func groups(_ located: [HubEntity]) -> [PinGroup] {
        var groups: [(spot: CLLocation, zone: String?, members: [HubEntity])] = []
        for entity in located {
            guard let point = coordinate(entity) else { continue }
            let here = CLLocation(latitude: point.latitude, longitude: point.longitude)
            let zone = ["not_home", "unknown", "unavailable", ""].contains(entity.state) ? nil : entity.state
            if let index = groups.firstIndex(where: { ($0.zone != nil && $0.zone == zone) || $0.spot.distance(from: here) <= 150 }) {
                groups[index].members.append(entity)
            } else {
                groups.append((here, zone, [entity]))
            }
        }
        return groups.map { group in
            PinGroup(id: group.members.map(\.entityId).joined(separator: "+"),
                     coordinate: group.spot.coordinate,
                     members: group.members)
        }
    }

    private static func coordinate(_ entity: HubEntity) -> CLLocationCoordinate2D? {
        guard let lat = entity["latitude"]?.double, let lon = entity["longitude"]?.double else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    /// Tapping a name zooms the map to that person; tapping it again shows everyone.
    private func focus(on entity: HubEntity, everyone located: [HubEntity]) {
        withAnimation(.easeInOut(duration: 0.6)) {
            if focused == entity.entityId || Self.coordinate(entity) == nil {
                focused = nil
                camera = .region(FamilyList.mapRegion(located))
            } else if let spot = Self.coordinate(entity) {
                focused = entity.entityId
                camera = .region(MKCoordinateRegion(center: spot, latitudinalMeters: 800, longitudinalMeters: 800))
            }
        }
    }

    var body: some View {
        let people = FamilyList.people(hub)
        let pets = FamilyList.pets(hub)
        let located = (people + pets).filter { $0["latitude"]?.double != nil && $0["longitude"]?.double != nil }
        if hub.iCloudNeedsSignIn {
            Panel {
                VStack(alignment: .leading, spacing: 8) {
                    Label("iCloud needs signing in again", systemImage: "exclamationmark.triangle")
                        .font(.headline)
                        .foregroundStyle(Theme.warm)
                    Text("Apple signed the hub out of iCloud, so these places are where everyone was last seen. In the Home Assistant app, open Settings, then Devices & services, and choose Reconfigure on the iCloud card. Enter the Apple password, then the code Apple shows on your iPhone.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
            }
        }
        if !located.isEmpty {
            GeometryReader { geo in
            MapReader { proxy in
            let groups = Self.groups(located)
            Map(position: Binding(
                get: { camera ?? .region(FamilyList.mapRegion(located)) },
                set: { camera = $0 }
            )) {
                ForEach(groups) { group in
                    let placement = cameraTick >= 0 ? FamilyMarker.placement(group, among: groups, proxy: proxy, mapSize: geo.size, compact: false) : .init()
                    Annotation("", coordinate: group.coordinate, anchor: FamilyMarker.anchor(group, placement)) {
                        FamilyMarker(
                            group: group,
                            pets: pets,
                            place: pets.contains(group.members[0])
                                ? FamilyList.whereabouts(group.members[0], isPet: true)
                                : FamilyList.whereabouts(group.members[0]),
                            focused: focused,
                            placement: placement,
                            compact: false
                        )
                        .onTapGesture { focus(on: group.members[0], everyone: located) }
                    }
                }
            }
            .onMapCameraChange(frequency: .onEnd) { _ in cameraTick += 1 }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            }
            }
            .frame(height: 360)
            .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if focused != nil {
                    Button {
                        withAnimation(.easeInOut(duration: 0.6)) {
                            focused = nil
                            camera = .region(FamilyList.mapRegion(located))
                        }
                    } label: {
                        Label("Show everyone", systemImage: "person.3.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                }
            }
        }
        if people.isEmpty && pets.isEmpty {
            WaitingNote(empty: "No family members found in the hub.")
        }
        ForEach(people) { person in
            Button { focus(on: person, everyone: located) } label: { Panel {
                HStack {
                    Circle()
                        .fill(FamilyList.isHome(person) ? Theme.good : Theme.secondary.opacity(0.5))
                        .frame(width: 12, height: 12)
                    Text(FamilyList.personName(person)).foregroundStyle(Theme.text)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(FamilyList.whereabouts(person)).foregroundStyle(Theme.text)
                        if let changed = person.lastChanged {
                            Text("since \(changed.relativeText)").font(.caption).foregroundStyle(Theme.secondary)
                        }
                    }
                    if Self.coordinate(person) != nil {
                        Image(systemName: focused == person.entityId ? "scope" : "location")
                            .foregroundStyle(focused == person.entityId ? Theme.accent : Theme.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .overlay(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .stroke(Theme.accent, lineWidth: focused == person.entityId ? 2 : 0)
            ) }
            .buttonStyle(.plain)
        }
        if pets.isEmpty {
            NotConnectedNote(
                title: "Fi collar isn't connected yet",
                detail: "The dog's location will appear on the map once the Fi collar is hooked up to the hub."
            )
        } else {
            ForEach(pets) { pet in
                PetPanel(pet: pet)
                    .contentShape(Rectangle())
                    .onTapGesture { focus(on: pet, everyone: located) }
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                            .stroke(Theme.accent, lineWidth: focused == pet.entityId ? 2 : 0)
                            .allowsHitTesting(false)
                    )
            }
        }
        Text("Anyone you follow only in Find My's People tab can't be shown yet.")
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
            // Re-ask on opening, so the iCloud warning clears soon after signing in.
            .task { await hub.checkICloudSignIn() }
    }
}

/// Option A from the Family map mockups (Brian, 2026-12-04): one rounded
/// bubble per place holding everyone there, the place name under them, and
/// a point aimed at a glowing dot on the exact spot.
struct PlaceBubble: View {
    let members: [HubEntity]
    let pets: [HubEntity]
    let place: String
    let focused: String?
    /// Hangs under the spot (point up) when above it would cover someone.
    var below = false
    /// Sideways shift of the panel so it clears a neighbour; the point stays on the spot.
    var shift: CGFloat = 0
    /// Smaller faces and names for the board's Family tile.
    var compact = false

    private static let fill = Color(red: 28 / 255, green: 38 / 255, blue: 50 / 255).opacity(0.95)

    var body: some View {
        VStack(spacing: 0) {
            if below {
                spot.padding(.bottom, 1)
                BubbleTail().rotation(.degrees(180)).fill(Self.fill).frame(width: compact ? 12 : 18, height: compact ? 8 : 12)
                panel.offset(x: shift)
            } else {
                panel.offset(x: shift)
                BubbleTail().fill(Self.fill).frame(width: compact ? 12 : 18, height: compact ? 8 : 12)
                spot.padding(.top, 1)
            }
        }
        .offset(y: below ? -(compact ? 3.5 : 5) : (compact ? 3.5 : 5)) // centres the dot on the location
        .accessibilityElement(children: .combine)
        .accessibilityLabel(members.map { pets.contains($0) ? FamilyList.petName($0) : FamilyList.personName($0) }.joined(separator: ", ") + ", " + place)
    }

    // The exact spot.
    private var spot: some View {
        Circle()
            .fill(Theme.accent)
            .frame(width: compact ? 7 : 10, height: compact ? 7 : 10)
            .shadow(color: Theme.accent.opacity(0.9), radius: compact ? 3 : 5)
    }

    private var panel: some View {
            Group {
                if compact {
                    // Board tile: each face sits centred over its own name.
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(members) { entity in
                            VStack(spacing: 2) {
                                FamilyPin(entity: entity, isPet: pets.contains(entity), focused: focused == entity.entityId, size: 20)
                                Text(pets.contains(entity) ? FamilyList.petName(entity) : FamilyList.personName(entity))
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Color(hex: 0xC9D6E3))
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                        }
                    }
                } else {
                    VStack(spacing: 5) {
                        HStack(spacing: 6) {
                            ForEach(members) { entity in
                                FamilyPin(entity: entity, isPet: pets.contains(entity), focused: focused == entity.entityId, size: 32)
                            }
                        }
                        Text(place)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xC9D6E3))
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, compact ? 6 : 10)
            .padding(.vertical, compact ? 4 : 8)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(red: 28 / 255, green: 38 / 255, blue: 50 / 255).opacity(0.95))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
    }
}

/// What a place shows on a Family map: one face for someone alone, or a
/// bubble for two or more, placed so it doesn't cover anyone else.
struct FamilyMarker: View {
    let group: FamilyScreen.PinGroup
    let pets: [HubEntity]
    let place: String
    let focused: String?
    let placement: Placement
    let compact: Bool

    var body: some View {
        if group.members.count == 1 {
            let entity = group.members[0]
            if compact {
                // Board tile: the name is drawn under the face so the map
                // can't hide it behind a neighbour's label.
                VStack(spacing: 1) {
                    FamilyPin(entity: entity, isPet: pets.contains(entity), focused: false, size: 20)
                        .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
                    Text(pets.contains(entity) ? FamilyList.petName(entity) : FamilyList.personName(entity))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .shadow(color: .black.opacity(0.8), radius: 2)
                        .lineLimit(1)
                        .fixedSize()
                }
                .offset(y: 6.5) // keeps the face, not the whole stack, centred on the spot
            } else {
                FamilyPin(entity: entity, isPet: pets.contains(entity), focused: focused == entity.entityId, size: 32)
                    .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
            }
        } else {
            PlaceBubble(members: group.members, pets: pets, place: place, focused: focused, below: placement.below, shift: placement.shift, compact: compact)
        }
    }

    static func anchor(_ group: FamilyScreen.PinGroup, _ placement: Placement) -> UnitPoint {
        group.members.count == 1 ? .center : (placement.below ? .top : .bottom)
    }

    /// Roughly how much room a bubble takes on screen, in points.
    private static func bubbleSize(_ group: FamilyScreen.PinGroup, compact: Bool) -> CGSize {
        let face: CGFloat = compact ? 20 : 32
        let gap: CGFloat = compact ? 3 : 6
        let width = compact
            // Each column is as wide as its name (about 5.5 pt a letter at 9 pt).
            ? group.members.reduce(CGFloat(12)) { total, entity in
                total + max(face, CGFloat(FamilyList.personName(entity).count) * 5.5) + 8
            }
            : CGFloat(group.members.count) * (face + gap) + 20
        let height = face + (compact ? 26 : 43)
        return CGSize(width: max(width, compact ? 60 : 110), height: height)
    }

    /// Where a bubble sits around its spot: above or below, and shifted
    /// left or right (its point stays on the spot).
    struct Placement: Equatable {
        var below = false
        /// Sideways shift of the bubble, in points (negative is left).
        var shift: CGFloat = 0
    }

    /// Tries the bubble above, below, and shifted to either side, and picks
    /// the spot where it covers the least of everyone else on screen.
    static func placement(_ group: FamilyScreen.PinGroup, among groups: [FamilyScreen.PinGroup], proxy: MapProxy, mapSize: CGSize, compact: Bool) -> Placement {
        guard group.members.count > 1, let here = proxy.convert(group.coordinate, to: .local) else { return Placement() }
        let size = bubbleSize(group, compact: compact)
        let face: CGFloat = compact ? 24 : 38
        // Everyone else, as rectangles: lone faces sit on their spot; other
        // bubbles are counted where they'd stand by default (above).
        let others: [CGRect] = groups.compactMap { other in
            guard other.id != group.id, let there = proxy.convert(other.coordinate, to: .local) else { return nil }
            if other.members.count == 1 {
                return CGRect(x: there.x - face / 2, y: there.y - face / 2, width: face, height: face)
            }
            let otherSize = bubbleSize(other, compact: compact)
            return CGRect(x: there.x - otherSize.width / 2, y: there.y - otherSize.height, width: otherSize.width, height: otherSize.height)
        }
        func covered(_ option: Placement) -> CGFloat {
            let rect = CGRect(x: here.x - size.width / 2 + option.shift,
                              y: option.below ? here.y : here.y - size.height,
                              width: size.width, height: size.height)
            let covering = others.reduce(CGFloat(0)) { total, other in
                let overlap = rect.intersection(other)
                return total + (overlap.isNull ? 0 : overlap.width * overlap.height)
            }
            // Any part off the map (or over the Maps logo and Legal link at
            // the bottom) counts double, so short maps keep bubbles inside.
            let inside = CGRect(x: 0, y: 0, width: mapSize.width, height: max(0, mapSize.height - 24))
            let shown = rect.intersection(inside)
            let offMap = rect.width * rect.height - (shown.isNull ? 0 : shown.width * shown.height)
            return covering + offMap * 2
        }
        let side = max(0, size.width / 2 - (compact ? 14 : 22))
        let options = [Placement(), Placement(below: true),
                       Placement(shift: -side), Placement(shift: side),
                       Placement(below: true, shift: -side), Placement(below: true, shift: side)]
        // The plain spot above wins ties, so bubbles only move when they must.
        return options.min { covered($0) < covered($1) - 0.5 } ?? Placement()
    }
}

struct BubbleTail: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// One person's or pet's face in a place bubble: their initial, or a paw.
struct FamilyPin: View {
    let entity: HubEntity
    let isPet: Bool
    let focused: Bool
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            Circle()
                .fill(isPet ? Theme.warm : Theme.accent)
                .frame(width: size, height: size)
                .overlay(Circle().stroke(focused ? Theme.text : Color.white.opacity(0.85), lineWidth: focused ? 3 : 2))
            if isPet {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: size * 0.44, weight: .bold))
                    .foregroundStyle(Theme.ground)
            } else {
                Text(String(FamilyList.personName(entity).prefix(1)))
                    .font(.system(size: size * 0.47, weight: .bold))
                    .foregroundStyle(Theme.ground)
            }
        }
    }
}

struct PetPanel: View {
    @Environment(HubStore.self) private var hub
    let pet: HubEntity

    var body: some View {
        let battery = FamilyList.petSensor(hub, pet: pet, matching: ["battery"])
        let activity = FamilyList.petSensor(hub, pet: pet, matching: ["activity"])
        let steps = FamilyList.petSensor(hub, pet: pet, matching: ["daily_steps", "steps"])
        Panel(padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "pawprint.fill")
                        .font(.title2)
                        .foregroundStyle(Theme.warm)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(FamilyList.petName(pet)).font(.headline).foregroundStyle(Theme.text)
                        Text(FamilyList.whereabouts(pet, isPet: true))
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondary)
                    }
                    if pet.isOffline { OfflineBadge() }
                    Spacer()
                    if let changed = pet.lastChanged {
                        Text("since \(changed.relativeText)").font(.caption).foregroundStyle(Theme.secondary)
                    }
                }
                // Side by side when they fit, stacked on a phone.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 24) { facts(activity, steps, battery) }
                    VStack(alignment: .leading, spacing: 6) { facts(activity, steps, battery) }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.text)
            }
        }
    }

    @ViewBuilder
    private func facts(_ activity: HubEntity?, _ steps: HubEntity?, _ battery: HubEntity?) -> some View {
        if let activity, !activity.isOffline {
            Label(activity.state.capitalized, systemImage: "figure.walk")
        }
        if let steps, !steps.isOffline {
            Label("\(steps.state) steps", systemImage: "shoeprints.fill")
        }
        if let battery, !battery.isOffline {
            Label("Collar \(battery.state)%", systemImage: "battery.75percent")
        }
    }
}

extension FamilyList {
    /// Fits everyone on the map, but never closer than about two miles
    /// across, so a single dot still shows the neighborhood around it.
    static func mapRegion(_ entities: [HubEntity]) -> MKCoordinateRegion {
        let lats = entities.compactMap { $0["latitude"]?.double }
        let lons = entities.compactMap { $0["longitude"]?.double }
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else {
            return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 40.16, longitude: -83.08),
                                      span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03))
        }
        // Place bubbles stand above their spot, so leave more room at the
        // top (35%) than at the bottom (15%) or the northernmost bubble is cut off.
        let latSpan = max(0.03, (maxLat - minLat) * 2)
        let center = CLLocationCoordinate2D(latitude: minLat + latSpan * 0.35,
                                            longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: latSpan,
                                    longitudeDelta: max(0.03, (maxLon - minLon) * 1.4))
        return MKCoordinateRegion(center: center, span: span)
    }
}
