import SceneKit
import SwiftUI

/// Fog around the house, as Brian approved it in the mockup (2026-12-31). It
/// lies thick along the ground, thins toward the roof and drifts by in banks.
/// Before, one even haze over everything only made the house look gray.
@MainActor
final class HouseFog {
    let node = SCNNode()

    private var surfaces: [(material: SCNMaterial, isLawn: Bool)] = []
    private var tinted: [SCNMaterial] = []
    private var halos: [SCNNode] = []
    private var isShown = false
    private var isMoving = false
    private var day = -1.0

    /// Has fog gather on this part of the outside. The lawn also melts into
    /// it, so its edge doesn't show.
    func gather(on material: SCNMaterial, isLawn: Bool) {
        surfaces.append((material, isLawn))
    }

    /// `day` is 0 at night and 1 in daylight. `moves` is off for people who
    /// reduce motion: the fog stays, and nothing drifts.
    func show(_ on: Bool, day: Double, moves: Bool) {
        if on != isShown || (on && moves != isMoving) {
            isShown = on
            isMoving = moves
            self.day = -1
            cover(on)
            node.childNodes.forEach { $0.removeFromParentNode() }
            tinted = []
            halos = []
            if on {
                addBanks()
                addHalos()
            }
        }
        guard on, abs(day - self.day) > 0.01 else { return }
        self.day = day
        let night = SIMD3<Double>(0x55, 0x64, 0x7A) / 255, light = SIMD3<Double>(0xDF, 0xE6, 0xEC) / 255
        let tint = night + (light - night) * day
        for surface in surfaces {
            surface.material.setValue(NSValue(scnVector3: SCNVector3(SIMD3<Float>(tint))), forKey: "fogTint")
        }
        #if os(macOS)
        let color = NSColor(srgbRed: tint.x, green: tint.y, blue: tint.z, alpha: 1)
        #else
        let color = UIColor(red: tint.x, green: tint.y, blue: tint.z, alpha: 1)
        #endif
        for material in tinted { material.multiply.contents = color }
        for halo in halos { halo.opacity = 0.3 * (1 - day) }
    }

    /// The house's own surfaces fade into the fog, so it meets the walls and
    /// the lawn without a line.
    private func cover(_ on: Bool) {
        for (material, isLawn) in surfaces {
            var modifiers = material.shaderModifiers ?? [:]
            modifiers[.fragment] = on ? (isLawn ? Self.lawnShader : Self.shader) : nil
            material.shaderModifiers = modifiers
            guard on else { continue }
            material.setValue(NSNumber(value: Float(isMoving ? 1 : 0)), forKey: "fogMoves")
        }
    }

    // MARK: Banks

    /// SceneKit mixes colors as light, and lays the result over the dark sky
    /// behind the view, where a half-clear white shows far brighter than it did
    /// in the mockup. Raising how solid the fog is to this power evens that out.
    private static let whiteness = 2.3

    private static func chance(_ index: Int, _ kind: Int) -> Double {
        let value = sin(Double(index) * 12.9898 + Double(kind) * 78.233) * 43758.5453
        return value - value.rounded(.down)
    }

    /// Cloud-shaped patches in three slow rings around the house, so some pass
    /// in front of it and some behind.
    private func addBanks() {
        let rings = [330.0, 430, 560].map { seconds in
            let ring = SCNNode()
            if isMoving {
                ring.runAction(.repeatForever(.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: seconds)))
            }
            node.addChildNode(ring)
            return ring
        }
        for index in 0..<30 {
            let width = 34 + Self.chance(index, 5) * 30
            let height = width * (0.2 + Self.chance(index, 6) * 0.12)
            let material = Self.glowing(Self.wisps[index % Self.wisps.count])
            tinted.append(material)
            let sheet = SCNPlane(width: width, height: height)
            sheet.materials = [material]
            let bank = SCNNode(geometry: sheet)
            bank.castsShadow = false
            bank.renderingOrder = 4
            bank.constraints = [SCNBillboardConstraint()]
            let angle = Double(index) / 30 * 2 * .pi, away = 38 + Self.chance(index, 4) * 27
            bank.simdPosition = SIMD3(Float(cos(angle) * away), Float(height / 2 + Self.chance(index, 3) * 3 - 0.5), Float(sin(angle) * away))
            let part = 0.5 + 0.5 * sin(Double(index) * 2.4)
            bank.opacity = pow(0.32 + 0.36 * part, Self.whiteness)
            if isMoving {
                let seconds = 18 + Self.chance(index, 7) * 14
                let thin = SCNAction.fadeOpacity(to: pow(0.32, Self.whiteness), duration: seconds)
                let thick = SCNAction.fadeOpacity(to: pow(0.68, Self.whiteness), duration: seconds)
                thin.timingMode = .easeInEaseOut
                thick.timingMode = .easeInEaseOut
                bank.runAction(.repeatForever(.sequence(index % 2 == 0 ? [thin, thick] : [thick, thin])))
            }
            rings[index % rings.count].addChildNode(bank)
        }
    }

    /// Where the carriage and porch lights are, from the mockup.
    private static let lights: [SIMD3<Float>] = [
        SIMD3(-23.7, 6.04, 20.58), SIMD3(-4.9, 6.04, 20.58),
        SIMD3(1.5, 8.07, 18.85), SIMD3(11, 8.07, 18.85), SIMD3(20.2, 8.07, 18.85),
    ]

    /// In fog, a light at night has a glow around it.
    private func addHalos() {
        for light in Self.lights {
            let sheet = SCNPlane(width: 5.5, height: 5.5)
            let material = Self.glowing(HouseWeather.dot)
            material.blendMode = .add
            #if os(macOS)
            material.multiply.contents = NSColor(Color(hex: 0xFFB866))
            #else
            material.multiply.contents = UIColor(Color(hex: 0xFFB866))
            #endif
            sheet.materials = [material]
            let halo = SCNNode(geometry: sheet)
            halo.castsShadow = false
            halo.renderingOrder = 5
            halo.constraints = [SCNBillboardConstraint()]
            halo.simdPosition = light + SIMD3(0, 0, 1.6)
            node.addChildNode(halo)
            halos.append(halo)
        }
    }

    private static func glowing(_ picture: CGImage?) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = picture
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        return material
    }

    // MARK: Pictures

    /// White, as see-through as each spot says, from 0 to 1.
    private static func picture(width: Int, height: Int, _ value: (Int, Int) -> Double) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let level = UInt8(255 * min(max(value(column, row), 0), 1))
                let start = (row * width + column) * 4
                for part in 0..<4 { pixels[start + part] = level }
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    /// Smooth random hills between whole numbers.
    private static func hills(_ x: Double, _ y: Double, seed: Int) -> Double {
        let left = x.rounded(.down), top = y.rounded(.down)
        var across = x - left, down = y - top
        across *= across * (3 - 2 * across)
        down *= down * (3 - 2 * down)
        func corner(_ stepX: Int, _ stepY: Int) -> Double {
            let value = sin((left + Double(stepX)) * 127.1 + (top + Double(stepY)) * 311.7 + Double(seed) * 74.7) * 43758.5453
            return value - value.rounded(.down)
        }
        let upper = corner(0, 0) * (1 - across) + corner(1, 0) * across
        let lower = corner(0, 1) * (1 - across) + corner(1, 1) * across
        return upper * (1 - down) + lower * down
    }

    private static let wisps: [CGImage?] = (1...4).map { seed in
        picture(width: 128, height: 64) { column, row in
            let x = Double(column) * 2, y = Double(row) * 2
            let shape = hills(x / 64, y / 40, seed: seed) * 0.6 + hills(x / 30, y / 18, seed: seed) * 0.29 + hills(x / 14, y / 9, seed: seed) * 0.11
            let across = x / 128 - 1, down = y / 64 - 1
            let edge = max(0, 1 - hypot(across, down * (down < 0 ? 1 : 1.25)))
            let level = min(max((shape - 0.6 + edge * 0.8) * 1.45, 0), 1) * min(1, edge * 3)
            return pow(level * level * (3 - 2 * level), whiteness)
        }
    }

    // MARK: Shaders

    private static let shader = """
    #pragma arguments
    float3 fogTint;
    float fogMoves;
    #pragma body
    \(thicken)
    """

    private static let lawnShader = """
    #pragma transparent
    #pragma arguments
    float3 fogTint;
    float fogMoves;
    #pragma body
    \(thicken)
    float fogEdge = 1.0 - smoothstep(42.0, 62.0, length(fogAt.xz));
    _output.color.rgb *= pow(fogEdge, 2.2);
    _output.color.a *= fogEdge;
    """

    /// Mixed the way the eye sees brightness (the powers of 2.2), to match the
    /// mockup.
    private static let thicken = """
    float3 fogAt = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
    float3 fogEye = (scn_frame.inverseViewTransform * float4(0.0, 0.0, 0.0, 1.0)).xyz;
    float fogTime = fogMoves * scn_frame.time;
    float2 fogSpot = float2(fogAt.x * 0.045 + fogAt.y * 0.06, fogAt.z * 0.045 + fogAt.y * 0.07);
    fogSpot += 64.0 * float2(-fract(fogTime * 0.05 / 64.0), fract(fogTime * 0.02 / 64.0));
    float fogSum = 0.0;
    float fogShare = 0.571;
    for (int fogStep = 0; fogStep < 3; fogStep++) {
        float2 fogCell = floor(fogSpot);
        float2 fogPart = fogSpot - fogCell;
        fogPart = fogPart * fogPart * (3.0 - 2.0 * fogPart);
        float2 fogNear = fogCell - 64.0 * floor(fogCell / 64.0);
        float2 fogNext = fogCell + 1.0 - 64.0 * floor((fogCell + 1.0) / 64.0);
        float4 fogSeed = float4(fogNear.x, fogNext.x, fogNear.x, fogNext.x) * 127.1 + float4(fogNear.y, fogNear.y, fogNext.y, fogNext.y) * 311.7;
        float4 fogHills = fract(sin(fogSeed) * 43758.5453);
        fogSum += fogShare * mix(mix(fogHills.x, fogHills.y, fogPart.x), mix(fogHills.z, fogHills.w, fogPart.x), fogPart.y);
        fogSpot *= 2.0;
        fogShare *= 0.5;
    }
    float fogBank = smoothstep(0.28, 0.72, fogSum);
    float fogLow = exp(-max(fogAt.y, 0.0) / (5.0 + 9.0 * fogBank));
    float fogFar = smoothstep(-45.0, 60.0, -_surface.position.z - length(fogEye - float3(0.0, 6.0, 0.0)));
    float fogThick = clamp(fogLow * (0.3 + 0.68 * fogBank) * (0.55 + 0.75 * fogFar) + fogFar * fogFar * 0.42 * (0.5 + 0.5 * fogBank), 0.0, 0.97);
    float fogSolid = max(_output.color.a, 0.001);
    float3 fogSeen = pow(max(_output.color.rgb / fogSolid, 0.0), float3(1.0 / 2.2));
    fogSeen = mix(fogSeen, fogTint * (0.9 + 0.2 * fogBank), fogThick);
    _output.color.rgb = pow(max(fogSeen, 0.0), float3(2.2)) * fogSolid;
    """
}
