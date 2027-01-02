import Foundation
import simd

/// The light on the outside of the house: the sun where it really is, as far
/// as the weather lets it through (Brian, 2026-12-29).
struct HouseSky: Equatable {
    /// Degrees clockwise from north, and degrees above the horizon.
    let azimuth: Double
    let elevation: Double
    /// How much direct sun gets through, and how bright the open sky is next
    /// to a clear day. Clouds dim the first and even out the second.
    let sunshine: Double
    let skylight: Double
    /// The rain, snow, fog, wind or storm to draw.
    let falling: HouseWeather.Kind
    /// How far the moon is ahead of the sun, in degrees: 0 new, 90 first
    /// quarter, 180 full, 270 last quarter.
    let moon: Double
    /// How much of the sky is clouds, when that's the whole story: rain, snow
    /// and fog have looks of their own.
    let clouds: Clouds?
    private let isClear: Bool

    enum Clouds: Equatable { case partly, mostly, full }

    enum Hanging: Equatable { case sun, moon }

    /// What to show in the sky behind the house. Only when the weather is
    /// reported sunny or clear, and nothing around dawn and dusk.
    var hanging: Hanging? {
        guard isClear else { return nil }
        if elevation > 0 { return .sun }
        return elevation < -3 ? .moon : nil
    }

    /// Which way the front door faces, in degrees from north. Due west, read
    /// from the county's aerial photo.
    static let front = 270.0

    /// `weather` is the hub's word for it, such as "partlycloudy". Without a
    /// reading, the light is a clear day's.
    init(azimuth: Double, elevation: Double, weather: String?, moon: Double = HouseSky.moon(at: Date())) {
        // Rounded, so the picture isn't redrawn for changes nobody can see.
        self.azimuth = (azimuth * 2).rounded() / 2
        self.elevation = (elevation * 4).rounded() / 4
        falling = HouseWeather.Kind(weather)
        self.moon = moon.rounded()
        isClear = ["sunny", "clear", "clear-night"].contains(weather ?? "")
        switch weather ?? "" {
        case "partlycloudy": clouds = .partly
        // The hub's "windy-variant" is mostly cloudy or overcast, with wind.
        case "mostlycloudy", "windy-variant": clouds = .mostly
        case "cloudy": clouds = .full
        default: clouds = nil
        }
        switch weather ?? "" {
        case "partlycloudy": (sunshine, skylight) = (0.6, 1.1)
        case "mostlycloudy", "windy-variant": (sunshine, skylight) = (0.2, 1.2)
        case "cloudy": (sunshine, skylight) = (0.05, 1.45)
        case "rainy", "lightning", "lightning-rainy", "pouring", "hail": (sunshine, skylight) = (0.02, 1)
        case "snowy", "snowy-rainy": (sunshine, skylight) = (0.05, 1.35)
        case "flurries": (sunshine, skylight) = (0.3, 1.2)
        case "fog": (sunshine, skylight) = (0, 1.2)
        default: (sunshine, skylight) = (1, 1)
        }
    }

    init(at date: Date, latitude: Double, longitude: Double, weather: String?) {
        let sun = Self.sun(at: date, latitude: latitude, longitude: longitude)
        self.init(azimuth: sun.azimuth, elevation: sun.elevation, weather: weather, moon: Self.moon(at: date))
    }

    /// The sun's place in the sky, good to a small fraction of a degree
    /// (the low-precision formulas of the Astronomical Almanac).
    static func sun(at date: Date, latitude: Double, longitude: Double) -> (azimuth: Double, elevation: Double) {
        let radians = Double.pi / 180
        let days = date.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545
        let anomaly = (357.529 + 0.98560028 * days) * radians
        let mean = 280.459 + 0.98564736 * days
        let along = (mean + 1.915 * sin(anomaly) + 0.02 * sin(2 * anomaly)) * radians
        let tilt = (23.439 - 0.00000036 * days) * radians
        let ascension = atan2(cos(tilt) * sin(along), cos(along))
        let declination = asin(sin(tilt) * sin(along))
        let sidereal = (18.697374558 + 24.06570982441908 * days) * 15 + longitude
        let hour = (sidereal.truncatingRemainder(dividingBy: 360)) * radians - ascension
        let here = latitude * radians
        let elevation = asin(sin(here) * sin(declination) + cos(here) * cos(declination) * cos(hour))
        let azimuth = atan2(-sin(hour), tan(declination) * cos(here) - sin(here) * cos(hour))
        return ((azimuth / radians + 360).truncatingRemainder(dividingBy: 360), elevation / radians)
    }

    /// How far the moon is ahead of the sun, in degrees. The biggest terms of
    /// the usual series; within 0.11 degrees of the ephem astronomy library
    /// for 2026 to 2034.
    static func moon(at date: Date) -> Double {
        let radians = Double.pi / 180
        let days = date.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545
        let apart = 297.8502 + 12.19074912 * days
        let e = apart * radians
        let m = (357.5291 + 0.98560028 * days) * radians
        let p = (134.9634 + 13.06499295 * days) * radians
        let f = (93.2721 + 13.22935024 * days) * radians
        var pull = 6.289 * sin(p) + 1.274 * sin(2 * e - p) + 0.658 * sin(2 * e)
        pull += 0.214 * sin(2 * p) - 0.186 * sin(m) - 0.114 * sin(2 * f)
        pull += 0.059 * sin(2 * e - 2 * p) + 0.057 * sin(2 * e - m - p) + 0.053 * sin(2 * e + p)
        pull += 0.046 * sin(2 * e - m) - 0.041 * sin(m - p) - 0.035 * sin(e) - 0.031 * sin(m + p)
        let sunPull = 1.915 * sin(m) + 0.02 * sin(2 * m)
        let whole = (apart + pull - sunPull).truncatingRemainder(dividingBy: 360)
        return whole < 0 ? whole + 360 : whole
    }

    // MARK: What the lights do

    /// 0 while the sun is down, 1 once it's well up.
    var up: Double { Self.ramp(-0.8, 7, elevation) }
    /// 0 at night, 1 by day, in between at dawn and dusk.
    var day: Double { Self.ramp(-7, 10, elevation) }
    /// 0 for a low orange sun, 1 for a high white one.
    var white: Double { Self.ramp(2, 28, elevation) }

    /// Toward the sun, in the model: z points to the street, and the garage
    /// is at the low end of x.
    var toSun: SIMD3<Float> {
        let turn = (azimuth - Self.front) * .pi / 180, height = elevation * .pi / 180
        return SIMD3(Float(-sin(turn) * cos(height)), Float(sin(height)), Float(cos(turn) * cos(height)))
    }

    static func ramp(_ low: Double, _ high: Double, _ value: Double) -> Double {
        let part = min(max((value - low) / (high - low), 0), 1)
        return part * part * (3 - 2 * part)
    }
}
