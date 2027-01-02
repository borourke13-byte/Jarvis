import Foundation
import SwiftUI
import UserNotifications

/// The Connections check (Brian, 2026-12-29): one list of everything Jarvis
/// depends on, what's broken, and how to fix it, so a dropped sign-in is
/// noticed once instead of showing up as broken tiles.
struct ConnectionCheck: Identifiable, Equatable {
    let id: String
    let name: String
    let ok: Bool
    let detail: String
    /// Steps to fix it, shown only while it's broken.
    var fix: String? = nil
}

@MainActor
@Observable
final class Connections {
    static let shared = Connections()

    private(set) var checks: [ConnectionCheck] = []
    private(set) var lastRun: Date?
    /// Hub connections that are fine, counted rather than listed.
    private(set) var healthyHubCount = 0
    /// Problems already announced with a notification, so each is told once.
    /// Hub connections found broken in this run, so other checks don't repeat them.
    @ObservationIgnored private var brokenDomains: Set<String> = []
    @ObservationIgnored private var announced: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "connectionsAnnounced") ?? [])

    var problems: [ConnectionCheck] { checks.filter { !$0.ok } }

    /// Problems whose fix was already opened from the home screen's banner.
    /// They stay in Settings only (Brian, 2026-12-29). Each has the time it was
    /// first seen working again, or 0 while it's still broken.
    private var seen: [String: Double] = UserDefaults.standard.dictionary(forKey: "connectionsSeen") as? [String: Double] ?? [:]

    /// What the home screen's banner still has to say.
    var unseenProblems: [ConnectionCheck] { problems.filter { seen[$0.id] == nil } }

    func markSeen() {
        for problem in problems { seen[problem.id] = 0 }
        UserDefaults.standard.set(seen, forKey: "connectionsSeen")
    }

    /// A problem that has been fixed for a day counts as new if it comes back.
    /// Waiting a day keeps one that comes and goes from nagging.
    private func forgetFixed() {
        let broken = Set(problems.map(\.id)), now = Date().timeIntervalSince1970
        for (id, fixedAt) in seen {
            if broken.contains(id) {
                seen[id] = 0
            } else if fixedAt == 0 {
                seen[id] = now
            } else if now - fixedAt > 24 * 3600 {
                seen[id] = nil
            }
        }
        UserDefaults.standard.set(seen, forKey: "connectionsSeen")
    }

    func run(_ hub: HubStore) async {
        var results: [ConnectionCheck] = []
        brokenDomains = []

        // The hub itself.
        switch hub.status {
        case .connected:
            results.append(.init(id: "hub", name: "Home hub", ok: true,
                                 detail: hub.connectedAway ? "Connected through the away address" : "Connected at home"))
        case .notSetUp:
            results.append(.init(id: "hub", name: "Home hub", ok: false, detail: "Not set up on this device",
                                 fix: "Enter the hub address and an access token under Home hub below."))
        case .connecting:
            results.append(.init(id: "hub", name: "Home hub", ok: true, detail: "Connecting…"))
        case .failed(let reason):
            results.append(.init(id: "hub", name: "Home hub", ok: false, detail: reason,
                                 fix: "Check that the Windows PC is on and the hub's page opens at http://192.168.4.48. Away from home, Home Assistant Link must be working. If the PC is on but the page won't load, restart the PC."))
        }

        if hub.status == .connected {
            results += await hubConnections(hub)
            results += await linkCheck(hub)
            results += deviceChecks(hub)
        }

        // The calendar (CalDAV on the hub).
        if hub.calendarsUnavailable && !brokenDomains.contains("caldav") {
            results.append(.init(id: "calendar", name: "Family calendar", ok: false,
                                 detail: "The hub can't read the calendar",
                                 fix: Self.fixes["caldav"]))
        }

        // Family locations (Apple iCloud on the hub).
        if hub.iCloudNeedsSignIn && !brokenDomains.contains("icloud") {
            results.append(.init(id: "icloud", name: "Family locations (Apple iCloud)", ok: false,
                                 detail: "Apple's sign-in on the hub ran out, so locations have stopped updating",
                                 fix: Self.fixes["icloud"]))
        }

        // Google Home: the alarm's door, window and motion sensors (iPhone).
        let google = GoogleAlarm.shared
        switch google.link {
        case .unavailable:
            break
        case .notConnected:
            results.append(.init(id: "google", name: "Google Home (alarm sensors)", ok: false, detail: "Signed out",
                                 fix: "Settings > Google Home > Connect Google Home, sign in, and share the alarm and all its sensors."))
        case .needsReconnect:
            results.append(.init(id: "google", name: "Google Home (alarm sensors)", ok: false,
                                 detail: "Google's sign-in ran out (it lasts about 7 days)",
                                 fix: "Settings > Google Home > Reconnect Google Home, sign in, and share the alarm and all its sensors."))
        case .connecting:
            results.append(.init(id: "google", name: "Google Home (alarm sensors)", ok: true, detail: "Connecting…"))
        case .connected:
            if google.sensors.isEmpty {
                results.append(.init(id: "google", name: "Google Home (alarm sensors)", ok: false,
                                     detail: "Signed in, but Google isn't sharing any sensors",
                                     fix: "Settings > Google Home > Choose shared devices, then tick the alarm and every door, window and motion sensor."))
            } else {
                results.append(.init(id: "google", name: "Google Home (alarm sensors)", ok: true,
                                     detail: "\(google.sensors.count) sensors shared"))
            }
        }

        // Winterized sprinklers are expected to be off until spring
        // (Brian, 2026-12-29): listed, but not an alert.
        if WinterLock.isOn(hub) {
            results = results.map { check in
                guard !check.ok, check.id.contains("rainbird") || check.name.hasPrefix("Rain Bird") else { return check }
                return ConnectionCheck(id: check.id, name: check.name, ok: true,
                                       detail: check.detail + ". Winterized, so this can wait until spring.")
            }
        }
        checks = results
        lastRun = Date()
        // Without the hub, most problems can't be seen either way.
        if hub.status == .connected { forgetFixed() }
        await announce()
    }

    // MARK: Hub connections

    /// Every connection on the hub that failed to start or is waiting for a
    /// new sign-in. Needs an admin account on the hub; says so otherwise.
    private func hubConnections(_ hub: HubStore) async -> [ConnectionCheck] {
        guard let entries = try? await hub.request(["type": "config_entries/get"]), let list = entries.array else {
            return [.init(id: "hub-entries", name: "Hub connections", ok: true,
                          detail: "Can't be checked with this hub account (it needs an administrator account)")]
        }
        let flows = (try? await hub.request(["type": "config_entries/flow/progress"]))?.array ?? []
        let reauth = Set(flows.compactMap { flow -> String? in
            guard flow["context"]?["source"]?.string == "reauth" else { return nil }
            return flow["context"]?["entry_id"]?.string ?? flow["handler"]?.string
        })
        var problems: [ConnectionCheck] = []
        var healthy = 0
        for entry in list {
            guard entry["disabled_by"]?.string == nil else { continue }
            let domain = entry["domain"]?.string ?? "?"
            let entryId = entry["entry_id"]?.string ?? domain
            let title = entry["title"]?.string ?? domain
            let state = entry["state"]?.string ?? "loaded"
            let reason = entry["reason"]?.string
            let needsSignIn = reauth.contains(entryId) || reauth.contains(domain)
            if needsSignIn || ["setup_error", "setup_retry", "migration_error", "failed_unload"].contains(state) {
                let detail: String
                if needsSignIn {
                    detail = "Sign-in expired"
                } else if state == "setup_retry" {
                    detail = "Can't reach it; the hub keeps retrying" + (reason.map { " (\($0))" } ?? "")
                } else {
                    detail = "Failed to start" + (reason.map { " (\($0))" } ?? "")
                }
                brokenDomains.insert(domain)
                problems.append(.init(id: "entry-\(entryId)", name: Self.friendly(domain, title: title), ok: false,
                                      detail: detail, fix: Self.fixes[domain] ?? Self.genericFix(Self.friendly(domain, title: title))))
            } else {
                healthy += 1
            }
        }
        healthyHubCount = healthy
        return problems
    }

    /// Home Assistant Link: away access and the alarm's armed/disarmed status
    /// (Google Home flips the hub's "Alarm armed" switch through it).
    private func linkCheck(_ hub: HubStore) async -> [ConnectionCheck] {
        guard let cloud = try? await hub.request(["type": "cloud/status"]) else { return [] }
        let name = "Home Assistant Link (away access, alarm status)"
        let fix = "On the hub: Settings > Home Assistant Link. Sign in if asked. If the page only spins, restart the hub (Settings > System > power icon > Restart Home Assistant), then check it says connected and Google Assistant is on."
        if cloud["logged_in"]?.bool == false {
            return [.init(id: "link", name: name, ok: false, detail: "Signed out", fix: fix)]
        }
        if cloud["active_subscription"]?.bool == false {
            return [.init(id: "link", name: name, ok: false, detail: "No active subscription (the free trial may have ended)",
                          fix: "On the hub: Settings > Home Assistant Link > Manage account, and subscribe ($6.50 a month or $65 a year as of December 2026). Without it the alarm status and away access stop.")]
        }
        let state = cloud["cloud"]?.string ?? "connected"
        if state != "connected" {
            return [.init(id: "link", name: name, ok: false, detail: "Not connected (\(state))", fix: fix)]
        }
        if cloud["prefs"]?["google_enabled"]?.bool == false {
            return [.init(id: "link", name: name, ok: false, detail: "Google Assistant is turned off, so the alarm status can't arrive",
                          fix: "On the hub: Settings > Home Assistant Link, turn Google Assistant on.")]
        }
        return [.init(id: "link", name: name, ok: true, detail: "Connected")]
    }

    // MARK: Devices

    /// Connections the hub thinks are fine but whose devices have all gone
    /// unavailable or stopped reporting.
    private func deviceChecks(_ hub: HubStore) -> [ConnectionCheck] {
        var results: [ConnectionCheck] = []
        let watched = ["rainbird", "litterrobot", "tryfi", "uconnect", "mbapi2020", "nest", "ecobee", "myq", "tapo_rv30", "halo_collar", "webostv", "sonos", "matter", "localthings"]
        for platform in watched {
            let parts = hub.list(platform: platform).filter { hub.entityCategories[$0.entityId] == nil && $0.domain != "button" }
            guard !brokenDomains.contains(platform), !parts.isEmpty, parts.allSatisfy(\.isOffline) else { continue }
            let name = Self.friendly(platform, title: platform)
            results.append(.init(id: "devices-\(platform)", name: name, ok: false,
                                 detail: "All of its devices are unavailable",
                                 fix: Self.fixes[platform] ?? Self.genericFix(name)))
        }
        // The robot says so itself: on Dec 31 it was off for most of a day.
        if let robot = Pets.litterRobot(hub), let status = Pets.robotPart(hub, robot, "_status_code"),
           ["off", "offline"].contains(status.state.lowercased()),
           let since = status.lastChanged, Date().timeIntervalSince(since) > 3600 {
            let off = status.state.lowercased() == "off"
            results.append(.init(id: "litter-off", name: "Litter Robot", ok: false,
                                 detail: off ? "Has been off for over an hour" : "Has been offline for over an hour",
                                 fix: off ? "Turn the Litter Robot back on with its power button, then check the drawer isn't full."
                                          : "Check that the Litter Robot is plugged in and on Wi-Fi. The Whisker app shows whether it's online."))
        }
        return results
    }

    // MARK: Alerts

    /// One notification per new problem, while Jarvis is running.
    private func announce() async {
        let current = Set(problems.map(\.id))
        let new = problems.filter { !announced.contains($0.id) }
        announced = announced.intersection(current)
        guard !new.isEmpty else { save(); return }
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        if granted {
            let content = UNMutableNotificationContent()
            content.title = new.count == 1 ? "\(new[0].name) needs attention" : "\(new.count) Jarvis connections need attention"
            content.body = new.count == 1 ? "\(new[0].detail). Open Jarvis > Settings > Connections for the fix." : new.map(\.name).joined(separator: ", ")
            let request = UNNotificationRequest(identifier: "connections-\(Date().timeIntervalSince1970)", content: content, trigger: nil)
            try? await center.add(request)
        }
        announced.formUnion(new.map(\.id))
        save()
    }

    private func save() { UserDefaults.standard.set(Array(announced), forKey: "connectionsAnnounced") }

    // MARK: Names and fixes

    static func friendly(_ domain: String, title: String) -> String {
        let names = [
            "caldav": "Family calendar (CalDAV)", "icloud": "Family locations (Apple iCloud)", "cloud": "Home Assistant Link",
            "nest": "Nest cameras and doorbell", "ecobee": "ecobee thermostat", "rainbird": "Rain Bird sprinklers",
            "litterrobot": "Litter Robot", "tryfi": "Fi collar", "halo_collar": "Halo collar", "uconnect": "Ram (Uconnect)",
            "mbapi2020": "Mercedes", "myq": "myQ garage", "tapo_rv30": "Robot vacuum (Tapo)", "matter": "Matter plugs and vacuum",
            "webostv": "LG TVs", "sonos": "Sonos", "androidtv": "Fire TV", "androidtv_remote": "Basement TV", "cast": "Chromecast",
            "nws": "Weather alerts (NWS)", "google_assistant": "Google Assistant", "localthings": "Stove (LocalThings)",
        ]
        return names[domain] ?? title
    }

    static func genericFix(_ name: String) -> String {
        "On the hub: Settings > Devices & services, open \(name) and use its Reconfigure or Repair button (or Settings > Repairs if it's listed there). Sign in with that service's account when asked."
    }

    static let fixes: [String: String] = [
        "caldav": "Make a new app-specific password at account.apple.com > Sign-In and Security > App-Specific Passwords. Then on the hub: Settings > Devices & services > CalDAV > Reconfigure, and paste it. Changing your Apple ID password cancels these passwords.",
        "icloud": "On the hub: Settings > Repairs (or Devices & services > Apple iCloud) > Reconfigure, and type your Apple ID password carefully. If it says the account is locked, unlock it at iforgot.apple.com first.",
        "cloud": "On the hub: Settings > Home Assistant Link, and sign in.",
        "nest": "On the hub: Settings > Repairs > Nest, and sign in with the Google account that owns the cameras (pick the right account in Safari).",
        "rainbird": "The Rain Bird controller's address changed when the hub moved. On the hub: Settings > Devices & services > Rain Bird > Reconfigure with its address (192.168.4.83) and the controller's own password. Winterized, so this can wait until spring.",
        "halo_collar": "On the hub: Settings > Devices & services > Halo Collar > Reconfigure, and use Browser sign-in on a computer (copy the haloapp://callback link back into the hub within a few minutes).",
        "litterrobot": "On the hub: Settings > Devices & services > Whisker > Reconfigure, and sign in with your Whisker account. Also check the robot is on Wi-Fi.",
        "tryfi": "On the hub: Settings > Devices & services > TryFi > Reconfigure, and sign in with your Fi account.",
        "uconnect": "On the hub: Settings > Devices & services > Uconnect > Reconfigure, and sign in with your Mopar/Uconnect account.",
        "mbapi2020": "On the hub: Settings > Devices & services > MercedesME > Reconfigure, and sign in with your Mercedes co-user account (stay signed out of the Mercedes app on your phone).",
        "myq": "On the hub: Settings > Devices & services > myQ > Reconfigure, and sign in with your myQ account.",
        "ecobee": "On the hub: Settings > Devices & services > ecobee > Reconfigure; the hub gives a PIN to enter at ecobee.com > My Apps.",
        "tapo_rv30": "Power-cycle the vacuum (a firmware update can block local access until it restarts), then on the hub: Settings > Devices & services > the Tapo vacuum > Reload.",
        "matter": "Check the plugs are powered. If one won't come back, unplug it for 10 seconds; the hub must stay on the Ethernet cable for Matter.",
        "localthings": "Check the stove has power and still shows in the SmartThings app (it drops off Wi-Fi if it's removed there). Then on the hub: Settings > Devices & services > LocalThings > Reload.",
    ]
}

/// The Connections list for Settings.
struct ConnectionsSection: View {
    @Environment(HubStore.self) private var hub
    private var connections: Connections { Connections.shared }
    @State private var running = false

    var body: some View {
        Section {
            ForEach(connections.checks) { check in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: check.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(check.ok ? Color.green : Theme.warm)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(check.name).font(.body.weight(.medium))
                            Text(check.detail).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    if !check.ok, let fix = check.fix {
                        Text(fix)
                            .font(.footnote)
                            .foregroundStyle(Theme.text)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.warm.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .textSelection(.enabled)
                    }
                    if check.id == "google" { sensorList }
                }
                .padding(.vertical, 2)
            }
            if connections.healthyHubCount > 0 {
                Label("\(connections.healthyHubCount) other hub connections working", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            }
            Button(running ? "Checking…" : "Check again") {
                running = true
                Task { await connections.run(hub); running = false }
            }
            .disabled(running)
        } header: {
            Text("Connections")
        } footer: {
            Text(connections.lastRun.map { "Checked \($0.relativeText). Jarvis checks every 5 minutes while it's open and sends a notification when something new needs attention." }
                 ?? "Jarvis checks every 5 minutes while it's open.")
        }
        .task { await connections.run(hub) }
    }

    /// The alarm's door, window and motion sensors as Google shares them.
    @ViewBuilder private var sensorList: some View {
        let sensors = GoogleAlarm.shared.sensors
        if !sensors.isEmpty {
            DisclosureGroup("Alarm sensors (\(sensors.count))") {
                ForEach(sensors) { sensor in
                    HStack {
                        Image(systemName: sensor.kind == .motion ? "figure.walk.motion" : (sensor.kind == .door ? "door.left.hand.closed" : "window.vertical.closed"))
                            .foregroundStyle(.secondary)
                        Text(sensor.name)
                        Spacer()
                        Text(sensorState(sensor)).foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private func sensorState(_ sensor: GoogleAlarm.Sensor) -> String {
        guard let active = sensor.active else { return "Not read yet" }
        if sensor.kind == .motion { return active ? "Motion" : "Clear" }
        return active ? "Open" : "Closed"
    }
}

/// On the home screen: a glass banner when a connection needs attention, until
/// its "How to fix" has been opened.
struct ConnectionsBanner: View {
    let openSettings: (() -> Void)?
    private var connections: Connections { Connections.shared }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(\.openSettings) private var openSettingsWindow
    #endif

    var body: some View {
        let problems = connections.unseenProblems
        if !problems.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warm)
                VStack(alignment: .leading, spacing: 2) {
                    Text(problems.count == 1 ? "\(problems[0].name) needs attention" : "\(problems.count) connections need attention")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text(problems.count == 1 ? problems[0].detail : problems.map(\.name).joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                openButton
            }
            .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
            .frame(minHeight: 52)
            .glassEffect(.regular.tint(Theme.warm.opacity(0.2)), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
        }
    }

    private var openButton: some View {
        Button("How to fix") {
            if let openSettings {
                openSettings()
            } else {
                #if os(macOS)
                openSettingsWindow()
                #endif
            }
            connections.markSeen()
        }
        .buttonStyle(.plain)
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 14)
        .frame(minHeight: 40)
        .glassEffect(.regular.interactive(), in: Capsule())
        .foregroundStyle(Theme.text)
    }
}
