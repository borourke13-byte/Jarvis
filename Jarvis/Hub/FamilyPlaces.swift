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
    /// What to call each of those homes, such as "Gi's Home". Anyone whose
    /// phone is there is shown at that name.
    private(set) var homeNames: [String: String]
    private var homeSpots: [String: CLLocation] = [:]
    private var streetNames: [String: String] = [:]
    @ObservationIgnored private var pending: Set<String> = []
    @ObservationIgnored private let geocoder = CLGeocoder()
    @ObservationIgnored private var queue: [() async -> Void] = []
    @ObservationIgnored private var working = false

    private static let key = "familyHomes"
    private static let namesKey = "familyHomeNames"
    /// Homes Brian gave in chat (2026-12-02), used until changed in Settings.
    private static let starting: [String: (address: String, name: String)] = [
        "Gillian": ("195 Southern Valley Ct, Mars, PA", "Gi's Home"),
        // Brian, 2026-12-04.
        "Max": ("128 Center St, Findlay, OH", "Max's House"),
    ]
    /// Within this many meters of someone's home counts as home.
    private static let homeRadius: CLLocationDistance = 200

    private init() {
        homeAddresses = (UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String]) ?? [:]
        homeNames = (UserDefaults.standard.dictionary(forKey: Self.namesKey) as? [String: String]) ?? [:]
        for (person, home) in Self.starting {
            if homeAddresses[person] == nil { homeAddresses[person] = home.address }
            if homeNames[person] == nil { homeNames[person] = home.name }
        }
        for (name, address) in homeAddresses { locateHome(name, address) }
    }

    func setHome(_ address: String, for name: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        homeAddresses[name] = trimmed.isEmpty ? nil : trimmed
        homeSpots[name] = nil
        UserDefaults.standard.set(homeAddresses, forKey: Self.key)
        if !trimmed.isEmpty { locateHome(name, trimmed) }
    }

    func setHomeName(_ label: String, for name: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        homeNames[name] = trimmed.isEmpty ? nil : trimmed
        UserDefaults.standard.set(homeNames, forKey: Self.namesKey)
    }

    /// "Gi's Home" for Gillian's, or "Gillian's home" when no name was given.
    func homeName(for person: String) -> String {
        homeNames[person] ?? "\(person)'s home"
    }

    /// The family home (other than this house) the entity is at, if any.
    private func familyHome(at here: CLLocation) -> String? {
        homeSpots
            .filter { here.distance(from: $0.value) <= Self.homeRadius }
            .min { here.distance(from: $0.value) < here.distance(from: $1.value) }?
            .key
    }

    func isHome(_ entity: HubEntity, name: String) -> Bool {
        if entity.state == "home" { return true }
        guard let spot = homeSpots[name], let here = location(entity) else { return false }
        return here.distance(from: spot) <= Self.homeRadius
    }

    /// "Home", a named place from the hub (such as "Work"), or the address.
    func whereabouts(_ entity: HubEntity, name: String) -> String {
        if entity.state == "home" { return "Home" }
        // At a family member's home: its name, such as "Gi's Home".
        if let here = location(entity) { writeCheck(entity, name: name, here: here) }
        if let here = location(entity), let person = familyHome(at: here) {
            return homeName(for: person)
        }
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

    /// Temporary: for each person, how far their phone is from each family
    /// home and how fresh the hub's reading is (no positions), in
    /// Application Support/Jarvis/family-check.txt, to sort out "Gi's Home".
    @ObservationIgnored private var checkLines: [String: String] = [:]
    private func writeCheck(_ entity: HubEntity, name: String, here: CLLocation) {
        let now = Date()
        func age(_ date: Date?) -> String {
            date.map { "\(Int(now.timeIntervalSince($0) / 60)) min" } ?? "-"
        }
        let distances = homeSpots.keys.sorted().map { "\($0)=\(Int(here.distance(from: homeSpots[$0]!))) m" }
        let line = [
            "\(name) (\(entity.entityId))",
            "state=\(entity.state)",
            "distance to homes: \(distances.isEmpty ? "homes not located yet" : distances.joined(separator: ", "))",
            "gps_accuracy=\(entity["gps_accuracy"]?.double.map { "\(Int($0)) m" } ?? "-")",
            "low_power_mode=\(entity["low_power_mode"]?.bool.map { "\($0)" } ?? "-")",
            "device_status=\(entity["device_status"]?.string ?? "-")",
            "updated \(age(entity.lastUpdated)) ago, changed \(age(entity.lastChanged)) ago",
        ].joined(separator: " | ")
        // Rewrite only when something changed (ages count in whole minutes).
        if checkLines[name] == line { return }
        checkLines[name] = line
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let folder = base.appendingPathComponent("Jarvis", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = "written " + ISO8601DateFormatter().string(from: now)
        try? ([stamp] + checkLines.keys.sorted().compactMap { checkLines[$0] }).joined(separator: "\n")
            .write(to: folder.appendingPathComponent("family-check.txt"), atomically: true, encoding: .utf8)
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
