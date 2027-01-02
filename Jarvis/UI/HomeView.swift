import SwiftUI

/// The two home screens (Brian approved the mockup 2026-12-29): the board of
/// cards, or the 3D house. The switch changes it for now; Jarvis opens in the
/// view chosen in Settings, the house unless changed (Brian, 2026-12-31).
enum HomeStyle: String, CaseIterable {
    /// In the order the switch shows them.
    case house, cards

    static let key = "homeStyle"

    static let standard = HomeStyle.house

    /// The view Jarvis opens in on this device.
    static let opensInKey = "homeOpensIn"
    static var opensIn: HomeStyle {
        UserDefaults.standard.string(forKey: opensInKey).flatMap(HomeStyle.init) ?? standard
    }

    /// Goes back to the view this device opens in.
    static func goToOpening() {
        UserDefaults.standard.set(opensIn.rawValue, forKey: key)
    }
}

struct HomeView: View {
    let open: (Area) -> Void
    let openSettings: (() -> Void)?
    @AppStorage(HomeStyle.key) private var style = HomeStyle.standard

    var body: some View {
        switch style {
        case .cards:
            BoardView(open: open, openSettings: openSettings)
        case .house:
            HouseScreen(isHome: true, openArea: open, openSettings: openSettings)
        }
    }
}

/// House or Cards, at the top of both home screens.
struct HomeStyleSwitch: View {
    @AppStorage(HomeStyle.key) private var style = HomeStyle.standard

    var body: some View {
        HStack(spacing: 0) {
            ForEach(HomeStyle.allCases, id: \.self) { item in
                Button { style = item } label: {
                    Text(item == .cards ? "Cards" : "House")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .background { if item == style { Capsule().fill(Theme.accent) } }
                        .foregroundStyle(item == style ? Theme.ground : Theme.text)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item == .cards ? "Cards view" : "House view")
                .accessibilityAddTraits(item == style ? .isSelected : [])
            }
        }
        .padding(3)
        .jarvisGlass(Capsule())
        .fixedSize()
        .sensoryFeedback(.selection, trigger: style)
    }
}

struct HomeSettingsButton: View {
    let openSettings: (() -> Void)?

    @ViewBuilder
    var body: some View {
        if let openSettings {
            RoundButton(symbol: "gearshape", label: "Settings", size: 44, action: openSettings)
                .overlay(alignment: .topTrailing) {
                    // A connection needs attention (details in Settings).
                    if !Connections.shared.problems.isEmpty {
                        Circle().fill(Theme.warm).frame(width: 10, height: 10).offset(x: -2, y: 2)
                            .accessibilityLabel("A connection needs attention")
                    }
                }
        } else {
            #if os(macOS)
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .jarvisGlass(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            #endif
        }
    }
}

/// Along the bottom of House view: the things that have no place in the house.
/// Each opens its own screen.
struct HomeStrip: View {
    @Environment(HubStore.self) private var hub
    let wide: Bool
    let open: (Area) -> Void

    private static let areas: [Area] = [.weather, .calendar, .family, .pets]

    var body: some View {
        if wide {
            HStack(spacing: 10) {
                ForEach(Self.areas) { card($0).frame(maxWidth: .infinity) }
            }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Self.areas) { card($0).frame(width: 164) }
                }
            }
            .scrollClipDisabled()
        }
    }

    private func card(_ area: Area) -> some View {
        let alert = area == .pets && !Pets.haloAlerts(hub).isEmpty
        return Button { open(area) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(area == .calendar ? "Calendar" : area.title)
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                Text(text(area))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(alert ? Theme.alert : Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .padding(.horizontal, 14)
            .background { TileSurface().clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)) }
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.edge, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func text(_ area: Area) -> String {
        guard hub.hasLoaded else { return "Waiting for the hub" }
        switch area {
        case .weather: return weather
        case .calendar: return calendar
        case .family: return family
        case .pets: return pets
        default: return ""
        }
    }

    private var weather: String {
        guard let weather = hub.weatherEntity, let condition = hub.weatherCondition else { return "Not reporting" }
        // "28° - Fog" (Brian, 2026-12-31).
        return "\(formatTemperature(weather["temperature"]?.double)) - \(WeatherText.condition(condition))"
    }

    /// What's on now or next.
    private var calendar: String {
        if hub.list("calendar").isEmpty { return "No calendars found" }
        if hub.calendarsUnavailable { return "Paused on the hub" }
        if !hub.calendarLoaded { return "Loading…" }
        let days = Calendar.current
        let next = hub.upcomingEvents.first { event in
            let end = event.end ?? (event.isAllDay ? days.date(byAdding: .day, value: 1, to: event.start) ?? event.start : event.start)
            return end > Date()
        }
        guard let next else { return "Nothing coming up" }
        let time = next.isAllDay ? nil : next.start.formatted(date: .omitted, time: .shortened)
        let day: String?
        if next.start < Date() || days.isDateInToday(next.start) {
            day = time == nil ? "today" : nil
        } else if days.isDateInTomorrow(next.start) {
            day = "tomorrow"
        } else {
            day = next.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return ([next.summary] + [day, time].compactMap { $0 }).joined(separator: ", ")
    }

    /// Someone whose phone hasn't checked in lately counts as neither.
    private var family: String {
        let people = FamilyList.people(hub)
        guard !people.isEmpty else { return "No one found" }
        let home = people.filter { FamilyList.isHome($0) }.count
        let unsure = people.filter { !FamilyList.isHome($0) && ($0.isOffline || FamilyList.isStale($0)) }.count
        let away = people.count - home - unsure
        var parts = ["\(home) home"]
        if away > 0 { parts.append("\(away) away") }
        if unsure > 0 { parts.append("\(unsure) not sure") }
        return parts.joined(separator: ", ")
    }

    private var pets: String {
        if let alert = Pets.haloAlerts(hub).first { return alert }
        guard let pet = FamilyList.pets(hub).first else { return "No collar found" }
        let name = FamilyList.petName(pet)
        if pet.isOffline { return "\(name) not reporting" }
        return pet.state == "home" ? "\(name) is home" : "\(name) is away"
    }
}
