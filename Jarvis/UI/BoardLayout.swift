import SwiftUI

/// How one tile sits on the board: its size in grid cells and whether it's shown.
struct TileConfig: Codable, Hashable, Identifiable {
    var areaName: String
    var width: Int
    var height: Int
    var hidden: Bool

    var id: String { areaName }
    var area: Area? { Area(rawValue: areaName) }
}

/// The board's arrangement on this device. Saved in this device's settings,
/// so the iPad, iPhone and Mac can each be laid out differently.
@Observable
@MainActor
final class BoardArrangement {
    static let shared = BoardArrangement()

    static let maxWidth = 4
    static let maxHeight = 3
    private static let key = "jarvis.board.layout.v1"

    private(set) var tiles: [TileConfig]

    private init() {
        var saved: [TileConfig] = []
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([TileConfig].self, from: data) {
            saved = decoded.filter { $0.area != nil }
        }
        tiles = Self.completed(saved)
        // One-time: an earlier build hid the Cameras tile when cameras moved to
        // the Security screen. They have their own tile again, so show it once.
        let restoredKey = "jarvis.board.camerasRestored.v1"
        if !UserDefaults.standard.bool(forKey: restoredKey) {
            if UserDefaults.standard.bool(forKey: "jarvis.board.camerasMerged.v1"),
               let index = tiles.firstIndex(where: { $0.areaName == Area.cameras.rawValue }),
               tiles[index].hidden {
                tiles[index].hidden = false
                save()
            }
            UserDefaults.standard.set(true, forKey: restoredKey)
        }
        // One-time (Brian, 2026-12-27): make the Pets tile big enough for
        // every line. Mac: at least 2×2. iPhone: 2×1 ("too large" at 2×2);
        // the board makes it taller by itself during a fence breach.
        let petsKey = "jarvis.board.petsSize.v2"
        if !UserDefaults.standard.bool(forKey: petsKey) {
            if let index = tiles.firstIndex(where: { $0.areaName == Area.pets.rawValue }) {
                #if os(iOS)
                tiles[index].width = 2
                tiles[index].height = 1
                #else
                tiles[index].width = max(tiles[index].width, 2)
                tiles[index].height = max(tiles[index].height, 2)
                #endif
                save()
            }
            UserDefaults.standard.set(true, forKey: petsKey)
        }
    }

    var visible: [TileConfig] { tiles.filter { !$0.hidden } }
    var hiddenTiles: [TileConfig] { tiles.filter { $0.hidden } }

    /// Moves a tile to where another tile is. Dragging forward lands after
    /// the target, dragging back lands before it, like the iPhone home screen.
    func move(_ name: String, onto target: String) {
        guard name != target,
              let from = tiles.firstIndex(where: { $0.areaName == name }),
              let to = tiles.firstIndex(where: { $0.areaName == target }) else { return }
        let tile = tiles.remove(at: from)
        tiles.insert(tile, at: to)
        save()
    }

    func resize(_ name: String, width: Int? = nil, height: Int? = nil) {
        guard let index = tiles.firstIndex(where: { $0.areaName == name }) else { return }
        if let width { tiles[index].width = min(max(width, 1), Self.maxWidth) }
        if let height { tiles[index].height = min(max(height, 1), Self.maxHeight) }
        save()
    }

    func setHidden(_ name: String, _ hidden: Bool) {
        guard let index = tiles.firstIndex(where: { $0.areaName == name }) else { return }
        tiles[index].hidden = hidden
        if !hidden {
            // A tile brought back goes to the end of the board.
            let tile = tiles.remove(at: index)
            tiles.append(tile)
        }
        save()
    }

    func reset() {
        tiles = Self.completed([])
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(tiles) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// Adds any area the saved layout doesn't know about yet, at its default size.
    private static func completed(_ saved: [TileConfig]) -> [TileConfig] {
        var result = saved
        for area in Area.allCases where !result.contains(where: { $0.areaName == area.rawValue }) {
            result.append(TileConfig(areaName: area.rawValue, width: area.span, height: 1, hidden: false))
        }
        return result
    }
}

/// How many cells a tile takes on the board grid.
struct TileSpanKey: LayoutValueKey {
    static let defaultValue = (width: 1, height: 1)
}

extension View {
    func tileSpan(width: Int, height: Int) -> some View {
        layoutValue(key: TileSpanKey.self, value: (width, height))
    }
}

/// A grid where each tile covers a block of cells. Tiles keep their board
/// order: each goes into the first free spot after the tile before it, so
/// later tiles fill the space beside tall ones.
struct BoardGrid: Layout {
    var columns: Int
    var cellHeight: CGFloat
    var spacing: CGFloat

    struct Placement { var column: Int; var row: Int; var width: Int; var height: Int }

    func places(_ subviews: Subviews) -> [Placement] {
        var taken: [[Bool]] = []
        func free(_ column: Int, _ row: Int, _ width: Int, _ height: Int) -> Bool {
            for r in row..<(row + height) where r < taken.count {
                for c in column..<(column + width) where taken[r][c] { return false }
            }
            return true
        }
        var result: [Placement] = []
        for subview in subviews {
            let span = subview[TileSpanKey.self]
            let width = min(max(span.width, 1), columns)
            let height = max(span.height, 1)
            // Never place a tile before the one ahead of it in the board's
            // order, so what's on screen reads in the saved order.
            var row = result.last?.row ?? 0
            let firstColumn = result.last.map { $0.column + $0.width } ?? 0
            var spot: Placement?
            while spot == nil {
                let start = row == (result.last?.row ?? -1) ? firstColumn : 0
                for column in 0...(columns - width) where column >= start && free(column, row, width, height) {
                    spot = Placement(column: column, row: row, width: width, height: height)
                    break
                }
                if spot == nil { row += 1 }
            }
            let placed = spot!
            while taken.count < placed.row + height { taken.append(Array(repeating: false, count: columns)) }
            for r in placed.row..<(placed.row + height) {
                for c in placed.column..<(placed.column + width) { taken[r][c] = true }
            }
            result.append(placed)
        }
        return result
    }

    private func rowCount(_ placements: [Placement]) -> Int {
        placements.map { $0.row + $0.height }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = CGFloat(rowCount(places(subviews)))
        let height = rows > 0 ? rows * cellHeight + (rows - 1) * spacing : 0
        return CGSize(width: proposal.width ?? 800, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cellWidth = (bounds.width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        for (subview, spot) in zip(subviews, places(subviews)) {
            let x = bounds.minX + CGFloat(spot.column) * (cellWidth + spacing)
            let y = bounds.minY + CGFloat(spot.row) * (cellHeight + spacing)
            let width = CGFloat(spot.width) * cellWidth + CGFloat(spot.width - 1) * spacing
            let height = CGFloat(spot.height) * cellHeight + CGFloat(spot.height - 1) * spacing
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                          proposal: ProposedViewSize(width: width, height: height))
        }
    }
}

/// How many cells a tile covers on the board, so its content can show more
/// as it grows.
struct TileSize: Equatable {
    var width: Int
    var height: Int

    /// Bigger than one cell in either direction.
    var isExpanded: Bool { width > 1 || height > 1 }
    /// Big in both directions.
    var isLarge: Bool { (width >= 2 && height >= 2) }
    /// How much to enlarge the main numbers and pictures: grows with the
    /// tile's smaller side, so a wide but short tile keeps its type size.
    var scale: CGFloat {
        switch min(width, height) {
        case ...1: return 1
        case 2: return 1.35
        default: return 1.65
        }
    }
}

private struct TileSizeKey: EnvironmentKey {
    static let defaultValue = TileSize(width: 1, height: 1)
}

extension EnvironmentValues {
    var tileSize: TileSize {
        get { self[TileSizeKey.self] }
        set { self[TileSizeKey.self] = newValue }
    }
}
