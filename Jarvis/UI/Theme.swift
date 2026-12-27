import SwiftUI

/// The dark "Glow" look Brian picked (tile option A, 2026-12-01): glassy
/// tiles on a near-black ground, each lit softly in the color of its state.
enum Theme {
    static let ground = Color(hex: 0x0A0F15)
    static let tile = Color(hex: 0x1C2632).opacity(0.72)
    /// The faint light edge around each tile.
    static let edge = Color.white.opacity(0.06)
    /// Tile headings.
    static let heading = Color(hex: 0xC9D6E3)
    static let raised = Color(hex: 0x253040)
    static let accent = Color(hex: 0x5BB8F5)
    static let text = Color(hex: 0xF2F5F8)
    static let secondary = Color(hex: 0x9FB0C0)
    static let warm = Color(hex: 0xF7B267)
    static let good = Color(hex: 0x6FD39B)
    static let alert = Color(hex: 0xE8837A)

    static let corner: CGFloat = 22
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
    case climate, security, lights, weather, cameras, media, sprinklers, calendar, cars, family, vacuum, pets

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
        case .cars: return "Garage"
        case .family: return "Family"
        case .vacuum: return "Robot vacuum"
        case .pets: return "Pets"
        }
    }

    /// A shorter title for small tiles, where the full one would be cut off.
    var shortTitle: String {
        switch self {
        case .lights: return "Lights"
        case .media: return "TVs"
        case .calendar: return "Calendar"
        case .vacuum: return "Vacuum"
        default: return title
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
        case .cars: return "door.garage.closed"
        case .family: return "person.2"
        // A robot vacuum (Brian, 2026-12-27: "make it look like a vacuum").
        // That symbol arrived in iOS 18 and macOS 15; older systems get a disc.
        case .vacuum:
            if #available(iOS 18, macOS 15, *) { return "robotic.vacuum" }
            return "circle.circle"
        case .pets: return "pawprint"
        }
    }

    /// Lights and cameras get double-width tiles, per the design.
    var span: Int {
        switch self {
        case .lights, .cameras: return 2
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
            .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).strokeBorder(Theme.edge, lineWidth: 1))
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
