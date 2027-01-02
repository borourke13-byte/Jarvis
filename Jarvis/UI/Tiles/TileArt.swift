import SwiftUI

// Pictures on the tiles that move with what the house is doing. Each one
// holds still when nothing is happening, and when Reduce Motion is on.

/// A clock for animations that stops when nothing should move.
private struct Motion<Content: View>: View {
    let active: Bool
    @ViewBuilder let content: (Double) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if active && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                content(context.date.timeIntervalSinceReferenceDate)
            }
        } else {
            content(0)
        }
    }
}

/// A fan that turns while the furnace or air handler fan is running.
struct SpinningFan: View {
    let running: Bool
    var size: CGFloat = 22

    var body: some View {
        Motion(active: running) { time in
            Image(systemName: "fan.fill")
                .font(.system(size: size))
                .foregroundStyle(running ? Theme.accent : Theme.secondary.opacity(0.5))
                .rotationEffect(.degrees(running ? (time * 360).truncatingRemainder(dividingBy: 360) : 0))
        }
        .accessibilityLabel(running ? "Fan running" : "Fan off")
    }
}

/// A flame that flickers while heating.
struct FlickerFlame: View {
    let burning: Bool
    var size: CGFloat = 22

    var body: some View {
        Motion(active: burning) { time in
            Image(systemName: "flame.fill")
                .font(.system(size: size))
                .foregroundStyle(burning ? Theme.warm : Theme.secondary.opacity(0.5))
                .scaleEffect(burning ? 1 + 0.08 * sin(time * 9) : 1, anchor: .bottom)
                .opacity(burning ? 0.85 + 0.15 * sin(time * 13) : 1)
        }
        .accessibilityLabel(burning ? "Heating" : "Not heating")
    }
}

/// One sprinkler head. While its zone runs, water sprays out in arcs.
struct SprinklerHead: View {
    let running: Bool
    let frozen: Bool
    var size: CGFloat = 34

    var body: some View {
        Motion(active: running) { time in
            Canvas { context, canvas in
                let base = CGPoint(x: canvas.width / 2, y: canvas.height * 0.86)
                // The head itself.
                let head = Path(roundedRect: CGRect(x: base.x - canvas.width * 0.08, y: base.y - canvas.height * 0.2,
                                                    width: canvas.width * 0.16, height: canvas.height * 0.2), cornerRadius: 2)
                context.fill(head, with: .color(running ? Theme.heading : Theme.secondary.opacity(0.6)))
                guard running else { return }
                // Drops flying out to both sides, each on its own arc.
                for index in 0..<10 {
                    let phase = (time * 1.2 + Double(index) / 10).truncatingRemainder(dividingBy: 1)
                    let side: Double = index.isMultiple(of: 2) ? 1 : -1
                    let reach = 0.42 + 0.06 * Double(index % 3)
                    let x = base.x + side * phase * reach * canvas.width
                    let y = base.y - canvas.height * 0.2 - (sin(phase * .pi) * canvas.height * 0.55) + phase * canvas.height * 0.15
                    let dot = Path(ellipseIn: CGRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2))
                    context.fill(dot, with: .color(Theme.accent.opacity(1 - phase * 0.6)))
                }
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .topTrailing) {
            if frozen && !running {
                Image(systemName: "snowflake")
                    .font(.system(size: size * 0.32, weight: .bold))
                    .foregroundStyle(Theme.accent)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Bars that bounce while music plays.
struct EqualizerBars: View {
    let playing: Bool
    var color: Color = Theme.accent

    var body: some View {
        Motion(active: playing) { time in
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<5, id: \.self) { bar in
                    let level = playing
                        ? 0.3 + 0.7 * abs(sin(time * (2.2 + Double(bar) * 0.7) + Double(bar)))
                        : 0.2
                    Capsule()
                        .fill(color.opacity(playing ? 1 : 0.4))
                        .frame(width: 4, height: max(4, 22 * level))
                }
            }
            .frame(height: 22, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// A dot that pulses, for LIVE and alarm states.
struct PulsingDot: View {
    var color: Color = Theme.alert
    var size: CGFloat = 8

    var body: some View {
        Motion(active: true) { time in
            Circle()
                .fill(color)
                .frame(width: size, height: size)
                .opacity(0.55 + 0.45 * (0.5 + 0.5 * sin(time * 4)))
        }
        .accessibilityHidden(true)
    }
}

/// The sky behind the Weather tile: falling rain or snow, drifting clouds,
/// slow sun rays, a flash of lightning in a storm.
struct WeatherBackdrop: View {
    let condition: String

    private var kind: Kind {
        switch condition {
        case "rainy", "pouring": return .rain(heavy: condition == "pouring")
        case "lightning", "lightning-rainy": return .storm
        case "snowy": return .snow
        case "flurries": return .flurries
        case "snowy-rainy", "hail": return .sleet
        case "sunny": return .sun
        case "cloudy", "mostlycloudy", "partlycloudy", "fog", "windy", "windy-variant": return .clouds
        case "clear-night": return .stars
        default: return .still
        }
    }

    private enum Kind: Equatable { case rain(heavy: Bool), storm, snow, flurries, sleet, sun, clouds, stars, still }

    var body: some View {
        Motion(active: kind != .still) { time in
            Canvas { context, size in
                switch kind {
                case .rain(let heavy): rain(&context, size, time, count: heavy ? 70 : 40)
                case .storm:
                    rain(&context, size, time, count: 55)
                    // A short flash every few seconds.
                    let beat = time.truncatingRemainder(dividingBy: 4.5)
                    if beat < 0.12 || (beat > 0.22 && beat < 0.3) {
                        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.18)))
                    }
                case .snow: snow(&context, size, time, count: 40)
                case .flurries: snow(&context, size, time, count: 9)
                case .sleet:
                    rain(&context, size, time, count: 25)
                    snow(&context, size, time, count: 20)
                case .sun: sun(&context, size, time)
                case .clouds: clouds(&context, size, time)
                case .stars: stars(&context, size, time)
                case .still: break
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A steady pseudo-random number for drop number `index`.
    private func seed(_ index: Int, _ salt: Double) -> Double {
        let value = sin(Double(index) * 12.9898 + salt * 78.233) * 43758.5453
        return value - value.rounded(.down)
    }

    private func rain(_ context: inout GraphicsContext, _ size: CGSize, _ time: Double, count: Int) {
        for index in 0..<count {
            let speed = 0.9 + seed(index, 1) * 0.6
            let fall = (time * speed + seed(index, 2)).truncatingRemainder(dividingBy: 1)
            let x = seed(index, 3) * (size.width + 20) - fall * 14
            let y = fall * (size.height + 30) - 15
            var line = Path()
            line.move(to: CGPoint(x: x, y: y))
            line.addLine(to: CGPoint(x: x - 3, y: y + 12))
            context.stroke(line, with: .color(Theme.accent.opacity(0.35)), lineWidth: 1.3)
        }
    }

    private func snow(_ context: inout GraphicsContext, _ size: CGSize, _ time: Double, count: Int) {
        for index in 0..<count {
            let speed = 0.12 + seed(index, 4) * 0.12
            let fall = (time * speed + seed(index, 5)).truncatingRemainder(dividingBy: 1)
            let sway = sin(time * 1.3 + Double(index)) * 8
            let x = seed(index, 6) * size.width + sway
            let y = fall * (size.height + 10) - 5
            let radius = 1.4 + seed(index, 7) * 1.8
            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                         with: .color(.white.opacity(0.55)))
        }
    }

    private func sun(_ context: inout GraphicsContext, _ size: CGSize, _ time: Double) {
        let center = CGPoint(x: size.width - 30, y: 24)
        let turn = time * 0.15
        for ray in 0..<12 {
            let angle = turn + Double(ray) / 12 * 2 * .pi
            var line = Path()
            line.move(to: CGPoint(x: center.x + cos(angle) * 46, y: center.y + sin(angle) * 46))
            line.addLine(to: CGPoint(x: center.x + cos(angle) * 110, y: center.y + sin(angle) * 110))
            context.stroke(line, with: .color(Theme.warm.opacity(0.12)), lineWidth: 6)
        }
    }

    private func clouds(_ context: inout GraphicsContext, _ size: CGSize, _ time: Double) {
        for index in 0..<3 {
            let width = size.width * (0.45 + 0.15 * Double(index))
            let speed = 6 + Double(index) * 4
            let travel = size.width + width
            let x = (time * speed + Double(index) * travel / 3).truncatingRemainder(dividingBy: travel) - width
            let y = size.height * (0.12 + 0.25 * Double(index))
            let cloud = Path(roundedRect: CGRect(x: x, y: y, width: width, height: width * 0.32), cornerRadius: width * 0.16)
            context.fill(cloud, with: .color(Theme.heading.opacity(0.07)))
        }
    }

    private func stars(_ context: inout GraphicsContext, _ size: CGSize, _ time: Double) {
        for index in 0..<18 {
            let x = seed(index, 8) * size.width
            let y = seed(index, 9) * size.height * 0.7
            let twinkle = 0.25 + 0.35 * (0.5 + 0.5 * sin(time * (1 + seed(index, 10) * 2) + Double(index)))
            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2, height: 2)), with: .color(.white.opacity(twinkle)))
        }
    }
}
