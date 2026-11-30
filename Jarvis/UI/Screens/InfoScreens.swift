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
                        .font(.system(size: 72))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(formatTemperature(weather["temperature"]?.double))
                            .font(.system(size: 64, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.text)
                        Text(WeatherText.condition(weather.state))
                            .font(.title3)
                            .foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        if let humidity = weather["humidity"]?.double {
                            Label("\(Int(humidity))% humidity", systemImage: "humidity")
                        }
                        if let wind = weather["wind_speed"]?.double {
                            Label("Wind \(Int(wind.rounded())) \(weather["wind_speed_unit"]?.string ?? "")", systemImage: "wind")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                }
            }
            if !hub.forecast.isEmpty {
                SectionTitle(text: "Next days")
                Panel {
                    VStack(spacing: 12) {
                        ForEach(hub.forecast.prefix(7)) { day in
                            HStack {
                                Text(day.date.formatted(.dateTime.weekday(.wide)))
                                    .foregroundStyle(Theme.text)
                                    .frame(width: 120, alignment: .leading)
                                Image(systemName: WeatherText.symbol(day.condition))
                                    .symbolRenderingMode(.multicolor)
                                    .frame(width: 30)
                                if let chance = day.precipitationChance, chance > 0 {
                                    Text("\(Int(chance))%").font(.caption).foregroundStyle(Theme.accent)
                                }
                                Spacer()
                                Text(formatTemperature(day.low)).foregroundStyle(Theme.secondary)
                                Text(formatTemperature(day.high)).foregroundStyle(Theme.text).frame(width: 44, alignment: .trailing)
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

    var body: some View {
        let cameras = hub.list("camera")
        if cameras.isEmpty {
            NotConnectedNote(
                title: "Nest doorbell and cameras aren't connected yet",
                detail: "They need Google's one-time $5 device access fee and the model names. The outdoor camera's battery also needs charging."
            )
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: Theme.gap)], spacing: Theme.gap) {
                ForEach(cameras) { camera in
                    CameraPicture(entity: camera, refreshSeconds: 10)
                }
            }
            Text("Pictures refresh every 10 seconds.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: Calendar

struct CalendarScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let days = Dictionary(grouping: hub.upcomingEvents) { Calendar.current.startOfDay(for: $0.start) }
        if hub.list("calendar").isEmpty {
            WaitingNote(empty: "No calendars found in the hub.")
        } else if days.isEmpty {
            Panel { Text("Nothing in the next two weeks.").foregroundStyle(Theme.secondary) }
        }
        ForEach(days.keys.sorted(), id: \.self) { day in
            SectionTitle(text: day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
            Panel {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(days[day] ?? []) { event in
                        HStack(alignment: .top, spacing: 14) {
                            Text(event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 80, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.summary).foregroundStyle(Theme.text)
                                if let location = event.location, !location.isEmpty {
                                    Text(location).font(.caption).foregroundStyle(Theme.secondary)
                                }
                                Text(event.calendarName).font(.caption).foregroundStyle(Theme.secondary.opacity(0.7))
                            }
                        }
                    }
                }
            }
        }
        Text("View only. The hub can read your Apple calendars but can't add or change events.")
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
    }
}

// MARK: Family and dog

struct FamilyScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let people = FamilyList.people(hub)
        let located = people.filter { $0["latitude"]?.double != nil && $0["longitude"]?.double != nil }
        if !located.isEmpty {
            Map {
                ForEach(located) { person in
                    Annotation(person.name, coordinate: CLLocationCoordinate2D(
                        latitude: person["latitude"]?.double ?? 0,
                        longitude: person["longitude"]?.double ?? 0
                    )) {
                        Circle()
                            .fill(Theme.accent)
                            .frame(width: 18, height: 18)
                            .overlay(Circle().stroke(.white, lineWidth: 3))
                    }
                }
            }
            .frame(height: 360)
            .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
        if people.isEmpty {
            WaitingNote(empty: "No family members found in the hub.")
        }
        ForEach(people) { person in
            Panel {
                HStack {
                    Circle()
                        .fill(person.state == "home" ? Theme.good : Theme.secondary.opacity(0.5))
                        .frame(width: 12, height: 12)
                    Text(person.name).foregroundStyle(Theme.text)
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
        NotConnectedNote(
            title: "Fi collar isn't connected yet",
            detail: "The dog's location will appear on the map once the Fi collar is hooked up to the hub. Anyone you follow only in Find My's People tab can't be shown yet."
        )
    }
}
