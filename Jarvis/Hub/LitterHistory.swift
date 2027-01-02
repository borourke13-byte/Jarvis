import Foundation

/// Litter-Robot 4 readings Jarvis works out from the hub's saved history
/// (Brian, 2027-01-01): cycles today, the last visit and the weight trend.
struct LitterHistory: Sendable {
    var cyclesToday: Int?
    var lastVisit: Date?
    /// False when the visit happened while the hub wasn't getting readings,
    /// so it only knows the visit was before `lastVisit`.
    var lastVisitKnown = true
    /// Whisker counts visits from weigh-ins, so without any the hub says 0
    /// however often the cat goes in. Only true once the hub has counted a
    /// visit in the last week (Brian's log, 2027-01-01).
    var countsVisits = false
    /// Whether the robot's weight changed in the last week. It keeps its last
    /// reading for good, and a real weigh-in is never the same to 0.01 lb.
    var weightIsRecent = false
    /// The hub answered with the weight's history, so "no new weight" is known.
    var loaded = false
    /// Average weight per day, oldest first.
    var weights: [(day: Date, pounds: Double)] = []

    /// The hub asks Whisker every few minutes, so a visit's time is "about".
    var lastVisitText: String? {
        guard let lastVisit else { return nil }
        let time = lastVisit.formatted(date: .omitted, time: .shortened)
        let when = Calendar.current.isDateInToday(lastVisit)
            ? time : lastVisit.formatted(.dateTime.month(.abbreviated).day()) + ", " + time
        return (lastVisitKnown ? "About " : "Before ") + when
    }

    /// "+0.2 lb since Dec 27", from daily averages.
    var trendText: String? {
        guard weightIsRecent, let first = weights.first, let last = weights.last, weights.count > 1 else { return nil }
        let change = ((last.pounds - first.pounds) * 10).rounded() / 10
        let since = " since " + first.day.formatted(.dateTime.month(.abbreviated).day())
        if change == 0 { return "No change" + since }
        return String(format: "%@%.1f lb", change > 0 ? "+" : "−", abs(change)) + since
    }

    /// Changes whenever one of the readings behind the history does.
    @MainActor
    static func trigger(_ hub: HubStore, _ robot: HubEntity) -> String {
        [Pets.catPart(hub, domain: "sensor", "_visits_today"),
         Pets.robotPart(hub, robot, "_total_cycles"),
         Pets.robotPart(hub, robot, "_pet_weight")]
            .map { $0?.state ?? "-" }.joined(separator: "|")
    }

    @MainActor
    static func load(_ hub: HubStore, _ robot: HubEntity) async -> LitterHistory {
        if hub.showsLitterSample { return sample }
        var result = LitterHistory()
        let midnight = Calendar.current.startOfDay(for: Date())
        if let cycles = Pets.robotPart(hub, robot, "_total_cycles"), let now = Pets.number(cycles) {
            result.cyclesToday = cyclesToday(await rows(hub, cycles.entityId, since: midnight), now: now, midnight: midnight)
        }
        let week = Calendar.current.date(byAdding: .day, value: -7, to: midnight) ?? midnight
        if let visits = Pets.catPart(hub, domain: "sensor", "_visits_today") {
            let counts = await rows(hub, visits.entityId, since: week)
            result.countsVisits = counts.contains { ($0.value ?? 0) > 0 }
            if let last = lastVisit(counts) {
                result.lastVisit = last.at
                result.lastVisitKnown = last.known
            }
        }
        if let weight = Pets.robotPart(hub, robot, "_pet_weight") {
            let readings = await rows(hub, weight.entityId, since: week)
            result.weightIsRecent = changed(readings)
            result.loaded = !readings.isEmpty
            result.weights = await dailyWeights(hub, weight.entityId)
        }
        return result
    }

    /// Cycles since midnight. Nil unless the hub had a reading at midnight.
    static func cyclesToday(_ rows: [(at: Date, value: Double?)], now: Double, midnight: Date) -> Int? {
        guard let first = rows.first, let start = first.value,
              first.at <= midnight.addingTimeInterval(60), now >= start else { return nil }
        return Int(now - start)
    }

    /// Whether a reading took more than one value, ignoring gaps and zeros.
    static func changed(_ rows: [(at: Date, value: Double?)]) -> Bool {
        Set(rows.compactMap { $0.value }.filter { $0 > 0 }).count > 1
    }

    /// When the day's visit count last went up. The count starts again from
    /// zero each day. A rise right after a gap in readings only says the visit
    /// was before then.
    static func lastVisit(_ rows: [(at: Date, value: Double?)]) -> (at: Date, known: Bool)? {
        var found: (at: Date, known: Bool)?
        var previous: (at: Date, value: Double)?
        var gap = false
        for row in rows {
            guard let value = row.value else { gap = true; continue }
            if let before = previous {
                let sameDay = Calendar.current.isDate(before.at, inSameDayAs: row.at)
                if value > (sameDay ? before.value : 0) { found = (row.at, !gap) }
            }
            previous = (row.at, value)
            gap = false
        }
        return found
    }

    /// A reading's saved changes, oldest first; nil where it was unavailable.
    @MainActor
    private static func rows(_ hub: HubStore, _ entityId: String, since start: Date) async -> [(at: Date, value: Double?)] {
        guard let data = try? await hub.restGet("api/history/period/\(start.ISO8601Format())", query: [
            URLQueryItem(name: "filter_entity_id", value: entityId),
            URLQueryItem(name: "end_time", value: Date().ISO8601Format()),
            URLQueryItem(name: "significant_changes_only", value: "0"),
            URLQueryItem(name: "minimal_response", value: nil),
            URLQueryItem(name: "no_attributes", value: nil),
        ]), let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { return [] }
        return (json.array?.first?.array ?? []).compactMap { row in
            guard let state = row["state"]?.string, let at = HubDate.parse(row["last_changed"]?.string) else { return nil }
            return (at, Double(state))
        }
    }

    /// The hub's long-term daily averages, for the last 30 days.
    @MainActor
    private static func dailyWeights(_ hub: HubStore, _ entityId: String) async -> [(day: Date, pounds: Double)] {
        let start = Date().addingTimeInterval(-30 * 24 * 3600).ISO8601Format()
        guard let result = try? await hub.request([
            "type": "recorder/statistics_during_period",
            "start_time": .string(start),
            "statistic_ids": .array([.string(entityId)]),
            "period": "day",
            "types": .array([.string("mean")]),
        ]) else { return [] }
        return (result[entityId]?.array ?? []).compactMap { row in
            guard let mean = row["mean"]?.double, mean > 0, let start = row["start"]?.double else { return nil }
            // The hub sends milliseconds.
            return (Date(timeIntervalSince1970: start / 1000), mean)
        }
    }

    private static var sample: LitterHistory {
        LitterHistory(cyclesToday: 3, lastVisit: Date().addingTimeInterval(-3 * 3600),
                      countsVisits: !UserDefaults.standard.bool(forKey: "JarvisLitterNoWeight"),
                      weightIsRecent: !UserDefaults.standard.bool(forKey: "JarvisLitterNoWeight"),
                      loaded: true,
                      weights: [(Date().addingTimeInterval(-5 * 24 * 3600), 11.2), (Date(), 11.4)])
    }
}

/// One labeled reading on the Pets page.
struct PetFact: Identifiable {
    let title: String
    let value: String
    var id: String { title }

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }
}

/// The Litter-Robot's other readings, as rows for its page. Status only.
extension Pets {
    /// One of the robot's readings, including "unknown" (such as the sleep
    /// times while sleep mode is off), but not while it's unavailable.
    private static func reading(_ hub: HubStore, _ domain: String, _ suffix: String) -> HubEntity? {
        hub.list(platform: "litterrobot", domain: domain).first { $0.entityId.hasSuffix(suffix) && $0.state != "unavailable" }
    }

    static func robotUse(_ hub: HubStore, _ robot: HubEntity, cyclesToday: Int?) -> [PetFact] {
        var rows: [PetFact] = []
        if let cyclesToday { rows.append(PetFact("Cycles today", "\(cyclesToday)")) }
        if let total = number(robotPart(hub, robot, "_total_cycles")) {
            rows.append(PetFact("Total cycles", Int(total).formatted()))
        }
        if let power = robotPart(hub, robot, domain: "binary_sensor", "_power_status") {
            rows.append(PetFact("Power", power.state == "on" ? "Plugged in" : "Not plugged in"))
        }
        if let sleeping = robotPart(hub, robot, domain: "binary_sensor", "_sleeping") {
            rows.append(PetFact("Sleeping now", sleeping.state == "on" ? "Yes" : "No"))
        }
        // Unknown without a litter hopper, so the row stays away.
        if let hopper = robotPart(hub, robot, "_hopper_status") {
            rows.append(PetFact("Litter hopper", hopperStatus[hopper.state] ?? words(hopper.state)))
        }
        return rows
    }

    static func robotSettings(_ hub: HubStore, _ robot: HubEntity) -> [PetFact] {
        var rows: [PetFact] = []
        if let start = reading(hub, "sensor", "_sleep_mode_start_time"), let end = reading(hub, "sensor", "_sleep_mode_end_time") {
            if let from = HubDate.parse(start.state), let to = HubDate.parse(end.state) {
                rows.append(PetFact("Sleep schedule", from.formatted(date: .omitted, time: .shortened)
                             + " to " + to.formatted(date: .omitted, time: .shortened)))
            } else {
                rows.append(PetFact("Sleep schedule", "Off"))
            }
        }
        if let wait = robotPart(hub, robot, domain: "select", "_clean_cycle_wait_time_minutes") {
            rows.append(PetFact("Wait before cleaning", "\(wait.state) min"))
        }
        if let light = robotPart(hub, robot, domain: "select", "_globe_light") {
            rows.append(PetFact("Night light", words(light.state)))
        }
        if let brightness = robotPart(hub, robot, domain: "select", "_globe_brightness") {
            rows.append(PetFact("Night light brightness", words(brightness.state)))
        }
        if let panel = robotPart(hub, robot, domain: "select", "_panel_brightness") {
            rows.append(PetFact("Panel brightness", words(panel.state)))
        }
        if let lock = robotPart(hub, robot, domain: "switch", "_panel_lockout") {
            rows.append(PetFact("Panel buttons", lock.state == "on" ? "Locked" : "Unlocked"))
        }
        return rows
    }

    private static let hopperStatus: [String: String] = [
        "motor_fault_short": "Motor shorted", "motor_ot_amps": "Motor overloaded",
        "motor_disconnected": "Motor disconnected",
    ]
}
