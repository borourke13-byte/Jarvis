import ImageIO
import SwiftUI

/// Clouds drifting behind the house, in three amounts (Brian approved the
/// mockup 2027-01-02): a few separate ones when it's partly cloudy, a layer
/// with gaps when it's mostly cloudy, and a gray daytime sky when it's
/// completely cloudy. Like the mockup, they darken at night.
struct HouseClouds: View {
    let cover: HouseSky.Clouds
    /// 0 at night, 1 by day.
    let day: Double
    let moves: Bool

    /// One picture, repeated sideways. Sizes are parts of the view's own, and
    /// speed is in points a second.
    private struct Sheet {
        let name: String
        let width: CGFloat
        let height: CGFloat
        let top: CGFloat
        let speed: Double
    }

    private var sheets: [Sheet] {
        switch cover {
        case .partly: [
            Sheet(name: "partly-0", width: 1.25, height: 0.46, top: 0.02, speed: 9),
            Sheet(name: "partly-1", width: 0.95, height: 0.34, top: 0, speed: 5),
        ]
        case .mostly: [
            Sheet(name: "mostly-0", width: 1.5, height: 0.56, top: -0.06, speed: 6),
            Sheet(name: "mostly-1", width: 1.1, height: 0.42, top: -0.05, speed: 13),
        ]
        case .full: [
            Sheet(name: "full-0", width: 1.6, height: 0.8, top: -0.04, speed: 5),
            Sheet(name: "full-1", width: 1.2, height: 0.5, top: 0, speed: 11),
        ]
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !moves)) { clock in
            Canvas { context, size in
                guard size.width > 0, size.height > 0 else { return }
                let time = moves ? clock.date.timeIntervalSinceReferenceDate : 40
                context.drawLayer { layer in
                    draw(&layer, size, time)
                    guard day < 1 else { return }
                    // Only darkens the clouds, not the sky between them.
                    layer.blendMode = .sourceAtop
                    layer.fill(
                        Path(CGRect(origin: .zero, size: size)),
                        with: .color(Color(hex: 0x0E1222).opacity(0.72 * (1 - day)))
                    )
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ layer: inout GraphicsContext, _ size: CGSize, _ time: Double) {
        if cover == .full {
            layer.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(stops: [
                    .init(color: Color(hex: 0x8D99A8), location: 0),
                    .init(color: Color(hex: 0xC3CBD3), location: 0.5),
                    .init(color: Color(hex: 0x7F8A98), location: 0.75),
                    .init(color: Color(hex: 0x2B3444), location: 1),
                ]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
            ))
        }
        for sheet in sheets {
            guard let picture = Self.pictures[sheet.name] else { continue }
            let image = layer.resolve(Image(decorative: picture, scale: 1))
            let height = size.height * sheet.height
            let width = max(size.width * sheet.width, height * 2.2)
            var x = -CGFloat((time * sheet.speed).truncatingRemainder(dividingBy: Double(width)))
            while x < size.width {
                // A point wider, so no line shows where two meet.
                layer.draw(image, in: CGRect(x: x, y: size.height * sheet.top, width: width + 1, height: height))
                x += width
            }
        }
    }

    /// Exported from the mockup, like the house's own surfaces.
    private static let pictures: [String: CGImage] = {
        var found: [String: CGImage] = [:]
        for name in ["partly-0", "partly-1", "mostly-0", "mostly-1", "full-0", "full-1"] {
            guard let url = Bundle.main.url(forResource: "House-clouds-\(name)", withExtension: "png"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            found[name] = image
        }
        return found
    }()
}
