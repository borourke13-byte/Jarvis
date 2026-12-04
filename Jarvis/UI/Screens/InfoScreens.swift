import SwiftUI
import MapKit

// MARK: Weather

/// The weather symbol, temperature and condition.
struct WeatherNow: View {
    let weather: HubEntity
    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: WeatherText.symbol(weather.state))
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 56))
            VStack(alignment: .leading, spacing: 4) {
                Text(formatTemperature(weather["temperature"]?.double))
                    .font(.system(size: 54, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.text)
                Text(WeatherText.condition(weather.state))
                    .font(.title3)
                    .foregroundStyle(Theme.secondary)
            }
        }
    }
}

/// Feels-like, wind and humidity.
struct WeatherDetails: View {
    let weather: HubEntity
    let alignment: HorizontalAlignment
    var body: some View {
        VStack(alignment: alignment, spacing: 8) {
            if let feels = weather["apparent_temperature"]?.double {
                Label("Feels like \(formatTemperature(feels))", systemImage: "thermometer.medium")
            }
            if let wind = weather["wind_speed"]?.double {
                Label("Wind \(Int(wind.rounded())) \(weather["wind_speed_unit"]?.string ?? "")", systemImage: "wind")
            }
            if let humidity = weather["humidity"]?.double {
                Label("\(Int(humidity))% humidity", systemImage: "humidity")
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
        if let weather = hub.list("weather").first {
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
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(Theme.text)
                                    Text(formatTemperature(day.low))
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
                                        .foregroundStyle(Theme.secondary)
                                    Text(formatTemperature(day.high))
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(Theme.text)
                                }
                            }
                        }
                    }
                }
            }
            Text("From the hub's built-in weather service (\(weather.name)). A weather source hasn't been chosen for Jarvis yet.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
        } else {
            NotConnectedNote(
                title: "No weather source yet",
                detail: "A weather source for Powell and other places hasn't been chosen yet."
            )
        }
    }
}

// MARK: Cameras

struct CamerasScreen: View {
    @Environment(HubStore.self) private var hub
    /// Only one live stream at a time, to spare the battery cameras.
    @State private var watching: String?

    var body: some View {
        let cameras = hub.list("camera")
        if cameras.isEmpty {
            NotConnectedNote(
                title: "No cameras connected yet",
                detail: "Cameras will appear here once they're hooked up to the hub."
            )
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: Theme.gap)], spacing: Theme.gap) {
                ForEach(cameras) { camera in
                    VStack(alignment: .leading, spacing: 8) {
                        if watching == camera.entityId {
                            CameraLiveView(entity: camera)
                        } else {
                            Button {
                                if hub.liveOnlyCameras.contains(camera.entityId) && !camera.isOffline { watching = camera.entityId }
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
                            if watching == camera.entityId {
                                Button("Stop") { watching = nil }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }
            Text(cameras.contains(where: { hub.liveOnlyCameras.contains($0.entityId) })
                 ? "Tap a camera to watch it live. One at a time, to save the battery cameras' charge."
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
        if !located.isEmpty {
            Map(position: Binding(
                get: { camera ?? .region(FamilyList.mapRegion(located)) },
                set: { camera = $0 }
            )) {
                ForEach(Self.groups(located)) { group in
                    // Someone alone is just their face on the spot; a bubble
                    // only gathers two or more at one place (Brian, 2026-12-04).
                    let alone = group.members.count == 1
                    Annotation("", coordinate: group.coordinate, anchor: alone ? .center : .bottom) {
                        if alone {
                            FamilyPin(entity: group.members[0], isPet: pets.contains(group.members[0]), focused: focused == group.members[0].entityId)
                                .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
                                .onTapGesture { focus(on: group.members[0], everyone: located) }
                        } else {
                        PlaceBubble(
                            members: group.members,
                            pets: pets,
                            place: pets.contains(group.members[0])
                                ? FamilyList.whereabouts(group.members[0], isPet: true)
                                : FamilyList.whereabouts(group.members[0]),
                            focused: focused
                        )
                        .onTapGesture { focus(on: group.members[0], everyone: located) }
                        }
                    }
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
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

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    ForEach(members) { entity in
                        FamilyPin(entity: entity, isPet: pets.contains(entity), focused: focused == entity.entityId)
                    }
                }
                Text(place)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(hex: 0xC9D6E3))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(red: 28 / 255, green: 38 / 255, blue: 50 / 255).opacity(0.95))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
            BubbleTail()
                .fill(Color(red: 28 / 255, green: 38 / 255, blue: 50 / 255).opacity(0.95))
                .frame(width: 18, height: 12)
            // The exact spot.
            Circle()
                .fill(Theme.accent)
                .frame(width: 10, height: 10)
                .shadow(color: Theme.accent.opacity(0.9), radius: 5)
                .padding(.top, 1)
        }
        .offset(y: 5) // centres the dot, not its bottom edge, on the location
        .accessibilityElement(children: .combine)
        .accessibilityLabel(members.map { pets.contains($0) ? FamilyList.petName($0) : FamilyList.personName($0) }.joined(separator: ", ") + ", " + place)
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

    var body: some View {
        ZStack {
            Circle()
                .fill(isPet ? Theme.warm : Theme.accent)
                .frame(width: 32, height: 32)
                .overlay(Circle().stroke(focused ? Theme.text : Color.white.opacity(0.85), lineWidth: focused ? 3 : 2))
            if isPet {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.ground)
            } else {
                Text(String(FamilyList.personName(entity).prefix(1)))
                    .font(.system(size: 15, weight: .bold))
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
