import Foundation
import simd

/// The house as Brian drew it in the approved mockup (2026-12-28): the
/// exterior and each floor as triangles, the rooms, and where each device
/// sits. HousePlan.json is exported from the mockup, so a change to the
/// layout is made there and exported again.
///
/// Room and device positions are in feet: x from the garage-side wall, y from
/// the back wall. The 3D model puts the middle of the house at the origin,
/// with y up and z toward the street.
struct HousePlan: Decodable {
    /// Triangles that share a material. Coordinates are thousandths of a foot.
    struct Part: Decodable {
        let group: String
        /// "doorShut", "doorOpen", "firstWindows", "upWindows", "patioLamp",
        /// "patioFilament", or empty.
        let role: String
        let color: String
        /// "shingle", "brick", "stucco" or "glow", or empty for a plain color.
        let surface: String
        let opacity: Double
        let shadow: Bool
        let points: [Int]
    }

    struct Room: Decodable, Identifiable {
        let id: String
        let f: HouseFloor
        let name: String
        let x: Double
        let y: Double
        let w: Double
        let d: Double

        var center: SIMD3<Float> { HousePlan.point(x + w / 2, y + d / 2, height: 1.5) }
        func contains(_ px: Double, _ py: Double) -> Bool {
            px >= x && px <= x + w && py >= y && py <= y + d
        }
    }

    struct Device: Decodable, Identifiable {
        enum Kind: String, Decodable {
            case light, tv, speaker, thermo, camera, bell, garage, vac, litter, car
            /// Added 2026-12-29. "sensor" is the ecobee's room sensor, "base" the Fi collar's.
            case printer, sprinkler, sensor, base
        }

        let id: String
        let name: String
        let k: Kind
        let f: HouseFloor
        let x: Double
        let y: Double
        /// 0 on the floor, 1 on a table, 2 on the wall, 3 near the ceiling.
        let h: Int

        /// On the outside of the house, so it also shows in the outside view.
        var isOutside: Bool {
            guard f == .first else { return false }
            return k == .garage || y < 0 || y >= 43.5 || (x > 22 && y > 38.2) || (x > 18 && y < 4)
        }

        /// On the back of the house, out of sight from the street.
        var isAtBack: Bool { y < 22 }

        func position(outside: Bool) -> SIMD3<Float> {
            let heights = [0.4, 2.4, 4.4, 6.5]
            return HousePlan.point(x, y, height: heights[min(max(h, 0), 3)] + (outside ? 1.6 : 0))
        }
    }

    let parts: [Part]
    let rooms: [Room]
    let devices: [Device]
    /// The string lights' bulbs over the patio, in thousandths of a foot.
    let patioBulbs: [[Int]]?

    static func point(_ x: Double, _ y: Double, height: Double) -> SIMD3<Float> {
        SIMD3(Float(x - 25), Float(height), Float(y - 24))
    }

    /// Places on the first floor that Brian didn't draw as rooms but can be
    /// tapped like one.
    static let extraRooms = [
        Room(id: "garage", f: .first, name: "Garage", x: 0, y: 22, w: 22, d: 22.5),
        Room(id: "porch", f: .first, name: "Porch", x: 22, y: 38.2, w: 28, d: 6.3),
    ]

    func room(id: String) -> Room? { (rooms + Self.extraRooms).first { $0.id == id } }

    func room(at spot: (x: Double, y: Double), on floor: HouseFloor) -> Room? {
        (rooms + Self.extraRooms).first { $0.f == floor && $0.contains(spot.x, spot.y) }
    }

    func devices(in room: Room) -> [Device] {
        devices.filter { $0.f == room.f && self.room(at: ($0.x, $0.y), on: room.f)?.id == room.id }
    }

    func room(of device: Device) -> Room? {
        rooms.first { $0.f == device.f && $0.contains(device.x, device.y) }
    }

    /// Where a device is, in words.
    func place(of device: Device) -> String {
        if device.k == .garage { return "Garage" }
        if device.isOutside { return "Outside" }
        if let inside = room(of: device) { return inside.name }
        if device.f == .first && device.x < 22 && device.y > 22 { return "Garage" }
        return device.f.title
    }

    static let shared: HousePlan? = {
        guard let url = Bundle.main.url(forResource: "HousePlan", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(HousePlan.self, from: data)
    }()
}

enum HouseFloor: String, Decodable, CaseIterable, Identifiable {
    case out, up, first, base

    var id: String { rawValue }
    var title: String {
        switch self {
        case .out: return "Outside"
        case .up: return "Upstairs"
        case .first: return "First floor"
        case .base: return "Basement"
        }
    }
}
