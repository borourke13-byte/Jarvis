import SceneKit
import SwiftUI

/// Everything about the picture that depends on the real house.
struct HouseLook: Equatable {
    struct Lamp: Equatable {
        var position: SIMD3<Float>
        var isScreen: Bool
    }

    /// The see-through box around the house while the alarm is set
    /// (Brian, 2026-12-29): blue when armed, red when it's going off.
    enum Shield: Equatable { case armed, sounding }

    var floor: HouseFloor = .out
    var shield: Shield?
    /// Rooms whose floor glows because a light in them is on.
    var litRooms: Set<String> = []
    var lamps: [Lamp] = []
    var firstFloorLit = false
    var upstairsLit = false
    /// The string lights over the patio, and the carriage light by its doors.
    var patioLit = false
    var patioLampLit = false
    var garageOpen = false
    /// The daylight outside. Nil, and on the floors, an even light.
    var sky: HouseSky?
    /// The board tile leaves the lawn out, since its edges would cut it off.
    var showsLawn = true
}

/// Where the camera stands and what it looks at. The same math places the
/// device pins and reads taps, so they always match the picture.
struct HousePose: Equatable {
    var eye: SIMD3<Float>
    var target: SIMD3<Float>

    static let fieldOfView: Float = 32

    var distance: Float { simd_length(eye - target) }

    /// Which ways are right, up and forward on screen. Up always leans toward
    /// the sky, so the house can't tip over sideways.
    var axes: (right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>) {
        let forward = simd_normalize(target - eye)
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        return (right, simd_cross(right, forward), forward)
    }

    /// How the camera is turned. SceneKit's own look(at:) isn't used: it starts
    /// from the camera's last tilt, so every drag would add a little more lean.
    var orientation: simd_quatf {
        let (right, up, forward) = axes
        return simd_quatf(simd_float3x3(right, up, -forward))
    }

    /// Screen position from -1 to 1 each way, or nil behind the camera.
    func view(_ point: SIMD3<Float>, size: CGSize) -> SIMD2<Float>? {
        guard size.width > 0, size.height > 0 else { return nil }
        let (right, up, forward) = axes
        let offset = point - eye
        let depth = simd_dot(offset, forward)
        guard depth > 1 else { return nil }
        let half = tan(Self.fieldOfView * .pi / 360) * depth
        let aspect = Float(size.width / size.height)
        return SIMD2(simd_dot(offset, right) / (half * aspect), simd_dot(offset, up) / half)
    }

    /// Where points of the house land on screen.
    func project(_ points: [SIMD3<Float>], in size: CGSize) -> [CGPoint?] {
        points.map { point in
            view(point, size: size).map {
                CGPoint(x: CGFloat(($0.x + 1) / 2) * size.width, y: CGFloat((1 - $0.y) / 2) * size.height)
            }
        }
    }

    /// The way a point on the screen looks out into the scene.
    private func ray(_ point: CGPoint, in size: CGSize) -> SIMD3<Float>? {
        guard size.width > 0, size.height > 0 else { return nil }
        let (right, up, forward) = axes
        let half = tan(Self.fieldOfView * .pi / 360)
        let x = Float(point.x / size.width * 2 - 1) * half * Float(size.width / size.height)
        let y = Float(1 - point.y / size.height * 2) * half
        return simd_normalize(forward + right * x + up * y)
    }

    /// The spot on a floor, in the plan's feet, under a point on the screen.
    func floorSpot(_ point: CGPoint, in size: CGSize) -> (x: Double, y: Double)? {
        guard let ray = ray(point, in: size), ray.y < -0.001 else { return nil }
        let hit = eye + ray * ((0.2 - eye.y) / ray.y)
        return (Double(hit.x) + 25, Double(hit.z) + 24)
    }

    /// The part of the outside under a point on the screen, or nil for the yard.
    func outsidePart(_ point: CGPoint, in size: CGSize) -> HousePart? {
        guard let ray = ray(point, in: size) else { return nil }
        // The house as two plain boxes: the garage wing and the main part.
        let wing = Self.entry(eye, ray, from: HousePlan.point(0, 0, height: 0), to: HousePlan.point(22, 44, height: 15))
        let main = Self.entry(eye, ray, from: HousePlan.point(22, 4, height: 0), to: HousePlan.point(50, 40, height: 25))
        if let wing, wing < main ?? .infinity {
            let hit = eye + ray * wing
            return hit.z > 19.5 && hit.y < 10 ? .garageDoor : .firstFloor
        }
        guard let main else { return nil }
        return (eye + ray * main).y > 11 ? .upstairs : .firstFloor
    }

    /// How far along a ray it enters a box, or nil if it misses.
    private static func entry(_ eye: SIMD3<Float>, _ ray: SIMD3<Float>, from low: SIMD3<Float>, to high: SIMD3<Float>) -> Float? {
        var near: Float = 0, far = Float.infinity
        for axis in 0..<3 {
            guard abs(ray[axis]) > 0.00001 else {
                if eye[axis] < low[axis] || eye[axis] > high[axis] { return nil }
                continue
            }
            let a = (low[axis] - eye[axis]) / ray[axis], b = (high[axis] - eye[axis]) / ray[axis]
            near = max(near, min(a, b))
            far = min(far, max(a, b))
        }
        return near <= far ? near : nil
    }
}

enum HousePart { case upstairs, firstFloor, garageDoor }

/// Lets a move of the camera play out smoothly, with the pins along for it:
/// SwiftUI draws the content once for each step on the way.
struct HouseStage<Content: View>: View, Animatable {
    var pose: HousePose
    @ViewBuilder let content: (HousePose) -> Content

    var animatableData: HouseMotion {
        get { HouseMotion(eye: pose.eye, target: pose.target) }
        set { pose = HousePose(eye: newValue.eye, target: newValue.target) }
    }

    var body: some View { ZStack { content(pose) } }
}

struct HouseMotion: VectorArithmetic {
    var eye: SIMD3<Float>
    var target: SIMD3<Float>

    static var zero: HouseMotion { HouseMotion(eye: .zero, target: .zero) }
    static func + (a: HouseMotion, b: HouseMotion) -> HouseMotion { HouseMotion(eye: a.eye + b.eye, target: a.target + b.target) }
    static func - (a: HouseMotion, b: HouseMotion) -> HouseMotion { HouseMotion(eye: a.eye - b.eye, target: a.target - b.target) }
    mutating func scale(by factor: Double) {
        eye *= Float(factor)
        target *= Float(factor)
    }
    var magnitudeSquared: Double { Double(simd_length_squared(eye) + simd_length_squared(target)) }
}

/// A camera that circles the house, one floor, one room, or a spot outside.
struct HouseCamera: Equatable {
    /// The part of the house to show, in the plan's feet.
    struct Box: Equatable {
        var x: ClosedRange<Double>
        var y: ClosedRange<Double>
        var top: Double
    }

    let floor: HouseFloor
    /// How much of the view the house may fill, from 0 to 1 each way.
    private var fill: SIMD2<Float>
    /// How far the house sits from the middle of the view, from -1 to 1 each way.
    private var shift: SIMD2<Float>?
    /// Fit the alarm's box in the view, not just the house.
    var fitsShield: Bool
    /// Nil shows the whole floor.
    private let box: Box?
    private let homeTurn: Float
    private let homeTilt: Float
    private(set) var turn: Float
    private(set) var tilt: Float
    /// 1 is the distance where the whole floor just fits.
    private(set) var zoom: Float = 1

    /// The starting view of a floor. A tall, narrow screen looks from higher
    /// up, so the rooms use more of its height.
    init(_ floor: HouseFloor, narrow: Bool = false, fill: SIMD2<Float> = SIMD2(0.9, 0.7), fitsShield: Bool = false) {
        self.init(floor, box: nil, turn: floor == .out ? -0.5 : -0.12, tilt: floor == .out ? 0.24 : (narrow ? 1.2 : 0.95),
                  fill: fill, fitsShield: fitsShield)
    }

    /// Moved in on one room.
    init(room: HousePlan.Room, narrow: Bool) {
        // A closet still gets some of what's around it.
        let extraX = max(0, 11 - room.w) / 2, extraY = max(0, 11 - room.d) / 2
        let box = Box(x: (room.x - extraX)...(room.x + room.w + extraX), y: (room.y - extraY)...(room.y + room.d + extraY), top: 4)
        self.init(room.f, box: box, turn: -0.12, tilt: narrow ? 1.15 : 0.98)
    }

    static let frontDoor = HouseCamera(.out, box: Box(x: 27...46, y: 38...44, top: 10), turn: 0.12, tilt: 0.1)
    static let garageDoor = HouseCamera(.out, box: Box(x: -2...24, y: 42...46, top: 14), turn: -0.12, tilt: 0.16)

    private init(_ floor: HouseFloor, box: Box?, turn: Float, tilt: Float, fill: SIMD2<Float> = SIMD2(0.9, 0.7), fitsShield: Bool = false) {
        self.floor = floor
        self.box = box
        self.fill = fill
        self.fitsShield = fitsShield
        homeTurn = turn
        homeTilt = tilt
        self.turn = turn
        self.tilt = tilt
    }

    mutating func drag(by change: CGSize) {
        turn -= Float(change.width) * 0.007
        // The outside can be seen from street level. A floor is only seen from
        // above, since from the side its rooms and pins fall on one line.
        let lowest: Float = floor == .out ? 0.05 : 0.5
        tilt = min(1.45, max(lowest, tilt + Float(change.height) * 0.006))
    }

    mutating func zoom(by factor: CGFloat) {
        zoom = min(2.2, max(0.35, zoom * Float(factor)))
    }

    /// Keeps the house in the part of the view that nothing covers.
    mutating func keepClear(_ edges: EdgeInsets, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let width = max(0.1, 1 - (edges.leading + edges.trailing) / size.width)
        let height = max(0.1, 1 - (edges.top + edges.bottom) / size.height)
        fill = SIMD2(Float(width), Float(height)) * 0.94
        shift = SIMD2(Float((edges.leading - edges.trailing) / size.width), Float((edges.bottom - edges.top) / size.height))
    }

    /// The corners of the box to fit in the view.
    private var corners: [SIMD3<Float>] {
        var (x, y, top): (ClosedRange<Double>, ClosedRange<Double>, Double)
        switch floor {
        case .out: (x, y, top) = (-1...51, -1...45, 26)
        case .up: (x, y, top) = (22...50, 4...40, 4)
        case .first: (x, y, top) = (0...50, 0...44, 4)
        case .base: (x, y, top) = (0...50, 0...38, 4)
        }
        if let box {
            (x, y, top) = (box.x, box.y, box.top)
        } else if fitsShield {
            (x, y, top) = HouseShield.box(floor)
        }
        return [x.lowerBound, x.upperBound].flatMap { px in
            [y.lowerBound, y.upperBound].flatMap { py in
                [0, top].map { HousePlan.point(px, py, height: $0) }
            }
        }
    }

    /// How far round to the back the outside view is, from 0 to 1.
    private var behind: Float {
        guard floor == .out, box == nil else { return 0 }
        let part = min(max((-cos(turn) - 0.1) / 0.8, 0), 1)
        return part * part * (3 - 2 * part)
    }

    private static func bounds(_ spots: [SIMD2<Float>]) -> (low: SIMD2<Float>, high: SIMD2<Float>) {
        guard let first = spots.first else { return (.zero, .zero) }
        return spots.reduce((first, first)) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
    }

    private static func direction(_ turn: Float, _ tilt: Float) -> SIMD3<Float> {
        SIMD3(sin(turn) * cos(tilt), sin(tilt), cos(turn) * cos(tilt))
    }

    /// Where the camera is. Turning the house keeps the distance steady: it's
    /// worked out from the starting view.
    func pose(in size: CGSize) -> HousePose {
        let corners = self.corners
        let middle = (corners[0] + corners[corners.count - 1]) / 2
        let home = Self.direction(homeTurn, homeTilt)
        var near: Float = box == nil ? 30 : 12, far: Float = 700
        for _ in 0..<14 {
            let distance = (near + far) / 2
            let pose = HousePose(eye: middle + home * distance, target: middle)
            let spots = corners.compactMap { pose.view($0, size: size) }
            let fits: Bool
            if spots.count < corners.count {
                fits = false
            } else if shift == nil {
                fits = spots.allSatisfy { abs($0.x) <= fill.x && abs($0.y) <= fill.y }
            } else {
                // It gets centered below, so only its size matters.
                let (low, high) = Self.bounds(spots)
                fits = high.x - low.x <= fill.x * 2 && high.y - low.y <= fill.y * 2
            }
            if fits { far = distance } else { near = distance }
        }
        // Stepping the camera aside moves the house the other way.
        var aside = shift ?? .zero
        func stepped(_ pose: HousePose) -> HousePose {
            guard shift != nil, size.width > 0, size.height > 0 else { return pose }
            let half = tan(HousePose.fieldOfView * .pi / 360) * pose.distance
            let (right, up, _) = pose.axes
            let step = right * (aside.x * half * Float(size.width / size.height)) + up * (aside.y * half)
            return HousePose(eye: pose.eye - step, target: pose.target - step)
        }
        if let shift, size.width > 0, size.height > 0 {
            // Near things look bigger, so the middle of the house isn't the
            // middle of its picture, and stepping aside changes its size a bit.
            for _ in 0..<5 {
                let start = HousePose(eye: middle + home * far, target: middle)
                let (low, high) = Self.bounds(corners.compactMap { stepped(start).view($0, size: size) })
                aside += shift - (low + high) / 2
                far *= max((high.x - low.x) / (fill.x * 2), (high.y - low.y) / (fill.y * 2))
            }
        }
        // From behind it looks a little lower and farther back, so the patio
        // is in the picture.
        let target = middle + SIMD3<Float>(0, -5, -11) * behind
        var pose = stepped(HousePose(eye: target + Self.direction(turn, tilt) * far * zoom * (1 + 0.12 * behind), target: target))
        guard shift != nil else { return pose }
        // Never down in the lawn, which would hide the house.
        pose.eye.y = max(pose.eye.y, 3)
        return pose
    }
}

/// Builds the 3D house once and then only changes what the house changes.
@MainActor
final class HouseScene {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    private var floors: [HouseFloor: SCNNode] = [:]
    private var roles: [String: [SCNNode]] = [:]
    private var slabs: [String: SCNMaterial] = [:]
    private var lamps: [SCNNode] = []
    private var shown: HouseLook?
    private let ambient = SCNLight()
    private let sun = SCNLight()
    private let sunNode = SCNNode()
    private let shield = HouseShield()
    private let weather = HouseWeather()
    private let fog = HouseFog()
    private let leaves = HouseLeaves()
    private let patio = HousePatio()
    /// Dark except while lightning lights up the house.
    private let flashNode = SCNNode()
    private var lastStrike: HouseStrike?

    private static let lampCount = 6

    init() {
        let camera = SCNCamera()
        camera.fieldOfView = CGFloat(HousePose.fieldOfView)
        camera.projectionDirection = .vertical
        camera.zNear = 1
        camera.zFar = 800
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        addLights()
        scene.rootNode.addChildNode(shield.node)
        scene.rootNode.addChildNode(weather.node)
        scene.rootNode.addChildNode(fog.node)
        scene.rootNode.addChildNode(leaves.node)
        guard let plan = HousePlan.shared else { return }
        for floor in HouseFloor.allCases {
            let node = SCNNode()
            node.isHidden = true
            floors[floor] = node
            scene.rootNode.addChildNode(node)
        }
        for part in plan.parts {
            guard let floor = HouseFloor(rawValue: part.group) else { continue }
            let node = SCNNode(geometry: Self.geometry(part))
            node.castsShadow = part.shadow
            floors[floor]?.addChildNode(node)
            if floor == .out, let most = Self.snowiest(part), let material = node.geometry?.firstMaterial {
                weather.cover(material, most: most)
            }
            let role = part.color == "35503a" ? "lawn" : part.role
            if floor == .out, let material = node.geometry?.firstMaterial {
                fog.gather(on: material, isLawn: role == "lawn")
            }
            if !role.isEmpty { roles[role, default: []].append(node) }
        }
        patio.hang(plan.patioBulbs ?? [])
        floors[.out]?.addChildNode(patio.node)
        for room in plan.rooms {
            let slab = SCNBox(width: CGFloat(room.w), height: 0.12, length: CGFloat(room.d), chamferRadius: 0)
            let material = Self.material(0x46566C)
            slab.materials = [material]
            slabs[room.id] = material
            let node = SCNNode(geometry: slab)
            node.simdPosition = HousePlan.point(room.x + room.w / 2, room.y + room.d / 2, height: 0.06)
            floors[room.f]?.addChildNode(node)
        }
    }

    /// How white a surface gets when it snows, or nil if snow doesn't lie on it.
    private static func snowiest(_ part: HousePlan.Part) -> Float? {
        switch part.surface {
        case "shingle": return 0.86
        case "concrete": return 0.6
        case "flag", "block": return 0.8
        case "brick": return 0.9
        default: return ["35503a", "b9ad99"].contains(part.color) ? 0.95 : nil
        }
    }

    func update(_ look: HouseLook, pose: HousePose, moves: Bool, strike: HouseStrike?) {
        // No easing: the pins move at once, so the picture must too.
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }
        cameraNode.simdPosition = pose.eye
        cameraNode.simdOrientation = pose.orientation
        let sky = look.floor == .out ? look.sky : nil
        weather.show(sky?.falling ?? HouseWeather.Kind(nil), moves: moves)
        fog.show(sky?.falling.fog == true, day: sky?.day ?? 1, moves: moves)
        leaves.show(moves && sky?.falling.wind == true)
        if let strike, strike != lastStrike, moves, sky != nil {
            lastStrike = strike
            flashNode.runAction(Self.flash())
        }
        guard look != shown else { return }
        shown = look
        for (floor, node) in floors { node.isHidden = floor != look.floor }
        lighten(sky)
        shield.show(look.shield, around: look.floor)
        roles["doorShut"]?.forEach { $0.isHidden = look.garageOpen }
        roles["doorOpen"]?.forEach { $0.isHidden = !look.garageOpen }
        roles["lawn"]?.forEach { $0.isHidden = !look.showsLawn }
        patio.show(lights: look.patioLit, lamp: look.patioLampLit, night: 1 - (look.sky?.day ?? 1),
                   bulb: roles["patioLamp"] ?? [], filament: roles["patioFilament"] ?? [])
        glow("firstWindows", look.firstFloorLit)
        glow("upWindows", look.upstairsLit)
        for (id, material) in slabs {
            let lit = look.litRooms.contains(id)
            material.diffuse.contents = Self.color(lit ? 0xB98A55 : 0x46566C)
            material.emission.contents = Self.color(lit ? 0x5A3A16 : 0x000000)
        }
        for (index, node) in lamps.enumerated() {
            guard index < look.lamps.count, look.floor != .out else {
                node.isHidden = true
                continue
            }
            let lamp = look.lamps[index]
            node.isHidden = false
            node.simdPosition = lamp.position
            node.light?.color = Self.color(lamp.isScreen ? 0x7FB4FF : 0xFFB866)
            node.light?.intensity = lamp.isScreen ? 350 : 550
        }
    }

    private func glow(_ role: String, _ on: Bool) {
        roles[role]?.forEach { $0.geometry?.firstMaterial?.emission.contents = Self.color(on ? 0xFFC473 : 0x000000) }
    }

    /// Sets the light for the sky, or the even light the floors use.
    private func lighten(_ sky: HouseSky?) {
        var toLight = SIMD3<Float>(45, 60, 55)
        if let sky {
            ambient.color = Self.blend(0x9FB4FF, 0xDFEAFF, sky.day)
            ambient.intensity = CGFloat((260 + 260 * sky.day) * (1 + (sky.skylight - 1) * sky.day))
            if sky.up > 0 {
                toLight = sky.toSun
                sun.color = Self.blend(0xFF9A55, 0xFFF0DC, sky.white)
                sun.intensity = CGFloat(1050 * sky.up * sky.sunshine)
            } else {
                // After dark, just enough to make out the house.
                sun.color = Self.color(0xA9BCFF)
                sun.intensity = CGFloat(180 * (1 - sky.day) * max(0.25, sky.sunshine))
            }
            // Thin cloud softens a shadow's edge.
            sun.shadowRadius = CGFloat(2 + 8 * (1 - sky.sunshine))
        } else {
            ambient.color = Self.color(0xCFE0FF)
            ambient.intensity = 420
            sun.color = Self.color(0xA9BCFF)
            sun.intensity = 520
            sun.shadowRadius = 3
        }
        // The floors keep an even light, with no shadows across the rooms.
        sun.castsShadow = sky != nil
        sunNode.simdPosition = simd_normalize(toLight) * 130
        sunNode.simdLook(at: SIMD3<Float>(0, 0, 0), up: SIMD3<Float>(0, 1, 0), localFront: SIMD3<Float>(0, 0, -1))
    }

    /// Off the main actor, since SceneKit runs it while it draws.
    nonisolated private static func flash() -> SCNAction {
        .sequence([
            .customAction(duration: HouseStrike.length) { node, time in
                node.light?.intensity = CGFloat(700 * HouseStrike.brightness(Double(time)))
            },
            .run { $0.light?.intensity = 0 },
        ])
    }

    private func addLights() {
        let flash = SCNLight()
        flash.type = .ambient
        flash.color = Self.color(0xB4C4FF)
        flash.intensity = 0
        flashNode.light = flash
        scene.rootNode.addChildNode(flashNode)

        let ambientNode = SCNNode()
        ambient.type = .ambient
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        sun.type = .directional
        sun.shadowMapSize = CGSize(width: 2048, height: 2048)
        sun.shadowSampleCount = 8
        // The shadow map is set by hand to hold the whole lawn. The camera
        // stands 130 to 250 feet off, and by default SceneKit draws no
        // shadows that far from it.
        sun.shadowColor = Self.color(0x000000)
        sun.maximumShadowDistance = 1000
        sun.automaticallyAdjustsShadowProjection = false
        sun.orthographicScale = 64
        sun.zNear = 1
        sun.zFar = 260
        sunNode.light = sun
        scene.rootNode.addChildNode(sunNode)
        lighten(nil)

        for _ in 0..<Self.lampCount {
            let node = SCNNode()
            node.light = SCNLight()
            node.light?.type = .omni
            node.light?.attenuationStartDistance = 2
            node.light?.attenuationEndDistance = 24
            node.isHidden = true
            scene.rootNode.addChildNode(node)
            lamps.append(node)
        }
    }

    /// How many feet each surface's picture covers, across and up. The pictures
    /// are exported from the mockup with the plan.
    private static let surfaceSize: [String: SIMD2<Float>] = [
        "shingle": SIMD2(13, 10.5), "brick": SIMD2(7.2, 5.6), "stucco": SIMD2(9, 9),
        "concrete": SIMD2(8, 8), "flag": SIMD2(8, 8), "block": SIMD2(6, 3),
    ]

    /// Flat-shaded triangles, each drawn from both sides so its lighting is
    /// right whichever way it faces.
    private static func geometry(_ part: HousePlan.Part) -> SCNGeometry {
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var pattern: [CGPoint] = []
        let points = part.points
        let covers = surfaceSize[part.surface]
        vertices.reserveCapacity(points.count / 3 * 2)
        normals.reserveCapacity(points.count / 3 * 2)
        func corner(_ index: Int) -> SIMD3<Float> {
            SIMD3(Float(points[index]), Float(points[index + 1]), Float(points[index + 2])) / 1000
        }
        for start in stride(from: 0, to: points.count - 8, by: 9) {
            let a = corner(start), b = corner(start + 3), c = corner(start + 6)
            let cross = simd_cross(b - a, c - a)
            guard simd_length(cross) > 0.000001 else { continue }
            let normal = simd_normalize(cross)
            if let covers {
                // Laid out in feet: courses run level, and climb the wall or roof.
                var along = simd_cross(SIMD3<Float>(0, 1, 0), normal)
                along = simd_length(along) < 0.01 ? SIMD3<Float>(1, 0, 0) : simd_normalize(along)
                let climb = simd_cross(normal, along)
                for point in [a, b, c, a, c, b] {
                    // Pictures count down from their top edge, hence the minus.
                    pattern.append(CGPoint(x: CGFloat(simd_dot(point, along) / covers.x), y: CGFloat(-simd_dot(point, climb) / covers.y)))
                }
            }
            for point in [a, b, c] {
                vertices.append(SCNVector3(point))
                normals.append(SCNVector3(normal))
            }
            for point in [a, c, b] {
                vertices.append(SCNVector3(point))
                normals.append(SCNVector3(-normal))
            }
        }
        let indices = (0..<Int32(vertices.count)).map { $0 }
        var sources = [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)]
        if covers != nil { sources.append(SCNGeometrySource(textureCoordinates: pattern)) }
        let geometry = SCNGeometry(
            sources: sources,
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        let material = Self.material(UInt32(part.color, radix: 16) ?? 0xCCCCCC)
        // Without its picture, a surface keeps its plain color.
        if covers != nil, let picture = Bundle.main.url(forResource: "House-\(part.surface)", withExtension: "jpg") {
            material.diffuse.contents = picture
            material.diffuse.wrapS = .repeat
            material.diffuse.wrapT = .repeat
            material.diffuse.mipFilter = .linear
            material.diffuse.maxAnisotropy = 8
        }
        // The garage lanterns' bulbs, which look warm whatever the light.
        if part.surface == "glow" { material.lightingModel = .constant }
        if part.opacity < 1 {
            material.transparency = CGFloat(part.opacity)
            material.writesToDepthBuffer = false
        }
        geometry.materials = [material]
        return geometry
    }

    private static func material(_ hex: UInt32) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.diffuse.contents = color(hex)
        return material
    }

    #if os(macOS)
    private static func blend(_ from: UInt32, _ to: UInt32, _ part: Double) -> NSColor { color(mix(from, to, part)) }
    #else
    private static func blend(_ from: UInt32, _ to: UInt32, _ part: Double) -> UIColor { color(mix(from, to, part)) }
    #endif

    private static func mix(_ from: UInt32, _ to: UInt32, _ part: Double) -> UInt32 {
        [UInt32(16), 8, 0].reduce(0) { result, shift in
            let a = Double((from >> shift) & 0xFF), b = Double((to >> shift) & 0xFF)
            return result | (UInt32((a + (b - a) * part).rounded()) << shift)
        }
    }

    #if os(macOS)
    private static func color(_ hex: UInt32) -> NSColor { NSColor(Color(hex: hex)) }
    #else
    private static func color(_ hex: UInt32) -> UIColor { UIColor(Color(hex: hex)) }
    #endif
}

/// The 3D picture. It draws only when something changes. On the Mac it also
/// takes drags, scrolling and trackpad pinches; on iPhone and iPad SwiftUI
/// gestures laid over it do that.
struct HouseSceneView {
    let look: HouseLook
    let pose: HousePose
    /// Whether the alarm's walls and the weather move. Off for people who reduce motion.
    var moves = false
    /// Lightning going on right now.
    var strike: HouseStrike?
    /// Nil makes the picture ignore the pointer, as on the board tile.
    var onDrag: ((CGSize) -> Void)?
    var onZoom: ((CGFloat) -> Void)?
    var onTap: ((CGPoint) -> Void)?

    @MainActor
    fileprivate func configure(_ view: SCNView, _ house: HouseScene) {
        view.scene = house.scene
        view.pointOfView = house.cameraNode
        view.antialiasingMode = .multisampling4X
        view.rendersContinuously = false
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.backgroundColor = .clear
        view.preferredFramesPerSecond = 30
    }

    /// Draws all the time only while the alarm's walls or the weather are moving.
    @MainActor
    fileprivate func animate(_ view: SCNView) {
        let weather = look.floor == .out && look.sky?.falling.isStill == false
        let moving = moves && (look.shield != nil || weather)
        guard view.rendersContinuously != moving else { return }
        view.rendersContinuously = moving
        view.isPlaying = moving
    }
}

#if os(macOS)
extension HouseSceneView: NSViewRepresentable {
    func makeCoordinator() -> HouseScene { HouseScene() }

    func makeNSView(context: Context) -> HouseNSView {
        let view = HouseNSView(frame: .zero, options: nil)
        view.wantsLayer = true
        view.layer?.isOpaque = false
        configure(view, context.coordinator)
        return view
    }

    func updateNSView(_ view: HouseNSView, context: Context) {
        view.onDrag = onDrag
        view.onZoom = onZoom
        view.onTap = onTap
        context.coordinator.update(look, pose: pose, moves: moves, strike: strike)
        animate(view)
        view.needsDisplay = true
    }
}

final class HouseNSView: SCNView {
    var onDrag: ((CGSize) -> Void)?
    var onZoom: ((CGFloat) -> Void)?
    var onTap: ((CGPoint) -> Void)?
    /// How far the pointer moved since the button went down.
    private var moved: CGFloat = 0

    override func hitTest(_ point: NSPoint) -> NSView? {
        onDrag == nil ? nil : super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) { moved = 0 }

    override func mouseUp(with event: NSEvent) {
        guard moved < 4 else { return }
        let point = convert(event.locationInWindow, from: nil)
        // SwiftUI counts down from the top.
        onTap?(CGPoint(x: point.x, y: isFlipped ? point.y : bounds.height - point.y))
    }

    override func mouseDragged(with event: NSEvent) {
        moved += abs(event.deltaX) + abs(event.deltaY)
        onDrag?(CGSize(width: event.deltaX, height: event.deltaY))
    }

    override func scrollWheel(with event: NSEvent) {
        // A mouse wheel's clicks are bigger steps than a trackpad's.
        let step = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.003 : 0.03)
        onZoom?(exp(-step))
    }

    override func magnify(with event: NSEvent) {
        onZoom?(1 / max(0.2, 1 + event.magnification))
    }
}
#else
extension HouseSceneView: UIViewRepresentable {
    func makeCoordinator() -> HouseScene { HouseScene() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero, options: nil)
        view.isOpaque = false
        view.isUserInteractionEnabled = false
        configure(view, context.coordinator)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.update(look, pose: pose, moves: moves, strike: strike)
        animate(view)
        view.setNeedsDisplay()
    }
}
#endif
