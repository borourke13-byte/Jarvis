import SceneKit
import SwiftUI

/// Everything about the picture that depends on the real house.
struct HouseLook: Equatable {
    struct Lamp: Equatable {
        var position: SIMD3<Float>
        var isScreen: Bool
    }

    var floor: HouseFloor = .out
    /// Rooms whose floor glows because a light in them is on.
    var litRooms: Set<String> = []
    var lamps: [Lamp] = []
    var firstFloorLit = false
    var upstairsLit = false
    var garageOpen = false
}

/// A camera that circles the house. The same math places the device pins, so
/// they always sit where the picture shows them.
struct HouseCamera: Equatable {
    var turn: Float
    var tilt: Float
    var distance: Float
    var height: Float

    static let fieldOfView: Float = 32

    static func home(for floor: HouseFloor) -> HouseCamera {
        floor == .out
            ? HouseCamera(turn: -0.5, tilt: 0.24, distance: 118, height: 9)
            : HouseCamera(turn: -0.12, tilt: 0.95, distance: 104, height: 0)
    }

    mutating func drag(by change: CGSize) {
        turn -= Float(change.width) * 0.007
        tilt = min(1.5, max(0.03, tilt + Float(change.height) * 0.006))
    }

    mutating func zoom(by factor: CGFloat) {
        distance = min(260, max(35, distance * Float(factor)))
    }

    var target: SIMD3<Float> { SIMD3(0, height, 0) }

    /// Farther back on a narrow screen, so the whole house fits its width.
    func eye(in size: CGSize) -> SIMD3<Float> {
        let aspect = Float(size.width / max(size.height, 1))
        let reach = distance * max(1, 1.35 / max(aspect, 0.2))
        return target + reach * SIMD3(sin(turn) * cos(tilt), sin(tilt), cos(turn) * cos(tilt))
    }

    /// Where a point of the house lands on screen.
    func project(_ point: SIMD3<Float>, in size: CGSize) -> CGPoint? {
        guard size.width > 0, size.height > 0 else { return nil }
        let eye = self.eye(in: size)
        let forward = simd_normalize(target - eye)
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        let offset = point - eye
        let depth = simd_dot(offset, forward)
        guard depth > 1 else { return nil }
        let half = tan(Self.fieldOfView * .pi / 360) * depth
        let aspect = Float(size.width / size.height)
        let x = simd_dot(offset, right) / (half * aspect)
        let y = simd_dot(offset, up) / half
        return CGPoint(x: CGFloat((x + 1) / 2) * size.width, y: CGFloat((1 - y) / 2) * size.height)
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

    private static let lampCount = 6

    init() {
        let camera = SCNCamera()
        camera.fieldOfView = CGFloat(HouseCamera.fieldOfView)
        camera.projectionDirection = .vertical
        camera.zNear = 1
        camera.zFar = 800
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        addLights()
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
            if !part.role.isEmpty { roles[part.role, default: []].append(node) }
        }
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

    func update(_ look: HouseLook, camera: HouseCamera, size: CGSize) {
        cameraNode.simdPosition = camera.eye(in: size)
        cameraNode.simdLook(at: camera.target)
        guard look != shown else { return }
        shown = look
        for (floor, node) in floors { node.isHidden = floor != look.floor }
        roles["doorShut"]?.forEach { $0.isHidden = look.garageOpen }
        roles["doorOpen"]?.forEach { $0.isHidden = !look.garageOpen }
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

    private func addLights() {
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = Self.color(0xCFE0FF)
        ambient.light?.intensity = 420
        scene.rootNode.addChildNode(ambient)

        let moon = SCNNode()
        let light = SCNLight()
        light.type = .directional
        light.color = Self.color(0xA9BCFF)
        light.intensity = 520
        light.castsShadow = true
        light.shadowMapSize = CGSize(width: 2048, height: 2048)
        light.shadowSampleCount = 8
        light.shadowRadius = 3
        moon.light = light
        moon.simdPosition = SIMD3(45, 60, 55)
        moon.simdLook(at: SIMD3<Float>(0, 0, 0))
        scene.rootNode.addChildNode(moon)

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

    /// Flat-shaded triangles, each drawn from both sides so its lighting is
    /// right whichever way it faces.
    private static func geometry(_ part: HousePlan.Part) -> SCNGeometry {
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        let points = part.points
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
        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        let material = Self.material(UInt32(part.color, radix: 16) ?? 0xCCCCCC)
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
    let camera: HouseCamera
    let size: CGSize
    /// Nil makes the picture ignore the pointer, as on the board tile.
    var onDrag: ((CGSize) -> Void)?
    var onZoom: ((CGFloat) -> Void)?

    @MainActor
    fileprivate func configure(_ view: SCNView, _ house: HouseScene) {
        view.scene = house.scene
        view.pointOfView = house.cameraNode
        view.antialiasingMode = .multisampling4X
        view.rendersContinuously = false
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.backgroundColor = .clear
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
        context.coordinator.update(look, camera: camera, size: size)
        view.needsDisplay = true
    }
}

final class HouseNSView: SCNView {
    var onDrag: ((CGSize) -> Void)?
    var onZoom: ((CGFloat) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        onDrag == nil ? nil : super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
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
        context.coordinator.update(look, camera: camera, size: size)
        view.setNeedsDisplay()
    }
}
#endif
