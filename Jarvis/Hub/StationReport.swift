import Foundation
import Observation

/// How hard it's raining or snowing, and how much of the sky is clouds. The hub's National Weather Service
/// connector only says "rainy" or "snowy", and "cloudy" for mostly cloudy and
/// overcast alike, so the rest comes from the
/// same weather station's own latest report. Only the station's public code
/// (from the hub) is sent, never where the house is.
@Observable
@MainActor
final class StationReport {
    static let shared = StationReport()

    private(set) var isHeavyRain = false
    private(set) var isFlurries = false
    private(set) var isMostlyCloudy = false
    /// The station's own words, such as "Haze".
    private(set) var words: String?
    private var measured: Date?
    @ObservationIgnored private var asked: Date?

    /// Stations report about once an hour, so an older report says nothing about now.
    private var isCurrent: Bool { measured.map { Date().timeIntervalSince($0) < 90 * 60 } ?? false }

    /// Light snow counts as flurries while it's still easy to see this far
    /// through it: 3 miles, in meters, with a little room for rounding.
    private static let flurriesVisibility = 4800.0

    /// The hub's word for the weather, or a closer one: "pouring" for heavy
    /// rain, "flurries" for very light snow, "mostlycloudy" when the sky still
    /// has gaps.
    func refine(_ state: String) -> String {
        guard isCurrent else { return state }
        switch state {
        case "rainy" where isHeavyRain: return "pouring"
        case "snowy" where isFlurries: return "flurries"
        case "cloudy" where isMostlyCloudy: return "mostlycloudy"
        default: return state
        }
    }

    var currentWords: String? { isCurrent ? words : nil }

    /// Asks at most every five minutes.
    func refresh(_ hub: HubStore) async {
        guard hub.weatherIsNWS, let station = hub.weatherEntity?.name.split(separator: " ").last.map(String.init),
              station.wholeMatch(of: /[A-Z][A-Z0-9]{3,4}/) != nil,
              asked.map({ Date().timeIntervalSince($0) >= 300 }) ?? true,
              let url = URL(string: "https://api.weather.gov/stations/\(station)/observations/latest") else { return }
        asked = Date()
        var request = URLRequest(url: url)
        request.setValue(NewsSources.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/geo+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let report = try? JSONDecoder().decode(JSONValue.self, from: data)["properties"] else { return }
        read(report)
    }

    func read(_ report: JSONValue) {
        measured = HubDate.parse(report["timestamp"]?.string)
        words = report["textDescription"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        let text = (words ?? "").lowercased()
        let falling = (report["presentWeather"]?.array ?? []).map {
            (what: $0["weather"]?.string ?? "", strength: $0["intensity"]?.string ?? "")
        }
        isHeavyRain = text.contains("heavy rain")
            || falling.contains { $0.what.contains("rain") && $0.strength == "heavy" }
        let snow = falling.filter { $0.what.hasPrefix("snow") }
        let isLight = snow.isEmpty ? text.contains("light snow") : snow.allSatisfy { $0.strength == "light" }
        // The report gives visibility in meters.
        let sight = report["visibility"]?["value"]?.double ?? 0
        // Each layer says how much it covers: BKN is broken, with gaps; OVC is
        // overcast, and VV a sky that can't be seen at all.
        let layers = (report["cloudLayers"]?.array ?? []).compactMap { $0["amount"]?.string }
        isMostlyCloudy = layers.isEmpty
            ? text.contains("mostly cloudy")
            : layers.contains("BKN") && !layers.contains("OVC") && !layers.contains("VV")
        isFlurries = text.contains("flurr") || (isLight && sight >= Self.flurriesVisibility)
    }
}
