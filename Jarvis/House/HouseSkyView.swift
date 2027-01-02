import SwiftUI

/// One flash of lightning. The seed sets the shape of its bolt.
struct HouseStrike: Equatable {
    var seed = UInt64.random(in: 1 ... .max)
    var start = Date()

    static let length = 0.81

    /// How bright it is, from 0 to 1, that many seconds in: a bolt, a dip and
    /// one echo. Two flashes, well under the three a second that can harm.
    static func brightness(_ time: Double) -> Double {
        switch time {
        case ..<0: return 0
        case ..<0.05: return time / 0.05
        case ..<0.2: return 1 - (time - 0.05) * 5
        case ..<0.26: return 0.25 + (time - 0.2) * 7
        default: return max(0, 0.67 * (1 - (time - 0.26) / 0.55))
        }
    }
}

/// What hangs in the sky behind the house (Brian approved the mockup
/// 2026-12-31): the sun when it's sunny, the moon in its real phase on a clear
/// night, clouds, and lightning in a storm. Sun and moon keep to one open spot in the
/// upper right rather than their true places, so they can always be seen.
struct HouseSkyView: View {
    let sky: HouseSky
    /// The lightning going on right now.
    var strike: HouseStrike?
    var reduceMotion = false
    /// Off while the app isn't in front, so nothing is drawn for nobody.
    var isActive = true
    /// How much of the top the bars cover.
    let top: CGFloat
    let wide: Bool

    /// The sun's and moon's height on a phone with a little space around it,
    /// which the house leaves free.
    static let room: CGFloat = 70

    private var size: CGFloat { wide ? 92 : 62 }

    var body: some View {
        GeometryReader { space in
            let spot = CGPoint(
                x: space.size.width - (wide ? space.size.width * 0.08 : 80) - size / 2,
                y: top + (wide ? 8 : 4) + size / 2
            )
            ZStack {
                if let clouds = sky.clouds {
                    HouseClouds(cover: clouds, day: sky.day, moves: isActive && !reduceMotion, top: top)
                        .id(clouds)
                        .transition(.opacity)
                }
                switch sky.hanging {
                case .sun: sun.position(spot).transition(.opacity)
                case .moon: HouseMoon(ahead: sky.moon).frame(width: size, height: size).position(spot).transition(.opacity)
                case nil: EmptyView()
                }
                if let strike {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { clock in
                        lightning(strike.seed, HouseStrike.brightness(clock.date.timeIntervalSince(strike.start)))
                    }
                } else if reduceMotion, sky.falling.storm {
                    // A bolt that stays still, for people who reduce motion.
                    lightning(7, 0.55, glows: false)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: sky.hanging)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: sky.clouds)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var sun: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(
                    stops: [
                        .init(color: Color(hex: 0xFFE2A0).opacity(0.88), location: 0.15),
                        .init(color: Color(hex: 0xFFCF7A).opacity(0.56), location: 0.2),
                        .init(color: Color(hex: 0xFFB65C).opacity(0.28), location: 0.34),
                        .init(color: Color(hex: 0xFF9D4A).opacity(0.11), location: 0.58),
                        .init(color: Color(hex: 0xFF9D4A).opacity(0), location: 1),
                    ],
                    center: .center, startRadius: 0, endRadius: size * 3.1
                ))
                .frame(width: size * 6.2, height: size * 6.2)
            Circle()
                .fill(RadialGradient(
                    stops: [
                        .init(color: Color(hex: 0xFFFDF0), location: 0.3),
                        .init(color: Color(hex: 0xFFE9A3), location: 0.7),
                        .init(color: Color(hex: 0xFFC95C), location: 1),
                    ],
                    center: UnitPoint(x: 0.45, y: 0.42), startRadius: 0, endRadius: size * 0.6
                ))
                .frame(width: size, height: size)
        }
    }

    private func lightning(_ seed: UInt64, _ light: Double, glows: Bool = true) -> some View {
        Canvas { context, size in
            guard light > 0 else { return }
            var luck = Luck(state: seed)
            // Left or right of the house, ending behind it or the lawn.
            let isLeft = luck.next() < 0.5
            let from = size.width * (isLeft ? 0.08 + luck.next() * 0.2 : 0.74 + luck.next() * 0.18)
            let end = size.height * (0.42 + luck.next() * 0.12)
            var trunk = Path(), forks = Path()
            Self.grow(&trunk, forks: &forks, from: CGPoint(x: from, y: -10), to: end, lean: 0, &luck)
            if glows {
                let all = CGRect(origin: .zero, size: size)
                context.fill(Path(all), with: .radialGradient(
                    Gradient(colors: [Color(hex: 0xC5D2FF).opacity(0.55 * light), Color(hex: 0x8FA4FF).opacity(0.15 * light), .clear]),
                    center: CGPoint(x: from, y: 0), startRadius: 0, endRadius: max(size.width, size.height) * 0.65
                ))
            }
            let solid = min(1, light * 1.4)
            context.drawLayer { glow in
                glow.addFilter(.blur(radius: 9))
                glow.stroke(trunk, with: .color(Color(hex: 0x8FA9FF).opacity(solid)), lineWidth: 11)
                glow.stroke(forks, with: .color(Color(hex: 0x8FA9FF).opacity(solid * 0.7)), lineWidth: 5)
            }
            let white = GraphicsContext.Shading.color(Color(hex: 0xF4F7FF).opacity(solid))
            context.stroke(trunk, with: white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            context.stroke(forks, with: white, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
    }

    /// A jagged line downward, with short thin forks off the main one.
    private static func grow(_ path: inout Path, forks: inout Path, from: CGPoint, to end: CGFloat, lean: CGFloat, _ luck: inout Luck) {
        var point = from
        path.move(to: point)
        while point.y < end {
            let step = 12 + luck.next() * 22
            point.y += step
            point.x += (luck.next() - 0.5) * step * 1.7
            path.addLine(to: point)
            guard luck.next() < 0.24 else { continue }
            let side: CGFloat = luck.next() < 0.5 ? -0.7 : 0.7
            let stop = min(end, point.y + 50 + luck.next() * 90)
            var tip = point
            forks.move(to: tip)
            while tip.y < stop {
                let length = 12 + luck.next() * 22
                tip.y += length
                tip.x += (luck.next() - 0.5) * length * 1.7 + side * length
                forks.addLine(to: tip)
            }
        }
    }

    /// Chance that comes out the same for the same seed, so a bolt keeps its
    /// shape from frame to frame.
    private struct Luck {
        var state: UInt64

        mutating func next() -> CGFloat {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            mixed ^= mixed >> 31
            return CGFloat(mixed >> 11) / CGFloat(1 << 53)
        }
    }
}

/// The moon as it looks from the northern half of the world.
struct HouseMoon: View {
    /// Degrees ahead of the sun: 0 new, 90 first quarter, 180 full.
    let ahead: Double

    /// The dark plains: across, down, size and strength, in parts of the disc.
    private static let plains: [(CGFloat, CGFloat, CGFloat, Double)] = [
        (0.36, 0.34, 0.13, 0.34), (0.56, 0.3, 0.085, 0.32), (0.65, 0.38, 0.09, 0.32),
        (0.74, 0.45, 0.06, 0.29), (0.78, 0.33, 0.045, 0.32), (0.27, 0.5, 0.12, 0.23),
        (0.4, 0.6, 0.09, 0.2), (0.7, 0.52, 0.06, 0.2), (0.47, 0.45, 0.05, 0.14),
    ]

    var body: some View {
        Canvas { context, size in
            let radius = size.width / 2, middle = CGPoint(x: size.width / 2, y: size.height / 2)
            context.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .color(Color(hex: 0x1A2138)))
            context.clip(to: lit(radius, middle))
            context.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .radialGradient(
                Gradient(colors: [Color(hex: 0xFDFBF2), Color(hex: 0xD3D5D8)]),
                center: CGPoint(x: middle.x * 0.9, y: middle.y * 0.85), startRadius: 0, endRadius: radius
            ))
            context.addFilter(.blur(radius: size.width * 0.02))
            for (x, y, wide, dark) in Self.plains {
                let box = CGRect(
                    x: (x - wide) * size.width, y: (y - wide * 0.85) * size.height,
                    width: wide * 2 * size.width, height: wide * 1.7 * size.height
                )
                context.fill(Path(ellipseIn: box), with: .color(Color(hex: 0x626878).opacity(dark)))
            }
        }
        .shadow(color: Color(hex: 0xCFDCFF).opacity(0.45), radius: 12)
    }

    /// The part in sunlight: the disc's edge down one side, and back up along
    /// the line between day and night. It grows from the right and shrinks
    /// toward the left.
    private func lit(_ radius: CGFloat, _ middle: CGPoint) -> Path {
        let side: CGFloat = ahead < 180 ? 1 : -1
        let bend = CGFloat(cos(ahead * .pi / 180))
        let steps = 48
        func angle(_ step: Int) -> Double { -Double.pi / 2 + Double.pi * Double(step) / Double(steps) }
        var points: [CGPoint] = []
        for step in 0...steps {
            points.append(CGPoint(x: middle.x + side * radius * CGFloat(cos(angle(step))), y: middle.y + radius * CGFloat(sin(angle(step)))))
        }
        for step in (0...steps).reversed() {
            points.append(CGPoint(x: middle.x + side * bend * radius * CGFloat(cos(angle(step))), y: middle.y + radius * CGFloat(sin(angle(step)))))
        }
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }
}
