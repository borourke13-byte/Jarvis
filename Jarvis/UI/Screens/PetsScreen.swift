import SwiftUI

/// Pets (Brian, 2026-12-27): Benji's Fi collar, the Whisker Litter-Robot 4,
/// and the Halo collar once it's on the hub. Status only, except the collar
/// light; Fi's Lost Mode and the Litter-Robot's settings are never changed here.
@MainActor
enum Pets {
    static func collars(_ hub: HubStore) -> [HubEntity] { FamilyList.pets(hub) }

    static func part(_ hub: HubStore, _ pet: HubEntity, domain: String = "sensor", _ suffix: String) -> HubEntity? {
        hub.siblings(of: pet).first { $0.domain == domain && $0.entityId.hasSuffix(suffix) && !$0.isOffline }
    }

    static func number(_ entity: HubEntity?) -> Double? { entity.flatMap { Double($0.state) } }

    static func litterRobot(_ hub: HubStore) -> HubEntity? { hub.list(platform: "litterrobot", domain: "vacuum").first }

    static func robotPart(_ hub: HubStore, _ robot: HubEntity, domain: String = "sensor", _ suffix: String) -> HubEntity? {
        hub.list(platform: "litterrobot", domain: domain).first { $0.entityId.hasSuffix(suffix) && !$0.isOffline }
    }

    /// The Litter-Robot's status code in words (pylitterbot's LitterBoxStatus).
    static let robotStatus: [String: String] = [
        "br": "Bonnet removed", "ccc": "Clean cycle complete", "ccp": "Cleaning", "cd": "Cat detected",
        "csf": "Cat sensor fault", "csi": "Cat sensor interrupted", "cst": "Cat sensor timing",
        "df1": "Drawer almost full, 2 cycles left", "df2": "Drawer almost full, 1 cycle left", "dfs": "Drawer full",
        "dhf": "Dump and home position fault", "dpf": "Dump position fault", "ec": "Emptying",
        "hpf": "Home position fault", "off": "Off", "offline": "Offline", "otf": "Over torque fault",
        "p": "Clean cycle paused", "pd": "Pinch detected", "pwrd": "Powering down", "pwru": "Powering up",
        "rdy": "Ready", "scf": "Cat sensor fault at startup", "sdf": "Drawer full at startup", "spf": "Pinch detected at startup",
    ]

    static let drawerCodes: Set<String> = ["df1", "df2", "dfs", "sdf"]
    /// Brian, 2026-12-27: the drawer counts as full only from 90% on the gauge.
    static let fullAt: Double = 90
    /// "Getting full" from 75% (Brian, 2026-12-27).
    static let gettingFullAt: Double = 75

    static func drawerGettingFull(_ hub: HubStore, _ robot: HubEntity) -> Bool {
        guard let drawer = drawer(hub, robot) else { return false }
        return drawer >= gettingFullAt && drawer < fullAt
    }

    static func drawer(_ hub: HubStore, _ robot: HubEntity) -> Double? {
        number(robotPart(hub, robot, "_waste_drawer"))
    }

    /// When the robot last checked in with Whisker's cloud. Readings don't
    /// change between check-ins, so an old one means they're stale.
    static func lastSeen(_ hub: HubStore, _ robot: HubEntity) -> Date? {
        robotPart(hub, robot, "_last_seen").flatMap { HubDate.parse($0.state) }
    }

    /// "Not heard from since Dec 27, 4:39 PM" when over two hours old.
    static func staleText(_ hub: HubStore, _ robot: HubEntity) -> String? {
        guard let seen = lastSeen(hub, robot), Date().timeIntervalSince(seen) > 2 * 3600 else { return nil }
        return "not heard from since " + seen.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    static func code(_ hub: HubStore, _ robot: HubEntity) -> String? {
        robotPart(hub, robot, "_status_code")?.state.lowercased()
    }

    /// The robot's own drawer sensor says full but the gauge is under 90%.
    static func drawerSensorEarly(_ hub: HubStore, _ robot: HubEntity) -> Bool {
        guard let code = code(hub, robot), drawerCodes.contains(code), let drawer = drawer(hub, robot) else { return false }
        return drawer < fullAt
    }

    static func robotStatusText(_ hub: HubStore, _ robot: HubEntity) -> String {
        if robot.isOffline { return "Offline" }
        if drawerSensorEarly(hub, robot) { return drawerGettingFull(hub, robot) ? "Drawer getting full" : "Ready" }
        if code(hub, robot) == "rdy", drawerGettingFull(hub, robot) { return "Drawer getting full" }
        let current = code(hub, robot)
        if let drawer = drawer(hub, robot), drawer >= fullAt,
           current == nil || current == "rdy" || drawerCodes.contains(current ?? "") {
            return "Drawer full"
        }
        if let code = code(hub, robot), let text = robotStatus[code] { return text }
        return robot.state.capitalized
    }

    /// Needs emptying or attention: a fault, or the drawer at 90% or more.
    /// The robot's drawer sensor reading full below 90% is not counted.
    static func robotNeedsAttention(_ hub: HubStore, _ robot: HubEntity) -> Bool {
        if let drawer = drawer(hub, robot), drawer >= fullAt { return true }
        guard let code = code(hub, robot) else { return robot.state.lowercased() == "error" && !drawerSensorEarly(hub, robot) }
        if drawerCodes.contains(code) { return false }
        return !["rdy", "ccc", "ccp", "cd", "ec", "p", "pwru", "pwrd"].contains(code)
    }

    /// The cat's name, shown like Benji's (Brian, 2026-12-27).
    static let catName = "Gato"

    /// Gato's two latest weigh-ins from the hub's history of the
    /// Litter-Robot's per-visit weight. The hub
    /// records a reading only when it changes, so two equal weigh-ins in a
    /// row count as one. Returns the newest first.
    static func catWeighIns(_ hub: HubStore) async -> [Double] {
        // The robot's weight from each visit. The cat profile's weight is a
        // guess Brian entered, so it isn't used (Brian, 2026-12-27).
        guard let robot = litterRobot(hub), let sensor = robotPart(hub, robot, "_pet_weight") else { return [] }
        var report = "weight-history \(Date().ISO8601Format())\n"
        let values = await history(hub, sensor.entityId, report: &report)
        writeWeightCheck(report)
        return Array(values.suffix(2).map(\.value).reversed())
    }

    /// Distinct numeric values of a sensor over 90 days, oldest first.
    private static func history(_ hub: HubStore, _ entityId: String, report: inout String) async -> [(value: Double, at: String)] {
        let start = Date().addingTimeInterval(-90 * 24 * 3600).ISO8601Format()
        do {
            let data = try await hub.restGet("api/history/period/\(start)", query: [
                URLQueryItem(name: "filter_entity_id", value: entityId),
                // Without end_time the hub returns only one day from the start.
                URLQueryItem(name: "end_time", value: Date().ISO8601Format()),
                URLQueryItem(name: "significant_changes_only", value: "0"),
                URLQueryItem(name: "minimal_response", value: nil),
                URLQueryItem(name: "no_attributes", value: nil),
            ])
            let json = try JSONDecoder().decode(JSONValue.self, from: data)
            let rows = json.array?.first?.array ?? []
            var values: [(value: Double, at: String)] = []
            for row in rows {
                guard let text = row["state"]?.string, let value = Double(text), value > 0 else { continue }
                if values.last?.value != value { values.append((value, row["last_changed"]?.string ?? "?")) }
            }
            report += "\(entityId): rows=\(rows.count) distinct=\(values.count)\n"
            for item in values.suffix(10) { report += "  \(item.at)  \(item.value)\n" }
            return values
        } catch {
            report += "\(entityId): FAILED \(HubStore.describe(error))\n"
            return []
        }
    }

    /// Walks Fi finished today: each finished walk changes the "last completed
    /// walk" sensor to that walk's end time, so its history since midnight
    /// lists today's walks. Benji's Halo comes off for walks, so Fi is the
    /// source for walks (Brian, 2026-12-27). Nil when the history can't be read.
    static func fiWalksToday(_ hub: HubStore, _ pet: HubEntity) async -> (count: Int, meters: Double?)? {
        guard let sensor = part(hub, pet, "_last_completed_walk") else { return nil }
        let midnight = Calendar.current.startOfDay(for: Date())
        // Full rows (not minimal_response), so each walk's distance_m comes along.
        guard let data = try? await hub.restGet("api/history/period/\(midnight.ISO8601Format())", query: [
            URLQueryItem(name: "filter_entity_id", value: sensor.entityId),
            URLQueryItem(name: "end_time", value: Date().ISO8601Format()),
            URLQueryItem(name: "significant_changes_only", value: "0"),
        ]), let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        var walks: [String: Double?] = [:]
        for row in json.array?.first?.array ?? [] {
            guard let text = row["state"]?.string, let end = HubDate.parse(text), end >= midnight else { continue }
            walks[text] = row["attributes"]?["distance_m"]?.double
        }
        // The current reading too, in case the history is empty.
        if let end = HubDate.parse(sensor.state), end >= midnight {
            walks[sensor.state] = sensor["distance_m"]?.double
        }
        let distances = walks.values.compactMap { $0 }
        return (walks.count, distances.isEmpty ? nil : distances.reduce(0, +))
    }

    private static func writeWeightCheck(_ note: String) {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let folder = base.appendingPathComponent("Jarvis", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? note.write(to: folder.appendingPathComponent("weight-history-check.txt"), atomically: true, encoding: .utf8)
    }

    /// The cat's profile (its weight, visits and photo) from the Litter-Robot connector.
    static func catPart(_ hub: HubStore, domain: String, _ suffix: String) -> HubEntity? {
        hub.list(platform: "litterrobot", domain: domain).first {
            !$0.entityId.contains("litter_robot") && $0.entityId.hasSuffix(suffix) && !$0.isOffline
        }
    }

    static func halo(_ hub: HubStore) -> [HubEntity] {
        hub.entities.values.filter { entity in
            let platform = hub.platforms[entity.entityId] ?? ""
            return platform.contains("halo") && entity.domain != "update"
        }
    }

    /// A Halo collar reading by domain and id ending (readings only; Jarvis
    /// never uses Halo's fence, find or whistle controls).
    static func halo(_ hub: HubStore, _ domain: String, _ suffix: String) -> HubEntity? {
        hub.entities.values.first { entity in
            (hub.platforms[entity.entityId] ?? "").contains("halo") && entity.domain == domain
                && entity.entityId.hasSuffix(suffix) && !entity.isOffline
                && !["unknown", "unavailable"].contains(entity.state)
        }
    }

    static func haloOn(_ hub: HubStore, _ suffix: String) -> Bool {
        halo(hub, "binary_sensor", suffix)?.state == "on"
    }

    /// Halo problems worth a red line, in words.
    static func haloAlerts(_ hub: HubStore) -> [String] {
        var alerts: [String] = []
        if haloOn(hub, "_fence_breach") { alerts.append("Outside the fence") }
        if haloOn(hub, "_collar_hardware_issue") { alerts.append("Collar hardware problem") }
        if haloOn(hub, "_collar_reporting_issue") { alerts.append("Collar isn't reporting") }
        if haloOn(hub, "_gps_calibration_required") { alerts.append("GPS needs calibrating") }
        if haloOn(hub, "_compass_calibration_required") { alerts.append("Compass needs calibrating") }
        return alerts
    }

    static func words(_ text: String) -> String {
        let spaced = text.replacingOccurrences(of: "_", with: " ")
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }

    static func feet(_ value: Double) -> String {
        value >= 5280 ? String(format: "%.1f mi", value / 5280) : "\(Int(value.rounded())) ft"
    }

    static func hours(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return total >= 60 ? "\(total / 60) h \(total % 60) min" : "\(total) min"
    }
}

/// A picture from a hub image entity (the cat's photo).
struct HubImage: View {
    @Environment(HubStore.self) private var hub
    let image: HubEntity
    @State private var picture: PlatformImage?

    /// Temporary: how the last picture load went (no tokens), in
    /// Application Support/Jarvis/pet-photo-check.txt.
    private static func writeCheck(_ note: String) {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let folder = base.appendingPathComponent("Jarvis", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? note.write(to: folder.appendingPathComponent("pet-photo-check.txt"), atomically: true, encoding: .utf8)
    }

    var body: some View {
        Group {
            if let picture {
                #if os(macOS)
                Image(nsImage: picture).resizable().scaledToFill()
                #else
                Image(uiImage: picture).resizable().scaledToFill()
                #endif
            } else {
                Theme.raised
            }
        }
        .task(id: image.state) {
            var note = "\(image.entityId) state=\(image.state)"
            defer { Self.writeCheck(note) }
            guard let link = image["entity_picture"]?.string, let parts = URLComponents(string: link) else {
                note += " | no entity_picture"; return
            }
            note += " | path=\(parts.path) | host=\(parts.host ?? "-")"
            do {
                let data = try await hub.restGet(parts.path, query: parts.queryItems ?? [])
                let head = data.prefix(12).map { String(format: "%02x", $0) }.joined()
                picture = PlatformImage(data: data)
                note += " | bytes=\(data.count) | head=\(head) | decoded=\(picture != nil)"
            } catch {
                note += " | error=\(error)"
            }
        }
    }
}

struct PetsTile: View {
    @Environment(HubStore.self) private var hub
    @State private var weighIns: [Double] = []
    @State private var history = LitterHistory()

    /// "Halo:", "Fi:", "Litter-Robot:" in bold light blue (Brian, 2026-12-27).
    /// First letter up after a label: "Drawer getting full" (Brian, 2026-12-27).
    private static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func source(_ name: String) -> Text {
        Text("\(name): ").bold().foregroundStyle(Theme.accent)
    }

    var body: some View {
        let collars = Pets.collars(hub)
        let robot = Pets.litterRobot(hub)
        if collars.isEmpty && robot == nil {
            QuietTile(text: "No pet devices on the hub yet")
        } else {
            // The full layout when the tile is tall enough (Mac), otherwise a
            // side-by-side one (iPhone 2×1).
            ViewThatFits(in: .vertical) {
                content(collars, robot, compact: false)
                content(collars, robot, compact: true)
            }
            .task(id: robot.flatMap { Pets.robotPart(hub, $0, "_pet_weight")?.state }) {
                weighIns = await Pets.catWeighIns(hub)
            }
            .task(id: robot.map { LitterHistory.trigger(hub, $0) }) {
                if let robot { history = await LitterHistory.load(hub, robot) }
            }
        }
    }

    /// Full: Benji above Gato (Mac). Compact: Benji and Gato side by side,
    /// for the iPhone's one-row tile (Brian, 2026-12-27).
    @ViewBuilder
    private func content(_ collars: [HubEntity], _ robot: HubEntity?, compact: Bool) -> some View {
        if compact {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(collars) { pet in benji(pet, compact: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let robot {
                    gato(robot, compact: true).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(collars) { pet in benji(pet, compact: false) }
                if let robot { gato(robot, compact: false) }
                Spacer(minLength: 0)
            }
        }
    }

    private func benji(_ pet: HubEntity, compact: Bool) -> some View {
        let activity = Pets.part(hub, pet, "_activity_type")?.state
        let steps = Pets.number(Pets.part(hub, pet, "_daily_steps"))
        let battery = Pets.number(Pets.part(hub, pet, "_battery_level"))
        let light = Pets.part(hub, pet, domain: "light", "_collar_light")
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Label(FamilyList.petName(pet), systemImage: "pawprint.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 4)
                if let light {
                    // The collar light, moved here from Lights (Brian, 2026-12-27).
                    let on = light.state == "on"
                    Button {
                        Task { await hub.call("light", "toggle", entity: light.entityId) }
                    } label: {
                        Image(systemName: on ? "lightbulb.fill" : "lightbulb")
                            .font(.system(size: compact ? 11 : 13, weight: .semibold))
                            .frame(width: compact ? 22 : 28, height: compact ? 22 : 28)
                            .background(on ? Theme.warm.opacity(0.25) : Theme.raised, in: Circle())
                            .foregroundStyle(on ? Theme.warm : Theme.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(on ? "Turn off collar light" : "Turn on collar light")
                }
            }
            // Halo line first (mockup): safe in <fence> · battery, or the breach.
            if Halo.present(hub) {
                let breached = Halo.breached(hub)
                let alerts = Pets.haloAlerts(hub)
                let haloBattery = Pets.number(Pets.halo(hub, "sensor", "_battery")).map { "\(Int($0.rounded()))%" }
                let fence = Halo.fence(hub)
                let line = breached
                    ? "outside the fence\(Halo.ago(Halo.breachTime(hub)).map { " · \($0)" } ?? "")"
                    : (alerts.first?.lowercased()
                       ?? ([fence.map { "safe in \($0)" } ?? Pets.halo(hub, "sensor", "_safety_status")?.state.lowercased(), haloBattery]
                           .compactMap { $0 }.joined(separator: " · ")))
                (Self.source("Halo") + Text(Self.capitalized(line)))
                    .font(.caption)
                    // Same grey as the Fi line when all is well (Brian); red only for an alert.
                    .foregroundStyle(breached || !alerts.isEmpty ? Theme.alert : Theme.secondary)
                    .lineLimit(2)
                // A bit of space between the two collars (Brian, 2026-12-27).
                Color.clear.frame(height: compact ? 3 : 6)
            }
            (Self.source("Fi") + Text(Self.capitalized([activity?.lowercased(), steps.map { "\(Int($0).formatted()) steps" }, battery.map { "\(Int($0))%" }]
                .compactMap { $0 }.joined(separator: " · "))))
                .font(.caption)
                .foregroundStyle(Theme.secondary)
                .lineLimit(2)
            if Halo.breached(hub) {
                CallHomeButton(compact: true).padding(.top, 4)
            }
        }
    }

    /// "90% · 2 visits today" (Brian, 2027-01-01).
    private static func litterText(_ hub: HubStore, _ robot: HubEntity, countsVisits: Bool) -> String? {
        let level = Pets.number(Pets.robotPart(hub, robot, "_litter_level")).map { "\(Int($0))%" }
        let visits = (countsVisits ? Pets.number(Pets.catPart(hub, domain: "sensor", "_visits_today")) : nil)
            .map { Int($0) == 1 ? "1 visit today" : "\(Int($0)) visits today" }
        let parts = [level, visits].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func gato(_ robot: HubEntity, compact: Bool) -> some View {
        let attention = Pets.robotNeedsAttention(hub, robot)
        let filling = Pets.drawerGettingFull(hub, robot)
        let stale = Pets.staleText(hub, robot)
        let drawer = Pets.number(Pets.robotPart(hub, robot, "_waste_drawer"))
        // Gato's last weigh-in and the change from the one before (Brian, 2026-12-27).
        let latest = weighIns.first ?? Pets.number(Pets.robotPart(hub, robot, "_pet_weight"))
        let change = weighIns.count == 2 ? weighIns[0] - weighIns[1] : nil
        let weight = latest.map { String(format: "%.1f lb", $0)
            + (change.map { $0 == 0 ? " · no change" : String(format: " · %@%.1f lb since last", $0 > 0 ? "+" : "−", abs($0)) } ?? "") }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Label(Pets.catName, systemImage: attention ? "exclamationmark.triangle.fill" : "cat.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(attention ? Theme.alert : Theme.text)
            }
            (Self.source("Litter Robot") + Text(Self.capitalized([Pets.robotStatusText(hub, robot).lowercased(), drawer.map { "drawer \(Int($0))%" }].compactMap { $0 }.joined(separator: " · "))))
                .font(.caption)
                .foregroundStyle(attention ? Theme.alert : (filling ? Theme.warm : Theme.secondary))
                .lineLimit(2)
            if let stale {
                Text(Self.capitalized(stale))
                    .font(.caption)
                    .foregroundStyle(Theme.warm)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            if let litter = Self.litterText(hub, robot, countsVisits: history.countsVisits) {
                (Self.source("Litter") + Text(litter))
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(2)
            }
            // An old weight isn't shown as if it were from the last visit.
            if let weight, history.weightIsRecent {
                (Self.source("Weight") + Text(weight))
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(2)
            }
        }
    }
}

struct PetsScreen: View {
    @Environment(HubStore.self) private var hub
    @State private var fiWalks: (count: Int, meters: Double?)?
    @State private var litter = LitterHistory()

    var body: some View {
        let collars = Pets.collars(hub)
        // Benji wears both collars (Brian, 2026-12-27): his section has the
        // Halo part on top and the Fi readings below, each labeled.
        if let first = collars.first {
            Text(FamilyList.petName(first)).font(.title2.weight(.bold)).foregroundStyle(Theme.text)
            if Halo.present(hub) {
                Text("Wears two collars. Each reading says which collar it comes from.")
                    .font(.subheadline).foregroundStyle(Theme.secondary)
                breachBanner(name: FamilyList.petName(first))
                haloPanel
            }
            collarPanel(first)
                .task(id: Pets.part(hub, first, "_last_completed_walk")?.state) {
                    fiWalks = await Pets.fiWalksToday(hub, first)
                }
            ForEach(collars.dropFirst()) { pet in collarPanel(pet) }
        } else if Halo.present(hub) {
            breachBanner(name: "Benji")
            haloPanel
        }
        if let robot = Pets.litterRobot(hub) {
            robotPanel(robot)
                .task(id: LitterHistory.trigger(hub, robot)) {
                    litter = await LitterHistory.load(hub, robot)
                }
        }
        if !Halo.present(hub) {
            NotConnectedNote(title: "Halo collar isn't on the hub yet",
                             detail: "It will show here once the Halo connector signs in.")
        }
    }

    @ViewBuilder
    private func breachBanner(name: String) -> some View {
        if Halo.breached(hub) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.title3).foregroundStyle(Theme.alert)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Halo.leftText(hub, name: name)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.text)
                    Text("Halo reported it \(Halo.ago(Halo.breachTime(hub)) ?? "recently"). The hub checks Halo every few minutes, so this can lag. Halo's own app alerts are faster.")
                        .font(.caption).foregroundStyle(Theme.heading)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.alert.opacity(0.16), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.alert.opacity(0.5)))
        }
    }

    /// Benji's Halo collar (approved mockup): safety, map, call home, readings.
    private var haloPanel: some View {
        let breached = Halo.breached(hub)
        let alerts = Pets.haloAlerts(hub)
        let fence = Halo.fence(hub)
        let safetyColor = breached || !alerts.isEmpty ? Theme.alert : Theme.good
        let safety = breached ? "Outside the fence" : (Pets.halo(hub, "sensor", "_safety_status")?.state ?? "–")
        let reported = Halo.ago(Halo.reported(hub)).map { "reported \($0)" }
        let sub = breached
            ? [Halo.lastFence.map { "Left \(Halo.fenceWords($0))" }, reported].compactMap { $0 }.joined(separator: " · ")
            : [fence.map { "In \(Halo.fenceWords($0))" } ?? Pets.halo(hub, "sensor", "_location_status")?.state, reported].compactMap { $0 }.joined(separator: " · ")
        let battery = Pets.number(Pets.halo(hub, "sensor", "_battery"))
        let runtime = Pets.number(Pets.halo(hub, "sensor", "_battery_runtime"))
        let charging = Pets.halo(hub, "sensor", "_battery_status")?.state
        let outdoor = Pets.number(Pets.halo(hub, "sensor", "_outdoor_time"))
        let distance = Pets.number(Pets.halo(hub, "sensor", "_distance_traveled"))
        let active = Pets.number(Pets.halo(hub, "sensor", "_activity_duration"))
        let activity = Pets.halo(hub, "sensor", "_last_reported_activity")?.state
        let connection = Pets.halo(hub, "sensor", "_connection_type")?.state
        return VStack(alignment: .leading, spacing: Theme.gap) {
            SectionTitle(text: "From the Halo collar")
            Panel(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Image(systemName: "shield")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(safetyColor)
                            .shadow(color: safetyColor, radius: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(safety).font(.title2.weight(.bold)).foregroundStyle(safetyColor)
                            if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(Theme.secondary) }
                        }
                    }
                    ForEach(alerts.filter { $0 != "Outside the fence" }, id: \.self) { alert in
                        Label(alert, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.alert)
                    }
                    HaloMap().frame(height: 250)
                    CallHomeButton()
                    Divider().overlay(Color.white.opacity(0.06))
                    if let battery {
                        fact("Halo battery", "\(Int(battery.rounded()))%"
                             + (runtime.map { ", about \(Int($0.rounded())) h left" } ?? "")
                             + (charging == "Charging" ? ", charging" : ""))
                    }
                    if let connection { fact("Connected by", connection) }
                    fact("Current fence", fence ?? "None")
                    if let outdoor { fact("Time outdoors", Pets.hours(outdoor)) }
                    if let distance { fact("Distance today", Pets.feet(distance)) }
                    if let active { fact("Active time", Pets.hours(active)) }
                    if let activity { fact("Last activity", Pets.words(activity)) }
                }
            }
            .shadow(color: safetyColor.opacity(0.25), radius: 18)
        }
    }

    private func collarPanel(_ pet: HubEntity) -> some View {
        let steps = Pets.number(Pets.part(hub, pet, "_daily_steps"))
        let goal = Pets.part(hub, pet, "_daily_steps")?["step_goal"]?.double
        let battery = Pets.number(Pets.part(hub, pet, "_battery_level"))
        let charging = Pets.part(hub, pet, domain: "binary_sensor", "_battery_charging")?.state == "on"
        let place = Pets.part(hub, pet, "_current_place_name")?.state
        let lost = Pets.part(hub, pet, domain: "select", "_lost_mode")?.state
        let light = Pets.part(hub, pet, domain: "light", "_collar_light")
        return VStack(alignment: .leading, spacing: Theme.gap) {
            SectionTitle(text: Halo.present(hub) ? "From the Fi collar" : "\(FamilyList.petName(pet)) · Fi collar")
            Panel(padding: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        Image(systemName: "pawprint.fill").font(.system(size: 34)).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text((Pets.part(hub, pet, "_activity_type")?.state ?? "–").capitalized)
                                .font(.title2.weight(.semibold)).foregroundStyle(Theme.text)
                            Text("Fi location: " + (place.flatMap { ["unknown", "unavailable", ""].contains($0) ? nil : $0 }
                                 ?? (pet.state == "home" ? "Home"
                                     : (Pets.part(hub, pet, "_current_place_address")?.state).flatMap { ["unknown", "unavailable", ""].contains($0) ? nil : $0 }
                                     ?? "Away from home")))
                                .foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        if lost == "Lost" {
                            Text("LOST MODE").font(.caption.weight(.bold)).padding(6)
                                .background(Theme.alert.opacity(0.25), in: Capsule()).foregroundStyle(Theme.alert)
                        }
                    }
                    if let steps {
                        if let goal, goal > 0 {
                            ProgressView(value: min(steps, goal), total: goal).tint(Theme.good)
                        }
                        fact("Steps today", "\(Int(steps))" + (goal.map { " of \(Int($0))" } ?? ""))
                    }
                    if let distance = Pets.number(Pets.part(hub, pet, "_daily_distance")) {
                        fact("Distance today", String(format: "%.1f mi", distance))
                    }
                    if let sleep = Pets.number(Pets.part(hub, pet, "_daily_sleep")) { fact("Sleep", Pets.hours(sleep)) }
                    if let nap = Pets.number(Pets.part(hub, pet, "_daily_nap")) { fact("Naps", Pets.hours(nap)) }
                    // Walks come from Fi: Benji's Halo comes off for walks (Brian, 2026-12-27).
                    if let fiWalks {
                        fact("Walks today", "\(fiWalks.count)")
                        if fiWalks.count > 0, let meters = fiWalks.meters {
                            fact("Walk distance today", String(format: "%.1f mi", meters / 1609.344))
                        }
                    }
                    if let walk = Pets.part(hub, pet, "_last_completed_walk"), let end = HubDate.parse(walk.state) {
                        let start = walk["started_at"]?.string.flatMap { HubDate.parse($0) }
                        let minutes = start.map { max(1, Int(end.timeIntervalSince($0) / 60)) }
                        let miles = walk["distance_m"]?.double.map { $0 / 1609.344 }
                        fact("Last walk", [end.formatted(date: .abbreviated, time: .shortened),
                                           minutes.map { "\($0) min" },
                                           miles.map { String(format: "%.1f mi", $0) }].compactMap { $0 }.joined(separator: " · "))
                    }
                    if let battery { fact("Fi battery", "\(Int(battery))%\(charging ? ", charging" : "")") }
                    if let link = Pets.part(hub, pet, "_connected_to")?.state { fact("Connected to", link.capitalized) }
                    if let light {
                        let on = light.state == "on"
                        Button {
                            Task { await hub.call("light", "toggle", entity: light.entityId) }
                        } label: {
                            Label(on ? "Collar light on" : "Collar light off", systemImage: on ? "lightbulb.fill" : "lightbulb")
                                .padding(.horizontal, 14).frame(height: 40)
                                .background(on ? Theme.warm.opacity(0.25) : Theme.raised, in: Capsule())
                                .foregroundStyle(on ? Theme.warm : Theme.text)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func robotPanel(_ robot: HubEntity) -> some View {
        let attention = Pets.robotNeedsAttention(hub, robot)
        let drawer = Pets.number(Pets.robotPart(hub, robot, "_waste_drawer"))
        let level = Pets.number(Pets.robotPart(hub, robot, "_litter_level"))
        let lastWeight = Pets.number(Pets.robotPart(hub, robot, "_pet_weight"))
        let visits = Pets.number(Pets.catPart(hub, domain: "sensor", "_visits_today"))
        let photo = Pets.catPart(hub, domain: "image", "")
        let laserDirty = Pets.robotPart(hub, robot, domain: "binary_sensor", "_laser_dirty")?.state == "on"
        return VStack(alignment: .leading, spacing: Theme.gap) {
            Text(Pets.catName).font(.title2.weight(.bold)).foregroundStyle(Theme.text).padding(.top, 8)
            SectionTitle(text: "From the Litter Robot 4")
            Panel(padding: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        if let photo {
                            HubImage(image: photo).frame(width: 56, height: 56).clipShape(Circle())
                        } else {
                            Image(systemName: "cat.fill").font(.system(size: 34)).foregroundStyle(Theme.accent)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Pets.robotStatusText(hub, robot))
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(attention ? Theme.alert : (Pets.drawerGettingFull(hub, robot) ? Theme.warm : Theme.text))
                            if let visits, litter.countsVisits { Text(Int(visits) == 1 ? "1 visit today" : "\(Int(visits)) visits today").foregroundStyle(Theme.secondary) }
                        }
                    }
                    if let drawer {
                        ProgressView(value: min(drawer, 100), total: 100)
                            .tint(drawer >= Pets.fullAt ? Theme.alert : (drawer >= Pets.gettingFullAt ? Theme.warm : Theme.accent))
                        fact("Waste drawer", "\(Int(drawer))% full")
                    }
                    if Pets.drawerSensorEarly(hub, robot) {
                        Label("The robot's own drawer sensor reads full, so it may hold off cleaning until the drawer is emptied.",
                              systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(Theme.warm)
                    }
                    if let level { fact("Litter level", "\(Int(level))%") }
                    if let text = litter.lastVisitText { fact("Last visit", text) }
                    if let lastWeight {
                        fact(litter.weightIsRecent ? "Weight at last visit" : "Last recorded weight", String(format: "%.1f lb", lastWeight))
                        if litter.loaded && !litter.weightIsRecent {
                            Label("The robot hasn't recorded a new weight in the last week, so it can't count visits either.", systemImage: "info.circle")
                                .font(.footnote)
                                .foregroundStyle(Theme.warm)
                        }
                    }
                    if let trend = litter.trendText { fact("Weight trend", trend) }
                    ForEach(Pets.robotUse(hub, robot, cyclesToday: litter.cyclesToday)) { fact($0.title, $0.value) }
                    if laserDirty { Label("The sensor laser needs cleaning", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.alert) }
                    if let seen = Pets.robotPart(hub, robot, "_last_seen"), let date = HubDate.parse(seen.state) {
                        fact("Last heard from", date.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            }
            let settings = Pets.robotSettings(hub, robot)
            if !settings.isEmpty {
                SectionTitle(text: "Litter Robot settings")
                Panel(padding: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(settings) { fact($0.title, $0.value) }
                    }
                }
            }
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.secondary)
            Spacer()
            Text(value).foregroundStyle(Theme.text)
        }
        .font(.subheadline)
    }
}
