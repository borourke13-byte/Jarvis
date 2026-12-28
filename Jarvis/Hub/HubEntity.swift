import Foundation

/// One device or service as the hub reports it, such as "climate.living_room".
struct HubEntity: Identifiable, Hashable {
    let entityId: String
    var state: String
    var attributes: [String: JSONValue]
    var lastChanged: Date?
    var lastUpdated: Date?

    var id: String { entityId }

    var domain: String {
        String(entityId.split(separator: ".").first ?? "")
    }

    var name: String {
        attributes["friendly_name"]?.string ?? entityId
    }

    /// The hub can't reach the device right now.
    var isOffline: Bool {
        state == "unavailable" || state == "unknown"
    }

    /// Whether the hub will take a command for it. "unknown" is fine: a lock
    /// whose car never reports locked or unlocked, and a button that hasn't
    /// been pressed yet, both say "unknown" and still work.
    var takesCommands: Bool { state != "unavailable" }

    var isOn: Bool {
        switch state {
        case "on", "playing", "paused", "idle", "heat", "cool", "heat_cool", "auto", "open":
            return true
        default:
            return false
        }
    }

    subscript(attribute: String) -> JSONValue? {
        attributes[attribute]
    }

    init?(json: JSONValue) {
        guard let id = json["entity_id"]?.string, let state = json["state"]?.string else { return nil }
        self.entityId = id
        self.state = state
        self.attributes = json["attributes"]?.object ?? [:]
        self.lastChanged = HubDate.parse(json["last_changed"]?.string)
        self.lastUpdated = HubDate.parse(json["last_updated"]?.string)
    }

    init(entityId: String, state: String, attributes: [String: JSONValue] = [:]) {
        self.entityId = entityId
        self.state = state
        self.attributes = attributes
    }
}

/// A calendar event, read from the hub (Apple calendar is read-only there).
struct CalendarEvent: Identifiable, Hashable {
    let id: String
    let calendarName: String
    let summary: String
    let start: Date
    let end: Date?
    let isAllDay: Bool
    let location: String?
}

struct ForecastDay: Identifiable, Hashable {
    let date: Date
    let condition: String
    let high: Double?
    let low: Double?
    let precipitationChance: Double?
    var id: Date { date }
}
