import SwiftUI
import MapKit

// MARK: Weather

struct WeatherScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        if let weather = hub.list("weather").first {
            Panel(padding: 24) {
                HStack(spacing: 24) {
                    Image(systemName: WeatherText.symbol(weather.state))
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 64))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(formatTemperature(weather["temperature"]?.double))
                            .font(.system(size: 60, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.text)
                        Text(WeatherText.condition(weather.state))
                            .font(.title3)
                            .foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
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
            SectionTitle(text: "Radar")
            Panel(padding: 12) {
                RadarLoop()
            }
            if !hub.forecast.isEmpty {
                SectionTitle(text: "Next five days")
                HStack(spacing: Theme.gap) {
                    ForEach(hub.forecast.prefix(5)) { day in
                        Panel(padding: 14) {
                            VStack(spacing: 8) {
                                Text(Calendar.current.isDateInToday(day.date) ? "Today" : day.date.formatted(.dateTime.weekday(.abbreviated)))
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
                                Label("\(Int(day.precipitationChance ?? 0))%", systemImage: "drop.fill")
                                    .font(.caption)
                                    .foregroundStyle(Theme.accent)
                                    .accessibilityLabel("\(Int(day.precipitationChance ?? 0)) percent chance of rain")
                            }
                            .frame(maxWidth: .infinity)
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
    @State private var month = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
    @State private var selected = Calendar.current.startOfDay(for: Date())

    var body: some View {
        if hub.list("calendar").isEmpty {
            WaitingNote(empty: "No calendars found in the hub.")
        } else if hub.calendarsUnavailable {
            NotConnectedNote(
                title: "The hub can't reach the family calendar",
                detail: "The hub reports the iCloud calendar as unavailable, so there are no events to show. Once it's reconnected on the hub, events come back here by themselves."
            )
        } else {
            Panel(padding: 16) {
                MonthGrid(month: $month, selected: $selected, events: hub.upcomingEvents)
            }
            let calendar = Calendar.current
            let items = hub.upcomingEvents.filter { calendar.isDate($0.start, inSameDayAs: selected) }
            SectionTitle(text: calendar.isDateInToday(selected) ? "Today" : selected.formatted(.dateTime.weekday(.wide).month(.wide).day()))
            Panel {
                VStack(alignment: .leading, spacing: 12) {
                    if items.isEmpty {
                        Text(selected > (calendar.date(byAdding: .day, value: 41, to: calendar.startOfDay(for: Date())) ?? Date())
                             ? "Jarvis reads six weeks ahead, so this day isn't loaded."
                             : "Nothing on this day.")
                            .foregroundStyle(Theme.secondary)
                    }
                    ForEach(items) { event in
                        HStack(alignment: .top, spacing: 14) {
                            Text(event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 80, alignment: .leading)
                            RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.summary).font(.headline).foregroundStyle(Theme.text)
                                if !event.isAllDay, let end = event.end {
                                    Text("until \(end.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption).foregroundStyle(Theme.secondary)
                                }
                                if let location = event.location, !location.isEmpty {
                                    Label(location, systemImage: "mappin").font(.caption).foregroundStyle(Theme.secondary)
                                }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        Text("View only. The hub can read your Apple calendars but can't add or change events.")
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
    }
}

/// A month laid out like a wall calendar. Tap a day to see its events.
struct MonthGrid: View {
    @Binding var month: Date
    @Binding var selected: Date
    let events: [CalendarEvent]

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let firstShown = calendar.dateInterval(of: .weekOfYear, for: month)?.start ?? month
        let days = (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: firstShown) }
        let weeks = stride(from: 0, to: 42, by: 7).map { Array(days[$0..<$0 + 7]) }
            // Drop a sixth row that belongs entirely to the next month.
            .filter { calendar.isDate($0[0], equalTo: month, toGranularity: .month) || calendar.isDate($0[6], equalTo: month, toGranularity: .month) }
        let symbols = calendar.shortStandaloneWeekdaySymbols
        let ordered = Array(symbols[(calendar.firstWeekday - 1)...] + symbols[..<(calendar.firstWeekday - 1)])
        let thisMonth = calendar.dateInterval(of: .month, for: today)?.start ?? today
        VStack(spacing: 10) {
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Theme.text)
                Spacer()
                RoundButton(symbol: "chevron.left", label: "Previous month", size: 36) { step(-1) }
                    .disabled(month <= thisMonth)
                Button("Today") {
                    month = thisMonth
                    selected = today
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(Theme.raised, in: Capsule())
                .foregroundStyle(Theme.text)
                RoundButton(symbol: "chevron.right", label: "Next month", size: 36) { step(1) }
                    .disabled(month > thisMonth)
            }
            HStack(spacing: 1) {
                ForEach(Array(ordered.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol.uppercased())
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            VStack(spacing: 1) {
                ForEach(weeks, id: \.self) { week in
                    HStack(spacing: 1) {
                        ForEach(week, id: \.self) { day in
                            cell(day,
                                 inMonth: calendar.isDate(day, equalTo: month, toGranularity: .month),
                                 isToday: calendar.isDate(day, inSameDayAs: today),
                                 isSelected: calendar.isDate(day, inSameDayAs: selected),
                                 items: events.filter { calendar.isDate($0.start, inSameDayAs: day) })
                        }
                    }
                }
            }
            .background(Theme.edge)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func step(_ months: Int) {
        if let next = Calendar.current.date(byAdding: .month, value: months, to: month) { month = next }
    }

    private func cell(_ day: Date, inMonth: Bool, isToday: Bool, isSelected: Bool, items: [CalendarEvent]) -> some View {
        Button {
            selected = day
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(day.formatted(.dateTime.day()))
                    .font(.system(size: 14, weight: isToday ? .bold : .medium))
                    .foregroundStyle(isToday ? .white : (inMonth ? Theme.text : Theme.secondary.opacity(0.45)))
                    .frame(width: 26, height: 26)
                    .background(isToday ? Theme.alert : Color.clear, in: Circle())
                ForEach(items.prefix(3)) { event in
                    Text(event.summary)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.accent.opacity(0.35), in: RoundedRectangle(cornerRadius: 4))
                }
                if items.count > 3 {
                    Text("+\(items.count - 3) more").font(.system(size: 9)).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(4)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
            .background(isSelected ? Theme.accent.opacity(0.18) : (inMonth ? Color(hex: 0x18212B) : Color(hex: 0x111820)))
            .overlay {
                if isSelected { Rectangle().strokeBorder(Theme.accent, lineWidth: 1.5) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide).month(.wide).day())), \(items.count) events")
    }
}

// MARK: Family

struct FamilyScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let people = FamilyList.people(hub)
        let pets = FamilyList.pets(hub)
        let located = (people + pets).filter { $0["latitude"]?.double != nil && $0["longitude"]?.double != nil }
        if !located.isEmpty {
            Map(initialPosition: .region(FamilyList.mapRegion(located))) {
                ForEach(located) { entity in
                    let isPet = pets.contains(entity)
                    Annotation(isPet ? FamilyList.petName(entity) : FamilyList.personName(entity), coordinate: CLLocationCoordinate2D(
                        latitude: entity["latitude"]?.double ?? 0,
                        longitude: entity["longitude"]?.double ?? 0
                    )) {
                        ZStack {
                            Circle()
                                .fill(isPet ? Theme.warm : Theme.accent)
                                .frame(width: isPet ? 26 : 18, height: isPet ? 26 : 18)
                                .overlay(Circle().stroke(.white, lineWidth: 3))
                            if isPet {
                                Image(systemName: "pawprint.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Theme.ground)
                            }
                        }
                    }
                }
            }
            .frame(height: 360)
            .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
        if people.isEmpty && pets.isEmpty {
            WaitingNote(empty: "No family members found in the hub.")
        }
        ForEach(people) { person in
            Panel {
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
                }
            }
        }
        if pets.isEmpty {
            NotConnectedNote(
                title: "Fi collar isn't connected yet",
                detail: "The dog's location will appear on the map once the Fi collar is hooked up to the hub."
            )
        } else {
            ForEach(pets) { pet in
                PetPanel(pet: pet)
            }
        }
        Text("Anyone you follow only in Find My's People tab can't be shown yet.")
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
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
                HStack(spacing: 24) {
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
                .font(.subheadline)
                .foregroundStyle(Theme.text)
            }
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
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.03, (maxLat - minLat) * 1.4),
                                    longitudeDelta: max(0.03, (maxLon - minLon) * 1.4))
        return MKCoordinateRegion(center: center, span: span)
    }
}
