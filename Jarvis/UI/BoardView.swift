import SwiftUI

/// The glance board: every area of the house on one screen.
struct BoardView: View {
    @Environment(HubStore.self) private var hub
    let open: (Area) -> Void
    let openSettings: (() -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let columns = geometry.size.width > 900 ? 4 : 2
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    header
                    ConnectionBanner(openSettings: openSettings)
                    Grid(horizontalSpacing: Theme.gap, verticalSpacing: Theme.gap) {
                        ForEach(Array(rows(columns: columns).enumerated()), id: \.offset) { _, row in
                            GridRow {
                                ForEach(row) { area in
                                    BoardTile(area: area, open: open)
                                        .gridCellColumns(area.span)
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .background(Theme.ground)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(greeting)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(Date().formatted(.dateTime.weekday(.wide).month(.wide).day().hour().minute()))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
            }
            Spacer()
            settingsButton
        }
    }

    @ViewBuilder
    private var settingsButton: some View {
        if let openSettings {
            RoundButton(symbol: "gearshape", label: "Settings", size: 44, action: openSettings)
        } else {
            #if os(macOS)
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .background(Theme.raised, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            #endif
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let part = hour < 12 ? "Good morning" : (hour < 17 ? "Good afternoon" : "Good evening")
        if let name = hub.userName?.split(separator: " ").first {
            return "\(part), \(name)"
        }
        return part
    }

    /// Packs the tiles into rows, keeping the board's order. Double-width
    /// tiles take two columns.
    private func rows(columns: Int) -> [[Area]] {
        var rows: [[Area]] = []
        var current: [Area] = []
        var used = 0
        for area in Area.allCases {
            let span = min(area.span, columns)
            if used + span > columns {
                rows.append(current)
                current = []
                used = 0
            }
            current.append(area)
            used += span
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }
}

/// The one pill at the top that carries whatever needs attention.
struct ConnectionBanner: View {
    @Environment(HubStore.self) private var hub
    let openSettings: (() -> Void)?

    var body: some View {
        switch hub.status {
        case .connected:
            EmptyView()
        case .connecting:
            pill(symbol: "arrow.triangle.2.circlepath", text: "Connecting to the hub…", color: Theme.secondary)
        case .notSetUp:
            Button { openSettings?() } label: {
                pill(symbol: "gearshape", text: "Set up the hub connection in Settings to see your house.", color: Theme.accent)
            }
            .buttonStyle(.plain)
        case .failed(let reason):
            let since = hub.lastHeardFrom.map { " Showing what it last said \($0.relativeText)." } ?? ""
            pill(symbol: "exclamationmark.triangle", text: reason + since, color: Theme.warm)
        }
    }

    private func pill(symbol: String, text: String, color: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(color)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(color.opacity(0.14), in: Capsule())
    }
}
