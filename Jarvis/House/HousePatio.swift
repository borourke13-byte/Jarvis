import SceneKit
import SwiftUI

/// The patio's own lights (Brian, 2027-01-02): a string of bulbs from the
/// house to a tree at each corner and back, and the glow of the carriage light
/// by the patio doors. They follow the real switches.
@MainActor
final class HousePatio {
    let node = SCNNode()
    private let bulb = HousePatio.glowing()
    private let halos = SCNNode()
    private var string: [SCNNode] = []
    private let lamp = HousePatio.light(reach: 20)

    func hang(_ bulbs: [[Int]]) {
        let ball = SCNSphere(radius: 0.25)
        ball.segmentCount = 12
        ball.materials = [bulb]
        let sheet = SCNPlane(width: 2.6, height: 2.6)
        let glow = Self.glowing()
        glow.diffuse.contents = HouseWeather.dot
        glow.multiply.contents = Self.color(0xFFB457)
        glow.blendMode = .add
        sheet.materials = [glow]
        for spot in bulbs where spot.count == 3 {
            let place = SIMD3(Float(spot[0]), Float(spot[1]), Float(spot[2])) / 1000
            let globe = SCNNode(geometry: ball)
            globe.simdPosition = place
            globe.castsShadow = false
            node.addChildNode(globe)
            let halo = SCNNode(geometry: sheet)
            halo.simdPosition = place
            halo.castsShadow = false
            halo.renderingOrder = 5
            halo.constraints = [SCNBillboardConstraint()]
            halos.addChildNode(halo)
        }
        node.addChildNode(halos)
        // Three lights stand in for the whole string.
        for spot in [SIMD3<Float>(18, 8, -37), SIMD3(0, 8, -35), SIMD3(-18, 8, -34)] {
            let light = Self.light(reach: 34)
            light.simdPosition = spot
            node.addChildNode(light)
            string.append(light)
        }
        lamp.simdPosition = SIMD3(-4.1, 6.6, -21.4)
        node.addChildNode(lamp)
    }

    /// `night` is 1 in the dark and 0 by day, when the bulbs barely show.
    func show(lights: Bool, lamp isLampOn: Bool, night: Double, bulb lampBulb: [SCNNode], filament: [SCNNode]) {
        bulb.diffuse.contents = Self.color(lights ? 0xFFD890 : 0x8D8A80)
        bulb.transparency = lights ? 1 : 0.55
        halos.isHidden = !lights
        halos.opacity = CGFloat(0.15 + 0.35 * night)
        for light in string {
            light.isHidden = !lights
            light.light?.intensity = CGFloat(40 + 560 * night)
        }
        lamp.isHidden = !isLampOn
        lamp.light?.intensity = CGFloat(60 + 640 * night)
        for material in lampBulb.compactMap({ $0.geometry?.firstMaterial }) {
            material.diffuse.contents = Self.color(isLampOn ? 0xFFB457 : 0x8D8A80)
            material.transparency = isLampOn ? 0.75 : 0.3
        }
        for material in filament.compactMap({ $0.geometry?.firstMaterial }) {
            material.diffuse.contents = Self.color(isLampOn ? 0xFFF0C0 : 0x6A5A40)
        }
    }

    private static func light(reach: CGFloat) -> SCNNode {
        let node = SCNNode()
        let light = SCNLight()
        light.type = .omni
        light.color = color(0xFFB866)
        light.attenuationStartDistance = 2
        light.attenuationEndDistance = reach
        node.light = light
        node.isHidden = true
        return node
    }

    private static func glowing() -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        return material
    }

    #if os(macOS)
    private static func color(_ hex: UInt32) -> NSColor { NSColor(Color(hex: hex)) }
    #else
    private static func color(_ hex: UInt32) -> UIColor { UIColor(Color(hex: hex)) }
    #endif
}
