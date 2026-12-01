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
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                    ForEach(lights.prefix(8)) { light in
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

    var body: some View {
        if let weather = hub.list("weather").first {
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
        } else {
            QuietTile(text: "Weather source not chosen yet")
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

struct CalendarTile: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        if let next = hub.upcomingEvents.first(where: { ($0.end ?? $0.start) > Date() }) {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 0) {
                    Text(next.start.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.alert)
                    Text(next.start.formatted(.dateTime.day()))
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.text)
                }
                .frame(width: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(next.summary)
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                    Text(next.isAllDay ? "All day" : next.start.formatted(date: .omitted, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
            }
        } else if hub.list("calendar").isEmpty {
            QuietTile(text: hub.hasLoaded ? "No calendars found" : "Waiting for the hub")
        } else {
            QuietTile(text: "Nothing in the next two weeks")
        }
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
                    .fill(entity.state == "home" ? Theme.good : Theme.secondary.opacity(0.5))
                    .frame(width: 9, height: 9)
            }
            Text(isPet ? FamilyList.petName(entity) : entity.name)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(FamilyList.whereabouts(entity))
                .font(.caption)
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
        }
    }
}

@MainActor
enum FamilyList {
    /// People set up in the hub, or failing that, devices it tracks (not pets).
    static func people(_ hub: HubStore) -> [HubEntity] {
        let people = hub.list("person")
        if !people.isEmpty { return people }
        return hub.list("device_tracker").filter { hub.platforms[$0.entityId] != "tryfi" }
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

    static func whereabouts(_ entity: HubEntity) -> String {
        switch entity.state {
        case "home": return "Home"
        case "not_home": return "Away"
        case "unavailable", "unknown": return "Unknown"
        default: return entity.state
        }
    }
}
