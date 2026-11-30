import SwiftUI

/// The dark look from the approved mockups.
enum Theme {
    static let ground = Color(hex: 0x0F151C)
    static let tile = Color(hex: 0x1A222C)
    static let raised = Color(hex: 0x253040)
    static let accent = Color(hex: 0x5BB8F5)
    static let text = Color(hex: 0xF2F5F8)
    static let secondary = Color(hex: 0x9FB0C0)
    static let warm = Color(hex: 0xF5A65B)
    static let good = Color(hex: 0x6FD39B)
    static let alert = Color(hex: 0xF28B82)

    static let corner: CGFloat = 20
    static let gap: CGFloat = 14
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// The twelve areas of the board, in the order of the approved iPad layout.
enum Area: String, CaseIterable, Identifiable, Hashable {
    case climate, security, lights, weather, cameras, media, sprinklers, calendar, cars, family, news, more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .climate: return "Climate"
        case .security: return "Security"
        case .lights: return "Lights and switches"
        case .weather: return "Weather"
        case .cameras: return "Cameras"
        case .media: return "TVs and Sonos"
        case .sprinklers: return "Sprinklers"
        case .calendar: return "Family calendar"
        case .cars: return "Cars"
        case .family: return "Family and dog"
        case .news: return "News"
        case .more: return "Garage · Fridge · Stove"
        }
    }

    var symbol: String {
        switch self {
        case .climate: return "thermometer.medium"
        case .security: return "shield.lefthalf.filled"
        case .lights: return "lightbulb"
        case .weather: return "cloud.sun"
        case .cameras: return "video"
        case .media: return "tv"
        case .sprinklers: return "drop"
        case .calendar: return "calendar"
        case .cars: return "car.2"
        case .family: return "person.2"
        case .news: return "newspaper"
        case .more: return "ellipsis.circle"
        }
    }

    /// Lights, cameras and news get double-width tiles, per the design.
    var span: Int {
        switch self {
        case .lights, .cameras, .news: return 2
        default: return 1
        }
    }
}

struct Panel<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }
}

/// Shown wherever a device isn't hooked up to the hub yet, instead of made-up data.
struct NotConnectedNote: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "link.badge.plus")
                .font(.title3)
                .foregroundStyle(Theme.warm)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(Theme.text)
                Text(detail).font(.subheadline).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct OfflineBadge: View {
    var body: some View {
        Text("Offline")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Theme.alert.opacity(0.2), in: Capsule())
            .foregroundStyle(Theme.alert)
    }
}

/// A round control button used across the screens.
struct RoundButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 52
    var tint: Color = Theme.raised
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .semibold))
                .frame(width: size, height: size)
                .background(tint, in: Circle())
                .foregroundStyle(Theme.text)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

extension Date {
    var relativeText: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: self, relativeTo: Date())
    }
}

func formatTemperature(_ value: Double?) -> String {
    guard let value else { return "--" }
    return "\(Int(value.rounded()))°"
}
