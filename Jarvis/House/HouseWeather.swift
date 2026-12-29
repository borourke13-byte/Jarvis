import SceneKit
import SwiftUI

/// The weather you can see around the house (Brian, 2026-12-29): falling rain
/// or snow, snow lying on whatever faces the sky while it snows, wet concrete,
/// and fog. Only on the outside view, and only from the hub's real weather.
@MainActor
final class HouseWeather {
    struct Kind: Equatable {
        var rain = false
        var heavy = false
        var snow = false
        var fog = false

        var falls: Bool { rain || snow }
        var isClear: Bool { !rain && !snow && !fog }

        /// `state` is the hub's word for the weather, such as "snowy".
        init(_ state: String?) {
            switch state ?? "" {
            case "rainy", "lightning-rainy", "hail": rain = true
            case "pouring": (rain, heavy) = (true, true)
            case "snowy": snow = true
            case "snowy-rainy": (rain, snow) = (true, true)
            case "fog": fog = true
            // "lightning" on its own is a storm without rain.
            default: break
            }
        }
    }

    let node = SCNNode()
    private var covered: [SCNMaterial] = []
    private var shown = Kind(nil)
    private var moving = false

    /// How high the rain and snow start, in feet, and how wide an area they fill.
    private static let top: CGFloat = 52
    private static let across: CGFloat = 116

    /// Has snow lie on this material wherever it faces up, and rain darken it.
    /// `most` is how white it gets, from 0 to 1.
    func cover(_ material: SCNMaterial, most: Float) {
        material.shaderModifiers = [.surface: Self.coverShader]
        material.setValue(NSNumber(value: most), forKey: "most")
        material.setValue(NSNumber(value: Float(0)), forKey: "snow")
        material.setValue(NSNumber(value: Float(0)), forKey: "wet")
        covered.append(material)
    }

    /// `moves` is off for people who reduce motion: the snow on the ground and
    /// the fog stay, and nothing falls or drifts.
    func show(_ kind: Kind, moves: Bool, fogColor: Any) {
        if kind != shown {
            for material in covered {
                material.setValue(NSNumber(value: Float(kind.snow ? 1 : 0)), forKey: "snow")
                material.setValue(NSNumber(value: Float(kind.rain && !kind.snow ? 1 : 0)), forKey: "wet")
            }
        }
        guard kind != shown || moves != moving else { return }
        shown = kind
        moving = moves
        for child in node.childNodes {
            // Without the reset, flakes already in the air would go on falling.
            child.particleSystems?.forEach { $0.reset() }
            child.removeFromParentNode()
        }
        guard moves else { return }
        if kind.rain { add(Self.rain(heavy: kind.heavy), height: Self.top) }
        if kind.snow { add(Self.snow(), height: Self.top) }
        if kind.fog { addMist(fogColor) }
    }

    private func add(_ system: SCNParticleSystem, height: CGFloat) {
        let source = SCNNode()
        source.simdPosition = SIMD3<Float>(0, Float(height), 0)
        // Over the house, under the alarm's box.
        source.renderingOrder = 4
        source.castsShadow = false
        source.addParticleSystem(system)
        node.addChildNode(source)
    }

    /// Soft patches that drift by and fade in and out. They're drawn over the
    /// house without looking at depth: where a flat patch cut through a wall or
    /// the lawn it left a hard line.
    private func addMist(_ color: Any) {
        for index in 0..<Self.patches.count {
            let patch = Self.patches[index]
            let sheet = SCNPlane(width: patch.width, height: patch.height)
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = Self.dot
            material.multiply.contents = color
            material.isDoubleSided = true
            material.writesToDepthBuffer = false
            material.readsFromDepthBuffer = false
            sheet.materials = [material]
            let child = SCNNode(geometry: sheet)
            child.castsShadow = false
            child.renderingOrder = 4
            child.opacity = 0
            child.constraints = [SCNBillboardConstraint()]
            let start = SCNVector3(patch.x, patch.y, patch.z)
            child.position = start
            let pass = SCNAction.group([
                .moveBy(x: 34, y: 0, z: 0, duration: 24),
                .sequence([.fadeOpacity(to: 0.2, duration: 8), .wait(duration: 8), .fadeOpacity(to: 0, duration: 8)]),
            ])
            child.runAction(.sequence([
                .wait(duration: Double(index % 6) * 4),
                .repeatForever(.sequence([pass, .move(to: start, duration: 0)])),
            ]))
            node.addChildNode(child)
        }
    }

    /// Where each patch of mist starts and how large it is, in feet.
    private static let patches: [(x: CGFloat, y: CGFloat, z: CGFloat, width: CGFloat, height: CGFloat)] = [
        (-52, 6, 26, 56, 15), (-20, 5, 34, 62, 13), (12, 7, 28, 54, 16), (-44, 9, -18, 60, 18),
        (-8, 10, -26, 64, 17), (20, 8, -20, 56, 16), (-60, 7, 4, 52, 15), (28, 6, 6, 54, 14),
        (-34, 5, 40, 58, 12), (4, 12, -34, 66, 18), (-24, 8, 18, 50, 14), (26, 5, 38, 56, 12),
    ]

    // MARK: What falls and drifts

    private static func system(_ color: Any, height: CGFloat) -> SCNParticleSystem {
        let system = SCNParticleSystem()
        system.emitterShape = SCNBox(width: across, height: height, length: across, chamferRadius: 0)
        system.birthLocation = .volume
        system.birthDirection = .constant
        system.particleImage = dot
        #if os(macOS)
        system.particleColor = color as? NSColor ?? .white
        #else
        system.particleColor = color as? UIColor ?? .white
        #endif
        system.isLightingEnabled = false
        system.blendMode = .alpha
        system.loops = true
        return system
    }

    private static func rain(heavy: Bool) -> SCNParticleSystem {
        let system = Self.system(Self.color(0xB9D6F2, 0.5), height: 1)
        let speed: CGFloat = 58
        system.emittingDirection = SCNVector3(-0.07, -1, 0)
        system.particleVelocity = speed
        system.particleLifeSpan = top / speed
        system.birthRate = heavy ? 2800 : 1500
        system.particleSize = 0.09
        system.stretchFactor = 0.05
        system.warmupDuration = 1
        return system
    }

    private static func snow() -> SCNParticleSystem {
        let system = Self.system(Self.color(0xFFFFFF, 0.95), height: 1)
        let speed: CGFloat = 5
        system.emittingDirection = SCNVector3(0, -1, 0)
        system.spreadingAngle = 14
        system.particleVelocity = speed
        system.particleLifeSpan = top / speed
        system.birthRate = 160
        system.particleSize = 0.28
        system.particleSizeVariation = 0.12
        system.warmupDuration = Double(top / speed)
        return system
    }

    /// The uneven part keeps the snow from looking like flat paint. The porch
    /// floor stays bare, since it has a roof over it.
    private static let coverShader = """
    #pragma arguments
    float snow;
    float wet;
    float most;
    #pragma body
    float3 coverUp = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
    float3 coverAt = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
    float coverFaces = smoothstep(0.35, 0.7, coverUp.y);
    if (coverAt.x > -3.0 && coverAt.x < 25.0 && coverAt.z > 14.0 && coverAt.z < 20.0 && coverAt.y < 5.0) { coverFaces = 0.0; }
    float coverUneven = 0.5 + 0.25 * sin(coverAt.x * 0.31 + sin(coverAt.z * 0.23) * 1.7) + 0.25 * sin(coverAt.x * 5.3 + coverAt.z * 3.1) * sin(coverAt.z * 4.7 - coverAt.x * 2.3);
    _surface.diffuse.rgb *= 1.0 - 0.38 * wet * coverFaces;
    _surface.diffuse.rgb = mix(_surface.diffuse.rgb, float3(0.80, 0.86, 0.95), snow * most * coverFaces * (0.9 + 0.1 * coverUneven));
    """

    /// A soft round dot, white with faded edges.
    private static let dot: CGImage? = {
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for row in 0..<side {
            for column in 0..<side {
                let x = (Double(column) + 0.5) / Double(side) * 2 - 1
                let y = (Double(row) + 0.5) / Double(side) * 2 - 1
                let inside = max(0, 1 - (x * x + y * y).squareRoot())
                let value = UInt8(255 * min(1, inside * inside * (3 - 2 * inside) * 1.4))
                let start = (row * side + column) * 4
                for part in 0..<4 { pixels[start + part] = value }
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }()

    #if os(macOS)
    private static func color(_ hex: UInt32, _ opacity: Double) -> NSColor { NSColor(Color(hex: hex).opacity(opacity)) }
    #else
    private static func color(_ hex: UInt32, _ opacity: Double) -> UIColor { UIColor(Color(hex: hex).opacity(opacity)) }
    #endif
}
