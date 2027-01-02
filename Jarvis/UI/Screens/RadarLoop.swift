import SwiftUI
import ImageIO

/// The National Weather Service's animated radar loop from KILN, the radar of
/// the Wilmington, Ohio office that serves Delaware County. The radar sits
/// about 60 miles southwest of Powell. Refreshed every five minutes.
struct RadarLoop: View {
    static let station = "KILN"
    static let url = URL(string: "https://radar.weather.gov/ridge/standard/\(station)_loop.gif")!

    @State private var frames: [CGImage] = []
    @State private var delays: [Double] = []
    @State private var failed = false
    @State private var loadedAt: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Rectangle().fill(Color(hex: 0x1E2A36))
                if frames.isEmpty {
                    if failed {
                        Label("The radar couldn't be loaded", systemImage: "wifi.exclamationmark")
                            .foregroundStyle(Theme.secondary)
                    } else {
                        ProgressView()
                    }
                } else {
                    TimelineView(.animation(minimumInterval: 0.1)) { context in
                        Image(decorative: frame(at: context.date), scale: 1)
                            .resizable()
                            .interpolation(.medium)
                            .scaledToFit()
                    }
                }
            }
            .aspectRatio(600 / 550, contentMode: .fit)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityLabel("Animated weather radar for central Ohio")
            Text("National Weather Service radar \(Self.station), near Wilmington, Ohio, about 60 miles southwest of Powell. Powell is just north of Columbus on the map." + (loadedAt.map { " Updated \($0.relativeText)." } ?? ""))
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
        }
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(nanoseconds: 300 * 1_000_000_000)
            }
        }
    }

    /// Which frame to show now, honoring each frame's own delay.
    private func frame(at date: Date) -> CGImage {
        let total = delays.reduce(0, +)
        guard total > 0 else { return frames[0] }
        var position = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: total)
        for (index, delay) in delays.enumerated() {
            if position < delay { return frames[index] }
            position -= delay
        }
        return frames[frames.count - 1]
    }

    private func load() async {
        var request = URLRequest(url: Self.url)
        request.setValue(NewsSources.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            if frames.isEmpty { failed = true }
            return
        }
        var newFrames: [CGImage] = []
        var newDelays: [Double] = []
        for index in 0..<CGImageSourceGetCount(source) {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.2
            newFrames.append(image)
            newDelays.append(max(delay, 0.05))
        }
        guard !newFrames.isEmpty else {
            if frames.isEmpty { failed = true }
            return
        }
        // Linger on the latest picture before the loop starts again.
        newDelays[newDelays.count - 1] = max(newDelays[newDelays.count - 1], 1.5)
        frames = newFrames
        delays = newDelays
        failed = false
        loadedAt = Date()
    }
}
