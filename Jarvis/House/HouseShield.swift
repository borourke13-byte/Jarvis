import SceneKit
import SwiftUI

/// The see-through box around the house while the alarm is set (Brian,
/// 2026-12-29): barely tinted walls with soft waves drifting up and both ways
/// around, and bright lines that sweep from the ground to the top.
@MainActor
final class HouseShield {
    let node = SCNNode()
    private var shown: (HouseLook.Shield, HouseFloor)?

    /// Where the box stands, in the plan's feet, and how tall it is.
    nonisolated static func box(_ floor: HouseFloor) -> (ClosedRange<Double>, ClosedRange<Double>, Double) {
        switch floor {
        case .out: return (-3.5...53.5, -3.5...47.5, 29)
        case .first: return (-2.5...52.5, -2.5...46.5, 8)
        case .base: return (-2.5...52.5, -2.5...40.5, 8)
        case .up: return (19.5...52.5, 1.5...42.5, 8)
        }
    }

    init() {
        node.isHidden = true
        // Over everything else, so the house shows through it.
        node.renderingOrder = 5
    }

    func show(_ shield: HouseLook.Shield?, around floor: HouseFloor) {
        node.isHidden = shield == nil
        guard let shield else { return }
        if let shown, shown == (shield, floor) { return }
        shown = (shield, floor)
        build(shield, floor)
    }

    private func build(_ shield: HouseLook.Shield, _ floor: HouseFloor) {
        node.childNodes.forEach { $0.removeFromParentNode() }
        let hex: UInt32 = shield == .armed ? 0x4AA8FF : 0xFF5A4A
        let fill = Self.material(Self.color(hex), opacity: 0.045)
        let lid = Self.material(Self.color(hex), opacity: 0.025)
        let edge = Self.material(Self.color(hex), opacity: 0.5)
        let up = Self.material(Self.waves(hex, Self.rising) as Any, opacity: 0.34)
        let circling = Self.waves(hex, Self.circling)
        let around = Self.material(circling as Any, opacity: 0.3)
        let back = Self.material(circling as Any, opacity: 0.2)
        Self.drift(up, x: 0, y: -1, seconds: 2.4)
        Self.drift(around, x: -1, y: 0, seconds: 4)
        Self.drift(back, x: 1, y: 0, seconds: 5)

        let (x, y, height) = Self.box(floor)
        let corners = [(x.lowerBound, y.lowerBound), (x.upperBound, y.lowerBound), (x.upperBound, y.upperBound), (x.lowerBound, y.upperBound)]
        func point(_ corner: (Double, Double), _ height: Double) -> SIMD3<Float> {
            HousePlan.point(corner.0, corner.1, height: height)
        }
        // The pattern runs on around the corners and meets itself at the start.
        let distance = 2 * (x.upperBound - x.lowerBound + y.upperBound - y.lowerBound)
        let repeats = (distance / 20).rounded()
        var walked = 0.0
        let sweeps = [0.0, 0.5].map { addSweep(startingAt: $0, height: height) }
        let line = Self.material(Self.color(hex), opacity: 0.55)
        for index in corners.indices {
            let from = corners[index], to = corners[(index + 1) % corners.count]
            let length = abs(from.0 - to.0) + abs(from.1 - to.1)
            let left = walked / distance * repeats
            let right = (walked + length) / distance * repeats
            let top = height / 16
            walked += length
            let wall = [point(from, 0), point(to, 0), point(to, height), point(from, height)]
            let pattern = [CGPoint(x: left, y: 0), CGPoint(x: right, y: 0), CGPoint(x: right, y: top), CGPoint(x: left, y: top)]
            for (order, material) in [fill, up, around].enumerated() {
                add(Self.quad(wall, pattern, material), order: 5 + order)
            }
            // The same pattern, twice as fine, going the other way.
            let fine = pattern.map { CGPoint(x: $0.x * 2, y: $0.y * 1.5) }
            add(Self.quad(wall, fine, back), order: 7)
            for sweep in sweeps {
                addBar(from: wall[0], to: wall[1], line, thickness: floor == .out ? 0.4 : 0.22, on: sweep)
            }
            addBar(from: wall[0], to: wall[1], edge)
            addBar(from: wall[3], to: wall[2], edge)
            addBar(from: wall[0], to: wall[3], edge)
        }
        // The floors are seen from above, where a lid would only veil them.
        if floor == .out {
            let flat = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
            add(Self.quad(corners.map { point($0, height) }, flat, lid), order: 5)
        }
    }

    private func add(_ geometry: SCNGeometry, order: Int) {
        let child = SCNNode(geometry: geometry)
        child.renderingOrder = order
        child.castsShadow = false
        node.addChildNode(child)
    }

    /// A thin bright bar along one edge. Every edge runs along one axis.
    private func addBar(from start: SIMD3<Float>, to end: SIMD3<Float>, _ material: SCNMaterial, thickness: Float = 0.16, on parent: SCNNode? = nil) {
        let size = simd_abs(end - start) + SIMD3<Float>(repeating: thickness)
        let bar = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: 0)
        bar.materials = [material]
        let child = SCNNode(geometry: bar)
        child.simdPosition = (start + end) / 2
        child.renderingOrder = 8
        child.castsShadow = false
        (parent ?? node).addChildNode(child)
    }

    /// Carries a line around the house from the ground to the top, over and
    /// over, fading in and out. Unseen while the picture holds still.
    private func addSweep(startingAt part: Double, height: Double) -> SCNNode {
        let sweep = SCNNode()
        sweep.opacity = 0
        sweep.runAction(Self.rise(startingAt: part, height: height))
        node.addChildNode(sweep)
        return sweep
    }

    /// SceneKit runs this on its drawing thread, so it stays off the main actor.
    nonisolated private static func rise(startingAt part: Double, height: Double) -> SCNAction {
        let seconds = 3.2
        return .repeatForever(.customAction(duration: seconds) { node, elapsed in
            let done = (Double(elapsed) / seconds + part).truncatingRemainder(dividingBy: 1)
            node.simdPosition.y = Float(done * height)
            node.opacity = CGFloat(sin(Double.pi * done))
        })
    }

    private static func quad(_ corners: [SIMD3<Float>], _ pattern: [CGPoint], _ material: SCNMaterial) -> SCNGeometry {
        let indices: [Int32] = [0, 1, 2, 0, 2, 3]
        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: corners.map { SCNVector3($0) }), SCNGeometrySource(textureCoordinates: pattern)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        geometry.materials = [material]
        return geometry
    }

    private static func material(_ contents: Any, opacity: CGFloat) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = contents
        material.diffuse.wrapS = .repeat
        material.diffuse.wrapT = .repeat
        material.transparency = opacity
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        return material
    }

    /// Slides a pattern along by one whole repeat, over and over.
    private static func drift(_ material: SCNMaterial, x: Float, y: Float, seconds: Double) {
        let slide = CABasicAnimation(keyPath: "contentsTransform")
        #if os(macOS)
        let end = SCNMatrix4MakeTranslation(CGFloat(x), CGFloat(y), 0)
        #else
        let end = SCNMatrix4MakeTranslation(x, y, 0)
        #endif
        slide.fromValue = NSValue(scnMatrix4: SCNMatrix4Identity)
        slide.toValue = NSValue(scnMatrix4: end)
        slide.duration = seconds
        slide.repeatCount = .infinity
        material.diffuse.addAnimation(slide, forKey: "drift")
    }

    // MARK: The wave patterns

    private static func crest(_ angle: Double, _ sharpness: Double) -> Double {
        pow(0.5 + 0.5 * sin(angle), sharpness)
    }

    private static func rising(_ u: Double, _ v: Double) -> Double {
        let bend = 0.7 * sin(u) + 0.3 * sin(2 * u + 1)
        return 0.6 * crest(v + bend, 7)
    }

    private static func circling(_ u: Double, _ v: Double) -> Double {
        let bend = 0.8 * sin(v) + 0.4 * sin(2 * v + 2)
        return 0.5 * crest(u + bend, 10) + 0.2 * crest(2 * u - v + 0.6 * sin(v + 1), 8)
    }

    /// A square picture of soft waves that repeats without a seam.
    private static func waves(_ hex: UInt32, _ strength: (Double, Double) -> Double) -> CGImage? {
        let side = 256
        let red = Double((hex >> 16) & 0xFF), green = Double((hex >> 8) & 0xFF), blue = Double(hex & 0xFF)
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for row in 0..<side {
            for column in 0..<side {
                let u = Double(column) / Double(side) * 2 * Double.pi
                let v = Double(row) / Double(side) * 2 * Double.pi
                let alpha = min(max(strength(u, v), 0), 1)
                let start = (row * side + column) * 4
                pixels[start] = UInt8(red * alpha)
                pixels[start + 1] = UInt8(green * alpha)
                pixels[start + 2] = UInt8(blue * alpha)
                pixels[start + 3] = UInt8(255 * alpha)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    #if os(macOS)
    private static func color(_ hex: UInt32) -> NSColor { NSColor(Color(hex: hex)) }
    #else
    private static func color(_ hex: UInt32) -> UIColor { UIColor(Color(hex: hex)) }
    #endif
}
