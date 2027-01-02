import ImageIO
import QuartzCore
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
    /// How much of the top the bars cover. The sky is a little darker there,
    /// so the date stays readable on light clouds.
    let top: CGFloat

    /// One picture, repeated sideways. Sizes are parts of the view's own, and
    /// speed is in points a second.
    fileprivate struct Sheet: Equatable {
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

    /// How dark the night makes the clouds, in steps, so the pictures aren't
    /// made again for changes nobody can see.
    private var dark: Double { (0.72 * (1 - day) * 25).rounded() / 25 }

    var body: some View {
        ZStack(alignment: .top) {
            if cover == .full {
                LinearGradient(
                    stops: [
                        .init(color: Color(hex: 0x8D99A8), location: 0),
                        .init(color: Color(hex: 0xC3CBD3), location: 0.5),
                        .init(color: Color(hex: 0x7F8A98), location: 0.75),
                        .init(color: Color(hex: 0x2B3444), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                .overlay(Color(hex: HouseCloudDrift.night).opacity(dark))
            }
            HouseCloudDrift(sheets: sheets, dark: dark, moves: moves)
            LinearGradient(
                stops: [
                    .init(color: Color(hex: 0x0B1020).opacity(0.5), location: 0),
                    .init(color: Color(hex: 0x0B1020).opacity(0.42), location: 0.65),
                    .init(color: Color(hex: 0x0B1020).opacity(0), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: top * 1.35)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The moving part. Core Animation slides the pictures along by itself, so the
/// app does no work while the clouds drift.
private struct HouseCloudDrift {
    static let night: UInt32 = 0x0E1222

    let sheets: [HouseClouds.Sheet]
    let dark: Double
    let moves: Bool

    /// Exported from the mockup, like the house's own surfaces.
    fileprivate static let pictures: [String: CGImage] = {
        var found: [String: CGImage] = [:]
        for name in ["partly-0", "partly-1", "mostly-0", "mostly-1", "full-0", "full-1"] {
            guard let url = Bundle.main.url(forResource: "House-clouds-\(name)", withExtension: "png"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            found[name] = image
        }
        return found
    }()

    /// The same clouds, darkened for the night. The sky between them stays as it is.
    fileprivate static func picture(_ name: String, dark: Double) -> CGImage? {
        guard let image = pictures[name] else { return nil }
        guard dark > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return image }
        let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: all)
        context.setBlendMode(.sourceAtop)
        context.setFillColor(red: CGFloat((night >> 16) & 0xFF) / 255, green: CGFloat((night >> 8) & 0xFF) / 255,
                             blue: CGFloat(night & 0xFF) / 255, alpha: dark)
        context.fill(all)
        return context.makeImage() ?? image
    }
}

/// The strips of cloud inside a view's layer.
@MainActor
private final class HouseCloudStrips {
    private struct Setup: Equatable {
        var sheets: [HouseClouds.Sheet]
        var dark: Double
        var moves: Bool
        var size: CGSize
    }

    private var shown: Setup?
    private var strips: [CALayer] = []

    /// `isFlipped` is true where y counts down from the top, as on iPhone.
    func show(_ drift: HouseCloudDrift, in layer: CALayer, size: CGSize, isFlipped: Bool) {
        let setup = Setup(sheets: drift.sheets, dark: drift.dark, moves: drift.moves, size: size)
        guard setup != shown, size.width > 0, size.height > 0 else { return }
        shown = setup
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        strips.forEach { $0.removeFromSuperlayer() }
        layer.masksToBounds = true
        strips = drift.sheets.compactMap { sheet in
            guard let picture = HouseCloudDrift.picture(sheet.name, dark: drift.dark) else { return nil }
            let height = (size.height * sheet.height).rounded()
            let width = max(size.width * sheet.width, height * 2.2).rounded(.up)
            let top = (size.height * sheet.top).rounded()
            let count = Int((size.width / width).rounded(.up)) + 2
            // By the clock, so the clouds don't jump when this is built again.
            let time = drift.moves ? Date().timeIntervalSinceReferenceDate : 40
            let start = -CGFloat((time * sheet.speed).truncatingRemainder(dividingBy: Double(width)))
            let strip = CALayer()
            strip.anchorPoint = .zero
            strip.bounds = CGRect(x: 0, y: 0, width: width * CGFloat(count), height: height)
            strip.position = CGPoint(x: start, y: isFlipped ? top : size.height - top - height)
            for index in 0..<count {
                let tile = CALayer()
                tile.frame = CGRect(x: width * CGFloat(index), y: 0, width: width, height: height)
                tile.contents = picture
                strip.addSublayer(tile)
            }
            if drift.moves {
                let slide = CABasicAnimation(keyPath: "position.x")
                slide.fromValue = start
                slide.toValue = start - width
                slide.duration = Double(width) / sheet.speed
                slide.repeatCount = .infinity
                // Leaving the screen for a moment mustn't stop it.
                slide.isRemovedOnCompletion = false
                slide.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
                strip.add(slide, forKey: "drift")
            }
            layer.addSublayer(strip)
            return strip
        }
    }
}

#if os(macOS)
extension HouseCloudDrift: NSViewRepresentable {
    func makeNSView(context: Context) -> HouseCloudView { HouseCloudView() }

    func updateNSView(_ view: HouseCloudView, context: Context) {
        view.drift = self
        view.needsLayout = true
    }
}

private final class HouseCloudView: NSView {
    var drift: HouseCloudDrift?
    private let strips = HouseCloudStrips()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard let drift, let layer else { return }
        strips.show(drift, in: layer, size: bounds.size, isFlipped: false)
    }
}
#else
extension HouseCloudDrift: UIViewRepresentable {
    func makeUIView(context: Context) -> HouseCloudView {
        let view = HouseCloudView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: HouseCloudView, context: Context) {
        view.drift = self
        view.setNeedsLayout()
    }
}

private final class HouseCloudView: UIView {
    var drift: HouseCloudDrift?
    private let strips = HouseCloudStrips()

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let drift else { return }
        strips.show(drift, in: layer, size: bounds.size, isFlipped: true)
    }
}
#endif
