import Foundation

/// Litter-Robot 4 readings Jarvis works out from the hub's saved history
/// (Brian, 2027-01-01): cycles today, the last cycle, when a cat was last
/// detected and the weight trend. Whisker sends the hub each status change as
/// it happens, but not always: on 2027-01-02 a noon visit and cycle never came.
/// The hub still asks every 5 minutes, so the cycle counter catches up, and
/// both are used here. Its "last seen" time isn't: it only moves when the robot
/// drops off or reconnects.
struct LitterHistory: Sendable {
    var cyclesToday: Int?
    var lastCycle: Date?
    /// The last cycle is only known from the counter, which the hub reads
    /// every 5 minutes.
    var lastCycleIsRough = false
    var lastCat: Date?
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

    /// The robot cleaned well after the last visit the hub saw, so it probably
    /// missed one. A cycle normally follows a visit within minutes.
    var mayHaveMissedCat: Bool {
        guard let lastCat, let lastCycle else { return false }
        return lastCycle.timeIntervalSince(lastCat) > 30 * 60
    }

    /// "12:02 PM", or "around 12:05 PM" from the counter.
    var lastCycleText: String? {
        lastCycle.map { (lastCycleIsRough ? "around " : "") + Self.timeText($0) }
    }

    /// "5:43 PM" today, "Jan 1, 5:43 PM" before.
    static func timeText(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? time : date.formatted(.dateTime.month(.abbreviated).day()) + ", " + time
    }

    /// "+0.2 lb since Dec 27", from daily averages.
    var trendText: String? {
        guard weightIsRecent, let first = weights.first, let last = weights.last, weights.count > 1 else { return nil }
        let change = ((last.pounds - first.pounds) * 10).rounded() / 10
        let since = " since " + first.day.formatted(.dateTime.month(.abbreviated).day())
        if change == 0 { return "No change" + since }
        return String(format: "%@%.1f lb", change > 0 ? "+" : "−", abs(change)) + since
    }

    /// Changes whenever one of the readings behind the history does, and at
    /// midnight. The times matter as well as the states: a visit and cycle
    /// while the iPhone was asleep start and end on the same "ready".
    @MainActor
    static func trigger(_ hub: HubStore, _ robot: HubEntity) -> String {
        [Pets.catPart(hub, domain: "sensor", "_visits_today"),
         Pets.robotPart(hub, robot, "_status_code"),
         Pets.robotPart(hub, robot, "_total_cycles"),
         Pets.robotPart(hub, robot, "_pet_weight")]
            .map { "\($0?.state ?? "-")@\($0?.lastChanged?.timeIntervalSince1970 ?? 0)" }.joined(separator: "|")
            + "|\(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)|\(hub.status == .connected)"
    }

    /// Nil when the hub didn't answer, so what's shown already stays.
    @MainActor
    static func load(_ hub: HubStore, _ robot: HubEntity) async -> LitterHistory? {
        if hub.showsLitterSample { return sample }
        var result = LitterHistory()
        let midnight = Calendar.current.startOfDay(for: Date())
        let week = Calendar.current.date(byAdding: .day, value: -7, to: midnight) ?? midnight
        if let status = Pets.robotPart(hub, robot, "_status_code") {
            var changes = await states(hub, status.entityId, since: week)
            guard !changes.isEmpty, !Task.isCancelled else { return nil }
            // The newest change can take a few seconds to reach the history.
            if let at = status.lastChanged, let last = changes.last, at > last.at { changes.append((at, status.state)) }
            result.cyclesToday = starts(of: "ccp", in: changes, since: midnight)
            result.lastCycle = lastEnd(of: "ccp", in: changes)
            result.lastCat = changes.last { $0.state == "cd" }?.at
        }
        if let total = Pets.robotPart(hub, robot, "_total_cycles") {
            var counts = await rows(hub, total.entityId, since: week)
            if let at = total.lastChanged, let last = counts.last, at > last.at { counts.append((at, Double(total.state))) }
            result.add(counted: counts, since: midnight)
        }
        if let visits = Pets.catPart(hub, domain: "sensor", "_visits_today") {
            let counts = await rows(hub, visits.entityId, since: week)
            result.countsVisits = counts.contains { ($0.value ?? 0) > 0 }
        }
        if let weight = Pets.robotPart(hub, robot, "_pet_weight") {
            let readings = await rows(hub, weight.entityId, since: week)
            result.weightIsRecent = changed(readings)
            result.loaded = !readings.isEmpty
            result.weights = await dailyWeights(hub, weight.entityId)
        }
        return result
    }

    /// Adds the cycles only the counter knows about. The counter can move up to
    /// 5 minutes after a cycle the hub did see, so that one isn't taken twice.
    mutating func add(counted rows: [(at: Date, value: Double?)], since midnight: Date) {
        let steps = Self.increases(in: rows)
        guard let last = steps.last else { return }
        let today = steps.filter { $0.at >= midnight }.reduce(0) { $0 + $1.by }
        cyclesToday = max(cyclesToday ?? 0, today)
        if let seen = lastCycle, last.at.timeIntervalSince(seen) <= 10 * 60 { return }
        lastCycle = last.at
        lastCycleIsRough = true
    }

    /// Each time a counter went up, and by how much, across gaps in readings.
    static func increases(in rows: [(at: Date, value: Double?)]) -> [(at: Date, by: Int)] {
        var steps: [(at: Date, by: Int)] = []
        var previous: Double?
        for row in rows {
            guard let value = row.value else { continue }
            if let previous, value > previous { steps.append((row.at, Int(value - previous))) }
            previous = value
        }
        return steps
    }

    private static let gaps: Set<String> = ["unavailable", "unknown"]

    /// How often a status began since a time. One that carries on across a
    /// gap in readings, or from before the first row, isn't a new one.
    static func starts(of code: String, in rows: [(at: Date, state: String)], since start: Date) -> Int {
        var count = 0
        var previous: String?
        for row in rows where !gaps.contains(row.state) {
            if row.state == code, let previous, previous != code, row.at >= start { count += 1 }
            previous = row.state
        }
        return count
    }

    /// When a status last ended, or when it began if the readings stopped
    /// during it. Nil while it has never ended.
    static func lastEnd(of code: String, in rows: [(at: Date, state: String)]) -> Date? {
        var found: Date?
        for (row, next) in zip(rows, rows.dropFirst()) where row.state == code && next.state != code {
            found = gaps.contains(next.state) ? row.at : next.at
        }
        return found
    }

    /// Whether a reading took more than one value, ignoring gaps and zeros.
    static func changed(_ rows: [(at: Date, value: Double?)]) -> Bool {
        Set(rows.compactMap { $0.value }.filter { $0 > 0 }).count > 1
    }

    /// A reading's saved values, oldest first; nil where it was unavailable.
    @MainActor
    private static func rows(_ hub: HubStore, _ entityId: String, since start: Date) async -> [(at: Date, value: Double?)] {
        await states(hub, entityId, since: start).map { ($0.at, Double($0.state)) }
    }

    /// A reading's saved changes, oldest first.
    @MainActor
    private static func states(_ hub: HubStore, _ entityId: String, since start: Date) async -> [(at: Date, state: String)] {
        guard let data = try? await hub.restGet("api/history/period/\(start.ISO8601Format())", query: [
            URLQueryItem(name: "filter_entity_id", value: entityId),
            URLQueryItem(name: "end_time", value: Date().ISO8601Format()),
            URLQueryItem(name: "significant_changes_only", value: "0"),
            URLQueryItem(name: "minimal_response", value: nil),
            URLQueryItem(name: "no_attributes", value: nil),
        ]), let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { return [] }
        return (json.array?.first?.array ?? []).compactMap { row in
            guard let state = row["state"]?.string, let at = HubDate.parse(row["last_changed"]?.string) else { return nil }
            return (at, state)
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

    /// "-JarvisLitterMissed YES" with the sample: a later cycle the hub only
    /// knows from the counter.
    private static var sample: LitterHistory {
        if UserDefaults.standard.bool(forKey: "JarvisLitterMissed") {
            return LitterHistory(cyclesToday: 1, lastCycle: Date().addingTimeInterval(-600), lastCycleIsRough: true,
                                 lastCat: Date().addingTimeInterval(-19 * 3600), loaded: true)
        }
        return LitterHistory(cyclesToday: 3, lastCycle: Date().addingTimeInterval(-3 * 3600 + 780), lastCat: Date().addingTimeInterval(-3 * 3600),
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
