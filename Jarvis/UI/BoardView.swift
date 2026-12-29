import SwiftUI

/// The glance board: every area of the house on one screen. Edit mode lets
/// Brian drag tiles around, resize them and hide the ones he doesn't want.
struct BoardView: View {
    @Environment(HubStore.self) private var hub
    let open: (Area) -> Void
    let openSettings: (() -> Void)?

    @State private var arrangement = BoardArrangement.shared
    @State private var editing = false
    @State private var dropTarget: String?
    @State private var dragging: String?
    @State private var dragOffset: CGSize = .zero
    @State private var tileFrames: [String: CGRect] = [:]
    @AppStorage("greetingName") private var greetingName = ""

    static let cellHeight: CGFloat = 180
    #if os(iOS)
    static let moveHint = "Press and hold a tile, then drag it onto another to move it."
    #else
    static let moveHint = "Drag a tile onto another to move it."
    #endif

    var body: some View {
        GeometryReader { geometry in
            let columns = geometry.size.width > 900 ? 4 : 2
            let cellWidth = (geometry.size.width - 40 - CGFloat(columns - 1) * Theme.gap) / CGFloat(columns)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    header
                    AlertBanner()
                    HaloBreachBanner()
                    ConnectionBanner(openSettings: openSettings)
                    ConnectionsBanner(openSettings: openSettings)
                    if editing {
                        Text(Self.moveHint + " Drag the corner handle, or use the size menu, to resize. The minus button hides a tile. This layout is saved on this device only.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondary)
                    }
                    BoardGrid(columns: columns, cellHeight: Self.cellHeight, spacing: Theme.gap) {
                        ForEach(arrangement.visible) { tile in
                            tileView(tile, columns: columns, step: CGSize(width: cellWidth + Theme.gap, height: Self.cellHeight + Theme.gap))
                                .environment(\.tileSize, TileSize(width: min(tile.width, columns), height: tile.height))
                                .tileSpan(width: tile.width, height: effectiveHeight(tile))
                                .tileFitsContent(fitsContent(tile))
                        }
                    }
                    .coordinateSpace(name: "board")
                    .onPreferenceChange(TileFramesKey.self) { tileFrames = $0 }
                    .animation(.snappy, value: arrangement.visible)
                    if editing { hiddenTiles }
                    if !editing {
                        editButton
                            .frame(maxWidth: .infinity)
                            .padding(.top, 8)
                    }
                }
                .padding(20)
            }
        }
        .background(DuskBackdrop())
    }

    /// On the iPhone the Pets tile is one row whose height fits its text,
    /// so it grows by itself for a weight change or a fence breach (Brian,
    /// 2026-12-27). The Mac keeps its 2×2 size.
    private func effectiveHeight(_ tile: TileConfig) -> Int {
        fitsContent(tile) ? 1 : tile.height
    }

    private func fitsContent(_ tile: TileConfig) -> Bool {
        #if os(iOS)
        return tile.area == .pets && !editing
        #else
        return false
        #endif
    }

    @ViewBuilder
    private func tileView(_ tile: TileConfig, columns: Int, step: CGSize) -> some View {
        // Saved tiles always name a known area; the board drops any it no longer has.
        if let area = tile.area {
        if editing {
            BoardTile(area: area, open: open, editing: true)
                .allowsHitTesting(false)
                .overlay {
                    #if os(macOS)
                    TileEditor(tile: tile, columns: columns, step: step, targeted: dropTarget == tile.id,
                               moved: { dragMoved(tile, $0) }, moveEnded: { dragEnded(tile) })
                    #else
                    TileEditor(tile: tile, columns: columns, step: step, targeted: dropTarget == tile.id)
                    #endif
                }
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: TileFramesKey.self,
                                               value: [tile.id: proxy.frame(in: .named("board"))])
                    }
                }
                .scaleEffect(dragging == tile.id ? 1.03 : 1)
                .opacity(dragging == tile.id ? 0.85 : 1)
                .offset(dragging == tile.id ? dragOffset : .zero)
                #if os(iOS)
                // The system's press-and-hold drag: swipes still scroll the
                // board, and it scrolls by itself near the edges.
                .draggable(tile.id) {
                    Label(tile.area?.title ?? "", systemImage: tile.area?.symbol ?? "square")
                        .font(.headline)
                        .padding(14)
                        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(Theme.text)
                }
                .dropDestination(for: String.self) { names, _ in
                    guard let name = names.first else { return false }
                    withAnimation(.snappy) { arrangement.move(name, onto: tile.id) }
                    dropTarget = nil
                    return true
                } isTargeted: { over in
                    if over { dropTarget = tile.id } else if dropTarget == tile.id { dropTarget = nil }
                }
                #endif
                .zIndex(dragging == tile.id ? 1 : 0)
        } else {
            BoardTile(area: area, open: open)
        }
        }
    }

    private func dragMoved(_ tile: TileConfig, _ drag: DragGesture.Value) {
        dragging = tile.id
        dragOffset = drag.translation
        dropTarget = tileFrames.first { $0.key != tile.id && $0.value.contains(drag.location) }?.key
    }

    private func dragEnded(_ tile: TileConfig) {
        let target = dropTarget
        withAnimation(.snappy) {
            if let target { arrangement.move(tile.id, onto: target) }
            dragging = nil
            dragOffset = .zero
        }
        dropTarget = nil
    }


    @ViewBuilder
    private var hiddenTiles: some View {
        let hidden = arrangement.hiddenTiles
        SectionTitle(text: "Hidden tiles")
        if hidden.isEmpty {
            Text("None. Use a tile's minus button to hide it.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10) {
                ForEach(hidden) { tile in
                    if let area = tile.area {
                        Button {
                            withAnimation(.snappy) { arrangement.setHidden(tile.id, false) }
                        } label: {
                            Label("Show \(area.title)", systemImage: "plus.circle.fill")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .foregroundStyle(Theme.text)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        Button("Put every tile back the way it started") {
            withAnimation(.snappy) { arrangement.reset() }
        }
        .buttonStyle(.bordered)
        .padding(.top, 6)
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
            // While editing, Done stays at the top where it's easy to reach.
            if editing { editButton }
            #if os(iOS)
            // Settings has its own tab on iPhone; the bell lists alerts.
            AlertBell()
            #else
            AlertBell()
            settingsButton
            #endif
        }
    }

    /// Edit board lives at the bottom of the board (Brian, 2026-12-02), so
    /// the top is left to the house. It becomes Done while editing.
    private var editButton: some View {
        Button {
            withAnimation(.snappy) { editing.toggle() }
            dropTarget = nil
        } label: {
            Label(editing ? "Done" : "Edit board", systemImage: editing ? "checkmark" : "square.grid.2x2")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background(editing ? Theme.accent : Theme.raised, in: Capsule())
                .foregroundStyle(editing ? Theme.ground : Theme.secondary)
        }
        .buttonStyle(.plain)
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
                    .jarvisGlass(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            #endif
        }
    }

    private var greeting: String {
        Greeting.text(hub: hub, chosenName: greetingName)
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

/// The controls laid over a tile while the board is being arranged: a hide
/// button, a size menu and a corner handle to drag to a new size.
struct TileEditor: View {
    let tile: TileConfig
    let columns: Int
    /// How far a cell plus its gap is, to turn a drag into whole cells.
    let step: CGSize
    let targeted: Bool
    /// On the Mac, dragging the tile's body moves it. This lives on the body
    /// alone, beside the buttons and the resize handle rather than around
    /// them, so dragging the handle resizes instead of moving.
    var moved: ((DragGesture.Value) -> Void)?
    var moveEnded: (() -> Void)?

    @State private var startSize: (width: Int, height: Int)?

    private var arrangement: BoardArrangement { BoardArrangement.shared }
    private var widest: Int { min(BoardArrangement.maxWidth, columns) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
        ZStack {
            shape.fill(Color.black.opacity(targeted ? 0.25 : 0.12))
            shape.strokeBorder(targeted ? Theme.warm : Theme.accent,
                               style: StrokeStyle(lineWidth: targeted ? 3 : 2, dash: targeted ? [] : [8, 6]))
        }
        .contentShape(shape)
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named("board"))
                .onChanged { moved?($0) }
                .onEnded { _ in moveEnded?() },
            including: moved == nil ? .subviews : .all
        )
        .overlay(alignment: .topTrailing) {
            Button {
                withAnimation(.snappy) { arrangement.setHidden(tile.id, true) }
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 24))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Theme.alert)
            }
            .buttonStyle(.plain)
            .padding(8)
            .accessibilityLabel("Hide \(tile.area?.title ?? "tile")")
        }
        .overlay(alignment: .bottomLeading) {
            Menu {
                Section("Width") {
                    ForEach(1...widest, id: \.self) { width in
                        Button(widthName(width)) { resize(width: width) }
                    }
                }
                Section("Height") {
                    ForEach(1...BoardArrangement.maxHeight, id: \.self) { height in
                        Button(heightName(height)) { resize(height: height) }
                    }
                }
            } label: {
                Label("\(min(tile.width, columns)) × \(tile.height)", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.raised, in: Capsule())
                    .foregroundStyle(Theme.text)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            .padding(10)
            .accessibilityLabel("Tile size")
        }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "arrow.down.right")
                .font(.system(size: 13, weight: .bold))
                .frame(width: 30, height: 30)
                .background(Theme.accent, in: Circle())
                .foregroundStyle(Theme.ground)
                .padding(8)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { drag in
                            let start = startSize ?? (tile.width, tile.height)
                            if startSize == nil { startSize = start }
                            let width = start.width + Int((drag.translation.width / step.width).rounded())
                            let height = start.height + Int((drag.translation.height / step.height).rounded())
                            let newWidth = min(max(width, 1), widest)
                            let newHeight = min(max(height, 1), BoardArrangement.maxHeight)
                            if newWidth != tile.width || newHeight != tile.height {
                                resize(width: newWidth, height: newHeight)
                            }
                        }
                        .onEnded { _ in startSize = nil }
                )
                .accessibilityHidden(true)
        }
    }

    private func resize(width: Int? = nil, height: Int? = nil) {
        withAnimation(.snappy) { arrangement.resize(tile.id, width: width, height: height) }
    }

    private func widthName(_ width: Int) -> String {
        let name = width == widest ? "Full row" : ["Narrow", "Wide", "Extra wide"][min(width, 3) - 1]
        return (width == min(tile.width, columns) ? "✓ " : "") + name
    }

    private func heightName(_ height: Int) -> String {
        let name = ["Normal", "Tall", "Extra tall"][height - 1]
        return (height == tile.height ? "✓ " : "") + name
    }
}

/// Where each tile sits on the board, so a dragged tile knows what it's over.
struct TileFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}
