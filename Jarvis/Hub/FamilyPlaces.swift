import CoreLocation
import Foundation
import Observation

/// Where family members are, in words: "Home" when at their own home, or the
/// street address where their phone is. Addresses come from Apple's
/// geocoder on this device and are remembered for the session.
@Observable
@MainActor
final class FamilyPlaces {
    static let shared = FamilyPlaces()

    /// A person's own home, for people who don't live at the main house,
    /// keyed by first name: ["Gillian": "street, town, state"]. Set in
    /// Settings and saved on this device.
    private(set) var homeAddresses: [String: String]
    private var homeSpots: [String: CLLocation] = [:]
    private var streetNames: [String: String] = [:]
    @ObservationIgnored private var pending: Set<String> = []
    @ObservationIgnored private let geocoder = CLGeocoder()
    @ObservationIgnored private var queue: [() async -> Void] = []
    @ObservationIgnored private var working = false

    private static let key = "familyHomes"
    /// Within this many meters of someone's home counts as home.
    private static let homeRadius: CLLocationDistance = 200

    private init() {
        homeAddresses = (UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String]) ?? [:]
        for (name, address) in homeAddresses { locateHome(name, address) }
    }

    func setHome(_ address: String, for name: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        homeAddresses[name] = trimmed.isEmpty ? nil : trimmed
        homeSpots[name] = nil
        UserDefaults.standard.set(homeAddresses, forKey: Self.key)
        if !trimmed.isEmpty { locateHome(name, trimmed) }
    }

    func isHome(_ entity: HubEntity, name: String) -> Bool {
        if entity.state == "home" { return true }
        guard let spot = homeSpots[name], let here = location(entity) else { return false }
        return here.distance(from: spot) <= Self.homeRadius
    }

    /// "Home", a named place from the hub (such as "Work"), or the address.
    func whereabouts(_ entity: HubEntity, name: String) -> String {
        if isHome(entity, name: name) { return "Home" }
        switch entity.state {
        case "unavailable", "unknown": return "Unknown"
        case "not_home": break
        default: return entity.state
        }
        guard let here = location(entity) else { return "Away" }
        let key = String(format: "%.4f,%.4f", here.coordinate.latitude, here.coordinate.longitude)
        if let street = streetNames[key] { return street }
        lookUpStreet(key, here)
        return "Away"
    }

    private func location(_ entity: HubEntity) -> CLLocation? {
        guard let lat = entity["latitude"]?.double, let lon = entity["longitude"]?.double else { return nil }
        return CLLocation(latitude: lat, longitude: lon)
    }

    private func locateHome(_ name: String, _ address: String) {
        enqueue { [weak self] in
            guard let self else { return }
            if let place = try? await self.geocoder.geocodeAddressString(address).first, let spot = place.location {
                self.homeSpots[name] = spot
            }
        }
    }

    private func lookUpStreet(_ key: String, _ here: CLLocation) {
        guard !pending.contains(key) else { return }
        pending.insert(key)
        enqueue { [weak self] in
            guard let self else { return }
            if let place = try? await self.geocoder.reverseGeocodeLocation(here).first {
                let street = [place.subThoroughfare, place.thoroughfare].compactMap { $0 }.joined(separator: " ")
                let parts = [street.isEmpty ? place.name : street, place.locality, place.administrativeArea]
                    .compactMap { $0 }.filter { !$0.isEmpty }
                if !parts.isEmpty { self.streetNames[key] = parts.joined(separator: ", ") }
            }
            self.pending.remove(key)
        }
    }

    /// The geocoder takes one request at a time.
    private func enqueue(_ job: @escaping () async -> Void) {
        queue.append(job)
        guard !working else { return }
        working = true
        Task {
            while !queue.isEmpty {
                let next = queue.removeFirst()
                await next()
            }
            working = false
        }
    }
}
