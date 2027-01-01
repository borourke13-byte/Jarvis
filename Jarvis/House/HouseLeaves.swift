import SceneKit
import SwiftUI

/// Fall leaves blowing past the house when it's windy (Brian, 2026-12-31).
@MainActor
final class HouseLeaves {
    let node = SCNNode()
    private var isBlowing = false

    /// How far each side of the house a leaf travels, in feet.
    private static let reach: Float = 62

    func show(_ on: Bool) {
        guard on != isBlowing else { return }
        isBlowing = on
        node.childNodes.forEach { $0.removeFromParentNode() }
        guard on else { return }
        let shapes = [0xB5622A, 0x8A4B26, 0xC98A35, 0x9C3B22, 0x7D5A34].map { Self.leaf(UInt32($0)) }
        for index in 0..<90 { node.addChildNode(blow(index, shapes[index % shapes.count])) }
    }

    /// One leaf crossing over and over. The outer node carries it along, and
    /// the inner one bobs and tumbles.
    private func blow(_ index: Int, _ shape: SCNGeometry) -> SCNNode {
        let lane = index % 10, side = Self.chance(index, 1), up = Self.chance(index, 2)
        // Lanes that miss the house: over the front lawn, behind the house,
        // and above the roof.
        let away = lane < 6 ? 24 + side * 26 : lane < 9 ? -27 - side * 22 : -16 + side * 30
        let height = lane < 9 ? 0.6 + up * up * 20 : 31 + up * 8
        let seconds = 1 / (0.085 + Self.chance(index, 3) * 0.05)

        let leaf = SCNNode(geometry: shape)
        leaf.castsShadow = false
        let size = Float(0.6 + Self.chance(index, 9) * 0.4)
        leaf.simdScale = SIMD3(repeating: size)
        let turn = { (kind: Int, slow: Double) in CGFloat((slow + Self.chance(index, kind) * 2) * seconds) }
        leaf.runAction(.repeatForever(.rotateBy(x: turn(6, 2), y: turn(7, 1), z: turn(8, 2.4), duration: seconds)))
        let rise = SCNAction.moveBy(x: 0, y: 2.4, z: 1.6, duration: 0.8 + Self.chance(index, 5) * 0.9)
        rise.timingMode = .easeInEaseOut
        leaf.runAction(.repeatForever(.sequence([rise, rise.reversed()])))

        let carrier = SCNNode()
        carrier.addChildNode(leaf)
        let start = Float(Self.chance(index, 4))
        carrier.simdPosition = SIMD3(-Self.reach + 2 * Self.reach * start, Float(height), Float(away))
        let whole = CGFloat(2 * Self.reach)
        let fade = seconds * 0.08
        // It grows in at one side and shrinks away at the other.
        let cross = SCNAction.group([
            .moveBy(x: whole, y: 0, z: 0, duration: seconds),
            .sequence([.scale(to: 1, duration: fade), .wait(duration: seconds - 2 * fade), .scale(to: 0.01, duration: fade)]),
        ])
        let back = SCNAction.moveBy(x: -whole, y: 0, z: 0, duration: 0)
        let left = Double(1 - start)
        carrier.runAction(.sequence([
            .moveBy(x: whole * CGFloat(left), y: 0, z: 0, duration: seconds * left),
            .scale(to: 0.01, duration: 0),
            back,
            .repeatForever(.sequence([cross, back])),
        ]))
        return carrier
    }

    private static func leaf(_ hex: UInt32) -> SCNGeometry {
        let points: [SIMD3<Float>] = [
            SIMD3(-1, 0, 0), SIMD3(-0.35, 0.1, 0.5), SIMD3(-0.35, 0.1, -0.5),
            SIMD3(0.45, 0, 0.42), SIMD3(0.45, 0, -0.42), SIMD3(1.15, 0.12, 0),
        ]
        let corners: [Int32] = [0, 1, 2, 1, 3, 4, 1, 4, 2, 3, 5, 4]
        let geometry = SCNGeometry(
            sources: [
                SCNGeometrySource(vertices: points.map { SCNVector3($0) }),
                SCNGeometrySource(normals: points.map { _ in SCNVector3(0, 1, 0) }),
            ],
            elements: [SCNGeometryElement(indices: corners, primitiveType: .triangles)]
        )
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.isDoubleSided = true
        #if os(macOS)
        material.diffuse.contents = NSColor(Color(hex: hex))
        #else
        material.diffuse.contents = UIColor(Color(hex: hex))
        #endif
        geometry.materials = [material]
        return geometry
    }

    private static func chance(_ index: Int, _ kind: Int) -> Double {
        let value = sin(Double(index) * 12.9898 + Double(kind) * 78.233) * 43758.5453
        return value - value.rounded(.down)
    }
}
