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
    /// Areas that never get a tile.
    private static let offBoard: Set<String> = [Area.house.rawValue]

    private(set) var tiles: [TileConfig]

    private init() {
        // Copying a layout from another device: launched with
        // "-JarvisImportLayout <base64 of that device's saved layout>", the
        // layout is saved here as if arranged on this device.
        if let text = UserDefaults.standard.string(forKey: "JarvisImportLayout"),
           let data = Data(base64Encoded: text),
           (try? JSONDecoder().decode([TileConfig].self, from: data)) != nil {
            UserDefaults.standard.set(data, forKey: Self.key)
            for done in ["jarvis.board.camerasRestored.v1", "jarvis.board.petsSize.v2", "jarvis.board.appliances.v1"] {
                UserDefaults.standard.set(true, forKey: done)
            }
        }
        var saved: [TileConfig] = []
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([TileConfig].self, from: data) {
            // The house has its own view (House/Cards switch), so it's no
            // longer a tile, also where an earlier layout listed it (Brian, 2026-12-29).
            saved = decoded.filter { $0.area != nil && !Self.offBoard.contains($0.areaName) }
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
        // One-time (Brian, 2026-12-31): the vacuum's tile became Appliances,
        // with the stove. Same place, big enough for both pictures. (On an
        // iPhone the board gives it just the height they need.)
        let appliancesKey = "jarvis.board.appliances.v1"
        if !UserDefaults.standard.bool(forKey: appliancesKey) {
            if let index = tiles.firstIndex(where: { $0.areaName == Area.appliances.rawValue }) {
                tiles[index].width = max(tiles[index].width, 2)
                tiles[index].height = max(tiles[index].height, 2)
                tiles[index].hidden = false
                save()
            }
            UserDefaults.standard.set(true, forKey: appliancesKey)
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
        for area in Area.allCases where !offBoard.contains(area.rawValue)
            && !result.contains(where: { $0.areaName == area.rawValue }) {
            result.append(TileConfig(areaName: area.rawValue, width: area.span, height: area.rows, hidden: false))
        }
        return result
    }
}

/// How many cells a tile takes on the board grid.
struct TileSpanKey: LayoutValueKey {
    static let defaultValue = (width: 1, height: 1)
}

/// A full-width, one-row tile whose row takes the height its content needs
/// instead of the standard cell height (the iPhone's Pets tile, Brian 2026-12-27).
struct TileFitsContentKey: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    func tileSpan(width: Int, height: Int) -> some View {
        layoutValue(key: TileSpanKey.self, value: (width, height))
    }

    func tileFitsContent(_ fits: Bool) -> some View {
        layoutValue(key: TileFitsContentKey.self, value: fits)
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

    /// Each row's height: the cell height, or for a row holding a full-width
    /// one-row tile that fits its content, that content's height.
    private func rowHeights(_ placements: [Placement], _ subviews: Subviews, width: CGFloat) -> [CGFloat] {
        let rows = placements.map { $0.row + $0.height }.max() ?? 0
        var heights = Array(repeating: cellHeight, count: rows)
        for (subview, spot) in zip(subviews, placements)
        where subview[TileFitsContentKey.self] && spot.width == columns && spot.height == 1 {
            let needed = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            heights[spot.row] = max(ceil(needed), 100)
        }
        return heights
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 800
        let heights = rowHeights(places(subviews), subviews, width: width)
        let height = heights.isEmpty ? 0 : heights.reduce(0, +) + CGFloat(heights.count - 1) * spacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cellWidth = (bounds.width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let placements = places(subviews)
        let heights = rowHeights(placements, subviews, width: bounds.width)
        var tops: [CGFloat] = []
        var y = bounds.minY
        for height in heights { tops.append(y); y += height + spacing }
        for (subview, spot) in zip(subviews, placements) {
            let x = bounds.minX + CGFloat(spot.column) * (cellWidth + spacing)
            let width = CGFloat(spot.width) * cellWidth + CGFloat(spot.width - 1) * spacing
            let rows = spot.row..<(spot.row + spot.height)
            let height = rows.map { heights[$0] }.reduce(0, +) + CGFloat(spot.height - 1) * spacing
            subview.place(at: CGPoint(x: x, y: tops[spot.row]), anchor: .topLeading,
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
