import SwiftUI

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
                    .foregroundStyle(Theme.accent)
                Text(area.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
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
        .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .onTapGesture { if !editing { open(area) } }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open \(area.title)") { open(area) }
    }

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
        case .cars: QuietTile(text: "Not connected yet")
        case .family: FamilyTile()
        case .news: QuietTile(text: "News source not chosen yet")
        case .more: QuietTile(text: "Decided later")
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

    var body: some View {
        if let thermostat = hub.list("climate").first {
            HStack(spacing: 16) {
                TemperatureRing(current: thermostat["current_temperature"]?.double,
                                target: thermostat["temperature"]?.double ?? thermostat["target_temp_low"]?.double)
                    .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 4) {
                    if thermostat.isOffline { OfflineBadge() }
                    Text(ClimateText.mode(thermostat))
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                    Text(ClimateText.target(thermostat))
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
            }
        } else {
            QuietTile(text: hub.hasLoaded ? "No thermostat found" : "Waiting for the hub")
        }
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

    var body: some View {
        if let alarm = hub.list("alarm_control_panel").first {
            HStack(spacing: 14) {
                Image(systemName: alarm.state.hasPrefix("armed") ? "lock.shield.fill" : "shield")
                    .font(.system(size: 44))
                    .foregroundStyle(alarm.state.hasPrefix("armed") ? Theme.good : Theme.secondary)
                Text(AlarmText.state(alarm.state))
                    .font(.title3.weight(.semibold))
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
                    .font(.system(size: 40))
                VStack(alignment: .leading, spacing: 2) {
                    Text(formatTemperature(weather["temperature"]?.double))
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.text)
                    Text(WeatherText.condition(weather.state))
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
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

    var body: some View {
        let cameras = hub.list("camera")
        if cameras.isEmpty {
            QuietTile(text: "Nest doorbell and cameras aren't connected yet")
        } else {
            HStack(alignment: .top, spacing: 10) {
                ForEach(cameras.prefix(3)) { camera in
                    CameraPicture(entity: camera, refreshSeconds: 60)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

// MARK: TVs and Sonos

struct MediaTile: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let players = hub.list("media_player")
        if let player = players.first(where: { $0.state == "playing" }) ?? players.first(where: { !$0.isOffline && $0.state != "off" }) {
            VStack(alignment: .leading, spacing: 8) {
                Text(player.name)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(MediaText.nowPlaying(player))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                HStack(spacing: 10) {
                    RoundButton(symbol: player.state == "playing" ? "pause.fill" : "play.fill",
                                label: player.state == "playing" ? "Pause" : "Play", size: 44) {
                        Task { await hub.call("media_player", "media_play_pause", entity: player.entityId) }
                    }
                    RoundButton(symbol: "speaker.minus.fill", label: "Volume down", size: 44) {
                        Task { await hub.call("media_player", "volume_down", entity: player.entityId) }
                    }
                    RoundButton(symbol: "speaker.plus.fill", label: "Volume up", size: 44) {
                        Task { await hub.call("media_player", "volume_up", entity: player.entityId) }
                    }
                }
            }
        } else if players.isEmpty {
            QuietTile(text: hub.hasLoaded ? "No TVs or speakers found" : "Waiting for the hub")
        } else {
            QuietTile(text: "Everything is off")
        }
    }
}

enum MediaText {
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

struct CalendarToday: View {
    let events: [CalendarEvent]

    var body: some View {
        let now = Date()
        let today = events.filter { Calendar.current.isDateInToday($0.start) && ($0.end ?? $0.start) > now }
        VStack(alignment: .leading, spacing: 8) {
            Text("Today")
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.alert)
            if today.isEmpty {
                Text("Nothing else today")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                if let next = events.first(where: { $0.start > now }) {
                    Text("Next: \(next.summary), \(next.start.formatted(.dateTime.weekday(.wide))) \(eventTime(next))")
                        .font(.subheadline)
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                }
            } else {
                ForEach(today.prefix(3)) { event in
                    EventLine(event: event)
                }
                if today.count > 3 {
                    Text("and \(today.count - 3) more")
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                }
            }
        }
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
            VStack(spacing: 3) {
                ForEach(weeks, id: \.self) { week in
                    HStack(alignment: .top, spacing: 3) {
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
            .frame(maxHeight: .infinity)
        }
    }

    private func dayCell(_ day: Date, isToday: Bool, isPast: Bool, startsMonth: Bool, items: [CalendarEvent]) -> some View {
        VStack(spacing: 2) {
            Text(startsMonth ? day.formatted(.dateTime.month(.abbreviated).day()) : day.formatted(.dateTime.day()))
                .font(.caption.weight(isToday || startsMonth ? .bold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isToday ? Theme.ground : (isPast ? Theme.secondary.opacity(0.5) : Theme.text))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(isToday ? Theme.alert : Color.clear, in: Capsule())
            if showTitles {
                ForEach(items.prefix(2)) { event in
                    Text(event.summary)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if items.count > 2 {
                    Text("+\(items.count - 2)")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.secondary)
                }
            } else if !items.isEmpty {
                HStack(spacing: 2) {
                    ForEach(0..<min(items.count, 3), id: \.self) { _ in
                        Circle().fill(Theme.accent).frame(width: 4, height: 4)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.raised.opacity(isPast ? 0.15 : 0.35), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: Family

struct FamilyTile: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let people = FamilyList.people(hub)
        let pets = FamilyList.pets(hub)
        if people.isEmpty && pets.isEmpty {
            QuietTile(text: hub.hasLoaded ? "No family members found" : "Waiting for the hub")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(people.prefix(pets.isEmpty ? 4 : 3)) { person in
                    FamilyRow(entity: person, isPet: false)
                }
                ForEach(pets.prefix(1)) { pet in
                    FamilyRow(entity: pet, isPet: true)
                }
            }
        }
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
