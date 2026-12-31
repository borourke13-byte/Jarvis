import SwiftUI

/// Look A, "Glass over dusk" (Brian, 2026-12-28): a dark dusk backdrop with
/// soft colored glows; tiles in a standard frosted material (content layer);
/// Liquid Glass only on controls and navigation, as Apple's HIG asks.
/// Tiles still glow softly in the color of their state (tile option A).
enum Theme {
    static let ground = Color(hex: 0x0B1020)
    /// The tint laid over the frosted material on tiles and panels.
    static let tile = Color(red: 22 / 255, green: 26 / 255, blue: 38 / 255).opacity(0.55)
    /// The faint light edge around each tile.
    static let edge = Color.white.opacity(0.10)
    /// Tile headings.
    static let heading = Color(hex: 0xC9D6E3)
    static let raised = Color(hex: 0x253040)
    static let accent = Color(hex: 0x5BB8F5)
    static let text = Color(hex: 0xF2F5F8)
    static let secondary = Color(hex: 0x9FB0C0)
    static let warm = Color(hex: 0xF7B267)
    static let good = Color(hex: 0x6FD39B)
    static let alert = Color(hex: 0xE8837A)

    static let corner: CGFloat = 26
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

/// The areas of the board, in the order of the approved iPad layout, with
/// the 3D house (2026-12-28) first.
enum Area: String, CaseIterable, Identifiable, Hashable {
    case house, climate, security, lights, weather, cameras, media, sprinklers, calendar, cars, family
    /// Stove and robot vacuum (Brian, 2026-12-31). It was the vacuum's own
    /// tile; the saved name stays so it keeps its place on every board.
    case appliances = "vacuum"
    case pets

    var id: String { rawValue }

    var title: String {
        switch self {
        case .house: return "House"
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
        case .appliances: return "Appliances"
        case .pets: return "Pets"
        }
    }

    /// A shorter title for small tiles, where the full one would be cut off.
    var shortTitle: String {
        switch self {
        case .lights: return "Lights"
        case .media: return "TVs"
        case .calendar: return "Calendar"
        default: return title
        }
    }

    var symbol: String {
        switch self {
        case .house: return "house"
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
        case .appliances: return "oven"
        case .pets: return "pawprint"
        }
    }

    /// Lights, cameras, appliances and the house get double-width tiles, per the design.
    var span: Int {
        switch self {
        case .lights, .cameras, .house, .appliances: return 2
        default: return 1
        }
    }

    /// Rows a new tile starts with: the Appliances pictures need two.
    var rows: Int { self == .appliances ? 2 : 1 }
}

struct Panel<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { TileSurface().clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)) }
            .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).strokeBorder(Theme.edge, lineWidth: 1))
    }
}

/// The dusk behind everything: deep blue with a blue glow top left, rose on
/// the right and warm orange at the bottom (Look A).
struct DuskBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { geometry in
            let size = max(geometry.size.width, geometry.size.height)
            ZStack {
                Theme.ground
                if !reduceTransparency {
                    RadialGradient(colors: [Color(hex: 0x3B4C8C).opacity(0.85), .clear],
                                   center: UnitPoint(x: 0.15, y: 0.05), startRadius: 0, endRadius: size * 0.6)
                    RadialGradient(colors: [Color(hex: 0xA8546B).opacity(0.7), .clear],
                                   center: UnitPoint(x: 0.95, y: 0.3), startRadius: 0, endRadius: size * 0.45)
                    RadialGradient(colors: [Color(hex: 0xE39A4F).opacity(0.6), .clear],
                                   center: UnitPoint(x: 0.5, y: 1.05), startRadius: 0, endRadius: size * 0.55)
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// A tile's or panel's surface: frosted material with a dark tint, or solid
/// when Reduce Transparency is on.
struct TileSurface: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            Color(hex: 0x1A1F2C)
        } else {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Theme.tile
            }
        }
    }
}

extension View {
    /// Liquid Glass for controls and navigation only (never tiles or content).
    func jarvisGlass<S: Shape>(_ shape: S, interactive: Bool = true, tint: Color? = nil) -> some View {
        glassEffect(interactive ? Glass.regular.tint(tint).interactive() : Glass.regular.tint(tint), in: shape)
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

/// The outlined pill used for actions on cards and screens; filled with the
/// tint while lit.
struct PillButton: View {
    let title: String
    let symbol: String
    var lit = false
    var tint: Color = Theme.accent
    let action: () -> Void

    var body: some View {
        // Drawn by hand so it stays lit even when the Mac window is in the
        // background (macOS greys out prominent buttons in inactive windows).
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.body.weight(lit ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .foregroundStyle(lit ? Theme.ground : Theme.text)
                .background(Capsule().fill(lit ? tint : Theme.raised))
                .overlay(Capsule().strokeBorder(lit ? Color.clear : Theme.secondary.opacity(0.4), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A round control button used across the screens.
struct RoundButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 52
    /// A colored tint for the glass (e.g. a lit power button); nil is clear glass.
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .semibold))
                .frame(width: size, height: size)
                .foregroundStyle(Theme.text)
                .jarvisGlass(Circle(), tint: tint == Theme.raised ? nil : tint)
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
