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
    /// The rain, snow or fog to draw.
    let falling: HouseWeather.Kind

    /// Which way the front door faces, in degrees from north. Due west, read
    /// from the county's aerial photo.
    static let front = 270.0

    /// `weather` is the hub's word for it, such as "partlycloudy". Without a
    /// reading, the light is a clear day's.
    init(azimuth: Double, elevation: Double, weather: String?) {
        // Rounded, so the picture isn't redrawn for changes nobody can see.
        self.azimuth = (azimuth * 2).rounded() / 2
        self.elevation = (elevation * 4).rounded() / 4
        falling = HouseWeather.Kind(weather)
        switch weather ?? "" {
        case "partlycloudy", "windy-variant": (sunshine, skylight) = (0.6, 1.1)
        case "cloudy": (sunshine, skylight) = (0.07, 1.25)
        case "rainy", "lightning", "lightning-rainy", "pouring", "hail": (sunshine, skylight) = (0.02, 1)
        case "snowy", "snowy-rainy": (sunshine, skylight) = (0.05, 1.35)
        case "fog": (sunshine, skylight) = (0, 1.2)
        default: (sunshine, skylight) = (1, 1)
        }
    }

    init(at date: Date, latitude: Double, longitude: Double, weather: String?) {
        let sun = Self.sun(at: date, latitude: latitude, longitude: longitude)
        self.init(azimuth: sun.azimuth, elevation: sun.elevation, weather: weather)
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
