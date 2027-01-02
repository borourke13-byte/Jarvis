import SwiftUI
#if os(iOS) && canImport(GoogleHomeSDK)
import Combine
import OSLog
import GoogleHomeSDK
import GoogleHomeTypes
#endif

/// The AT&T Connected Life alarm's status, read from Google Home.
///
/// STATUS ONLY. This never sends a command to the alarm: arming and disarming
/// happen in the AT&T app. It exists on every platform so views can ask about
/// it, but it only does anything on iPhone and iPad, where the Google Home SDK
/// is linked. On the Mac `isAvailable` is false and it stays quiet.
@MainActor
@Observable
final class GoogleAlarm {
    static let shared = GoogleAlarm()

    enum Link: Equatable {
        case unavailable      // Mac, or a build without the SDK
        case notConnected     // never signed in
        case connecting
        case connected        // signed in and reading
        case needsReconnect   // permission denied or expired
    }

    enum ArmState: Equatable {
        case armed, disarmed, preAlarm, alarm, exitCountdown, unknown
    }

    private(set) var link: Link = .unavailable
    private(set) var name: String?
    private(set) var armState: ArmState?
    private(set) var isArmed: Bool?
    /// The level's name as the alarm reports it, such as "Away" or "Stay".
    private(set) var currentArmLevel: String?
    private(set) var lastUpdated: Date?
    private(set) var error: String?

    struct SharedDevice: Identifiable {
        let id = UUID()
        let name: String
        let types: [String]
        let traits: [String]
    }
    /// A door, window or motion sensor Google shares (the AT&T sensors).
    struct Sensor: Identifiable, Equatable {
        enum Kind { case door, window, motion }
        let id: String
        let name: String
        let kind: Kind
        /// Open for doors and windows, motion for motion sensors. nil until read.
        var active: Bool?
        /// When Jarvis saw it change (nil: not seen changing yet).
        var since: Date?
        /// The raw value as Google reported it, for checking.
        var raw: String = "?"

        var stateText: String {
            guard let active else { return "…" }
            switch kind {
            case .door, .window: return active ? "Open" : "Closed"
            case .motion: return active ? "Motion" : "Clear"
            }
        }
    }
    private(set) var sensors: [Sensor] = []

    var openSensors: [Sensor] { sensors.filter { $0.kind != .motion && $0.active == true } }
    var motionSensors: [Sensor] { sensors.filter { $0.kind == .motion && $0.active == true } }

    /// "All doors & windows closed", "Front Door open", "2 open".
    var sensorSummary: String? {
        let entries = sensors.filter { $0.kind != .motion }
        guard !entries.isEmpty else { return nil }
        let open = openSensors
        if open.isEmpty {
            return entries.contains { $0.active == nil } ? "Reading doors & windows…" : "All doors & windows closed"
        }
        if open.count == 1 { return "\(open[0].name) open" }
        if open.count == 2 { return "\(open[0].name) and \(open[1].name) open" }
        return "\(open.count) doors & windows open"
    }

    var motionSummary: String? {
        let moving = motionSensors
        guard !moving.isEmpty else { return nil }
        return "Motion: " + moving.map(\.name).joined(separator: ", ")
    }

    /// What Google shared, for the Settings list. Diagnostics only.
    private(set) var sharedDevices: [SharedDevice] = []
    private(set) var foundBy: String?
    /// True when a home hasn't given Google's "professional monitoring" consent.
    private(set) var needsMonitoringConsent = false

    var isAvailable: Bool { link != .unavailable }
    /// True once an alarm has reported its state.
    var hasStatus: Bool { link == .connected && armState != nil }

    /// "Disarmed", "Armed · Away", "Alarm!" and so on.
    var stateText: String {
        switch armState {
        case .armed?:
            if let level = currentArmLevel, !level.isEmpty { return "Armed · \(level)" }
            return "Armed"
        case .disarmed?: return "Disarmed"
        case .preAlarm?: return "Entry delay"
        case .alarm?: return "Alarm!"
        case .exitCountdown?:
            if let level = currentArmLevel, !level.isEmpty { return "Arming · \(level)" }
            return "Arming…"
        case .unknown?, nil: return "Status unknown"
        }
    }

    var stateColor: Color {
        switch armState {
        case .armed?: return Theme.good
        case .alarm?, .preAlarm?: return Theme.alert
        case .exitCountdown?: return Theme.warm
        default: return Theme.secondary
        }
    }

    var symbol: String {
        switch armState {
        case .armed?, .exitCountdown?: return "lock.shield.fill"
        case .alarm?, .preAlarm?: return "exclamationmark.shield.fill"
        default: return "shield"
        }
    }

    /// What the Security tile says before there is a status to show.
    var tileHint: String {
        switch link {
        case .unavailable: return "Alarm not connected yet"
        case .notConnected: return "Connect Google Home in Settings to see the alarm"
        case .connecting: return "Connecting to Google Home…"
        case .needsReconnect: return "Reconnect Google Home in Settings"
        case .connected: return error ?? "Looking for the alarm in Google Home…"
        }
    }

    /// What Settings shows under the button.
    var statusText: String {
        switch link {
        case .unavailable: return "Only on iPhone and iPad"
        case .notConnected: return "Not connected"
        case .connecting: return "Connecting…"
        case .needsReconnect: return error ?? "Google Home needs you to sign in again"
        case .connected:
            if let error { return error }
            if let name, armState != nil { return "Connected · \(name): \(stateText)" }
            return "Connected · looking for the alarm…"
        }
    }

    #if os(iOS) && canImport(GoogleHomeSDK)

    private static let teamID = "32Y5PZVYKF"
    private static let clientID = "963298971150-0h4fq35bbsanbco1kpu6caop26a90dsv.apps.googleusercontent.com"

    private var home: Home?
    private var structuresForConsent: [Structure] = []
    private var grantReport: [String] = []
    private var consentLog: [String] = []
    /// True while Google's consent sheet is open, so the button can't stack sheets.
    private(set) var askingConsent = false
    private var subscription: AnyCancellable?
    private var sensorSubscriptions: [AnyCancellable] = []
    private var started = false
    private var lastDeviceQuery: Date?
    private var knownDeviceIDs: Set<String> = []

    private init() {
        Home.configure {
            $0.teamID = Self.teamID
            $0.clientID = Self.clientID
        }
        link = .notConnected
    }

    /// Called once at launch: picks up an earlier Google sign-in without
    /// showing anything. Never opens the sign-in sheet by itself.
    func start() async {
        guard !started else { return }
        started = true
        let asked = Date()
        if let home = await Home.restoreSession() {
            log("Launch: Google session restored")
            await use(home)
        } else {
            log("Launch: no Google session restored")
            link = .notConnected
            await logWhyRestoreFailed(since: asked)
        }
    }

    /// Google's restoreSession() gives no reason when it finds nothing, so
    /// after a failed restore this copies the Google Home SDK's own log lines
    /// from this run of Jarvis (the last minute) into google-log.txt. Lines
    /// that could hold a token or a long code are left out, and each is cut
    /// short. Reads only Jarvis's own log through Apple's OSLogStore.
    private var restoreExplained = false
    private func logWhyRestoreFailed(since asked: Date) async {
        restoreExplained = true
        let lines = await Task.detached(priority: .utility) { Self.sdkLogLines(since: asked.addingTimeInterval(-60)) }.value
        if lines.isEmpty {
            log("  (no Google SDK log lines)")
        } else {
            for line in lines { log("  SDK: " + line) }
        }
    }

    nonisolated private static func sdkLogLines(since start: Date) -> [String] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
              let entries = try? store.getEntries(at: store.position(date: start)) else { return [] }
        let secret = try? Regex("[A-Za-z0-9_\\-\\.=/+]{32,}")
        var lines: [String] = []
        for entry in entries {
            guard let log = entry as? OSLogEntryLog else { continue }
            let fromGoogle = log.sender.localizedCaseInsensitiveContains("GoogleHome")
                || log.subsystem.localizedCaseInsensitiveContains("google")
            guard fromGoogle else { continue }
            let text = log.composedMessage
            let lowered = text.lowercased()
            if ["token", "bearer", "authorization", "password", "secret", "cookie", "assertion"].contains(where: lowered.contains) { continue }
            if let secret, text.contains(secret) { continue }
            let level: String
            switch log.level {
            case .error: level = "error"
            case .fault: level = "fault"
            case .notice: level = "notice"
            default: level = "info"
            }
            lines.append("\(level) \(log.category.isEmpty ? log.sender : log.category): \(text.prefix(200))")
        }
        return Array(lines.suffix(15))
    }

    /// The last 40 Google Home events (state changes and errors, no names or
    /// IDs) in Application Support/google-log.txt, to see why sensors are missing.
    private var events: [String] = []
    private func log(_ event: String) {
        // A retry that keeps finding the same thing is logged once, not every minute.
        if event.hasPrefix("Retry:"), events.last?.hasSuffix("  " + event) == true { return }
        events.append("\(Date().formatted(date: .omitted, time: .standard))  \(event)")
        events = Array(events.suffix(40))
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        try? events.joined(separator: "\n").write(to: base.appendingPathComponent("google-log.txt"), atomically: true, encoding: .utf8)
    }

    /// The Settings button. Opens Google's own sign-in and permission sheet.
    func connect() async {
        link = .connecting
        error = nil
        do {
            if let home {
                await home.permissions.presentPermissionsUpdate()
                await use(home)
            } else {
                let home = try await Home.connect()
                await use(home)
            }
        } catch {
            handle(error)
        }
    }

    /// Reconnect after a denial or an expired grant: sign out of the old
    /// session first so Google shows its sheet again.
    func reconnect() async {
        subscription = nil
        if let home { await home.disconnect() }
        home = nil
        clearStatus()
        link = .notConnected
        await connect()
    }

    private func use(_ home: Home) async {
        self.home = home
        link = .connected
        error = nil
        subscription = nil
        do {
            // A cheap read that fails with permissionDenied if the grant is gone.
            let structures = try await home.structures().list()
            await checkGrants(structures)
            let devices = try await home.devices(enableMultipartDevices: true).list()
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            lastDeviceQuery = Date()
            knownDeviceIDs = Set(devices.map(\.id))
            await describe(devices)
            watchSensors(devices)
            log("Loaded \(devices.count) devices, \(sensors.count) sensors")

            // The alarm is a Security System device, but accept any device
            // that carries the ArmDisarm trait under some other type.
            if let device = devices.first(where: { $0.types.contains(GoogleSecuritySystemDeviceType.self) }) {
                name = device.name
                if let system = await device.types.get(GoogleSecuritySystemDeviceType.self) {
                    apply(system.googleTraits.armDisarmTrait)
                }
                subscription = device.types.subscribe(GoogleSecuritySystemDeviceType.self)
                    .map { $0.googleTraits.armDisarmTrait }
                    .receive(on: DispatchQueue.main)
                    .sink(receiveCompletion: { [weak self] in self?.finished($0) },
                          receiveValue: { [weak self] trait in MainActor.assumeIsolated { self?.apply(trait) } })
                foundBy = "Security System device \"\(device.name)\""
            } else if let device = devices.first(where: { $0.traits.contains(Google.ArmDisarmTrait.self) }) {
                name = device.name
                apply(await device.traits.get(Google.ArmDisarmTrait.self))
                subscription = device.traits.subscribe(Google.ArmDisarmTrait.self)
                    .receive(on: DispatchQueue.main)
                    .sink(receiveCompletion: { [weak self] in self?.finished($0) },
                          receiveValue: { [weak self] trait in MainActor.assumeIsolated { self?.apply(trait) } })
                foundBy = "ArmDisarm trait on \"\(device.name)\""
            } else {
                clearStatus()
                foundBy = nil
                error = devices.isEmpty
                    ? "Connected, but Google shared no devices with Jarvis. Tap Choose shared devices."
                    : "Alarm status not shared by Google"
            }
            writeReport()
        } catch {
            handle(error)
        }
    }

    private nonisolated func finished(_ completion: Subscribers.Completion<HomeError>) {
        if case .failure(let failure) = completion {
            Task { @MainActor in self.handle(failure) }
        }
    }

    /// Whether Google lets Jarvis see security systems, and whether the
    /// "professional monitoring" consent (which a monitored alarm may sit
    /// behind) has been given, per home. No names or IDs are kept.
    private func checkGrants(_ structures: Set<Structure>) async {
        var lines: [String] = ["Homes shared: \(structures.count)"]
        var needsConsent = false
        for (index, structure) in structures.enumerated() {
            let grants = await structure.permissions.deviceTypeGrants()
            let security = grants.contains(any: [GoogleSecuritySystemDeviceType.self] as [any DeviceType.Type])
            let consent = await structure.permissions.featureConsentState(features: StructureScopedPermissionsController.Feature.allCases)
            let consentText = StructureScopedPermissionsController.Feature.allCases
                .map { "\($0)=\(consent[$0].map { "\($0)" } ?? "?")" }
                .joined(separator: ", ")
            lines.append("Home \(index + 1): security-system grant=\(security), grants empty=\(grants.isEmpty), consent: \(consentText)")
            if consent[.professionalMonitoring] != .consented { needsConsent = true }
        }
        grantReport = lines
        needsMonitoringConsent = needsConsent
        structuresForConsent = Array(structures)
    }

    /// Google's consent sheet for professionally monitored alarms. Brian
    /// answers it; Jarvis then looks for the alarm again.
    func allowMonitoredAlarm() async {
        guard let home, !askingConsent else { return }
        askingConsent = true
        defer { askingConsent = false }
        consentLog.append("Asked for monitoring consent at \(Date().formatted(date: .omitted, time: .standard))")
        writeReport()
        for structure in structuresForConsent {
            let response = await structure.permissions.requestConsent(for: [.professionalMonitoring])
            consentLog.append("  answered at \(Date().formatted(date: .omitted, time: .standard)): \(response.map { "\($0)" } ?? "nil")")
            writeReport()
        }
        await use(home)
    }

    /// Follows every shared contact and occupancy sensor. Read only.
    private func watchSensors(_ devices: [HomeDevice]) {
        sensorSubscriptions = []
        var list: [Sensor] = []
        for device in devices {
            let id = device.id
            if device.types.contains(ContactSensorDeviceType.self) {
                let kind: Sensor.Kind = device.name.localizedCaseInsensitiveContains("window") ? .window : .door
                list.append(Sensor(id: id, name: device.name, kind: kind))
                sensorSubscriptions.append(
                    device.types.subscribe(ContactSensorDeviceType.self)
                        .map { $0.matterTraits.booleanStateTrait?.attributes.stateValue }
                        .receive(on: DispatchQueue.main)
                        .sink(receiveCompletion: { _ in }, receiveValue: { [weak self] contact in
                            // Matter BooleanState on a contact sensor: true = contact (closed).
                            MainActor.assumeIsolated {
                                self?.update(id, active: contact.map { !$0 }, raw: "stateValue=\(contact.map { "\($0)" } ?? "nil")")
                            }
                        })
                )
            } else if device.types.contains(OccupancySensorDeviceType.self) {
                list.append(Sensor(id: id, name: device.name, kind: .motion))
                sensorSubscriptions.append(
                    device.types.subscribe(OccupancySensorDeviceType.self)
                        .map { $0.matterTraits.occupancySensingTrait?.attributes.occupancy }
                        .receive(on: DispatchQueue.main)
                        .sink(receiveCompletion: { _ in }, receiveValue: { [weak self] occupancy in
                            MainActor.assumeIsolated {
                                self?.update(id, active: occupancy.map { $0.contains(.occupied) }, raw: "occupancy=\(occupancy.map { "\($0.rawValue)" } ?? "nil")")
                            }
                        })
                )
            }
        }
        sensors = list
    }

    private func update(_ id: String, active: Bool?, raw: String) {
        guard let index = sensors.firstIndex(where: { $0.id == id }) else { return }
        let before = sensors[index].active
        sensors[index].raw = raw
        if before != active {
            sensors[index].active = active
            if before != nil { sensors[index].since = Date() }
        }
        scheduleReport()
    }

    private var reportPending = false
    private func scheduleReport() {
        guard !reportPending else { return }
        reportPending = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            reportPending = false
            writeReport()
        }
    }

    /// Called when the app comes back to the foreground: asks Google for the
    /// device list again (at most once a minute) and, only if devices were
    /// added or removed, rebuilds the list. Existing subscriptions are left
    /// alone otherwise. Read only.
    /// Runs when Jarvis comes to the foreground, when the network changes,
    /// and every minute while no sensors are showing. Picks up new devices,
    /// and recovers when the launch-time session restore or device load
    /// failed (seen when Jarvis opened on a slow or changing network).
    func refreshIfStale() async {
        guard !askingConsent, !refreshing, link != .needsReconnect, link != .connecting else { return }
        refreshing = true
        defer { refreshing = false }
        guard let home else {
            guard started else { return }
            let asked = Date()
            guard let restored = await Home.restoreSession() else {
                // Explained once per run of failures, not every minute.
                if !restoreExplained {
                    log("Retry: no Google session restored")
                    await logWhyRestoreFailed(since: asked)
                }
                return
            }
            restoreExplained = false
            log("Retry: Google session restored")
            await use(restored)
            return
        }
        if !sensors.isEmpty, let last = lastDeviceQuery, Date().timeIntervalSince(last) < 60 { return }
        lastDeviceQuery = Date()
        let devices: Set<HomeDevice>
        do {
            devices = try await home.devices(enableMultipartDevices: true).list()
        } catch {
            log("Retry: device list failed: \(Self.describeError(error))")
            return
        }
        if Set(devices.map(\.id)) != knownDeviceIDs || sensors.isEmpty {
            log("Retry: reloading devices")
            await use(home)
        } else {
            log("Retry: no change (\(devices.count) devices, \(sensors.count) sensors)")
        }
    }
    private var refreshing = false

    private static func describeError(_ error: Error) -> String {
        if let homeError = error as? HomeError { return "HomeError \(homeError.code)" }
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)"
    }

    /// Opens Google's sheet for changing which homes and devices Jarvis can see.
    func chooseDevices() async {
        guard let home else { await connect(); return }
        await home.permissions.presentPermissionsUpdate()
        await use(home)
    }

    /// Records each shared device's name, types and traits (no IDs, places or
    /// account details) for Settings and for google-devices.txt.
    private func describe(_ devices: [HomeDevice]) async {
        var list: [SharedDevice] = []
        for device in devices {
            let types = GoogleHomeCatalog.deviceTypes
                .filter { device.types.contains($0) }
                .map { String(describing: $0) }
            let traits = GoogleHomeCatalog.traits
                .filter { device.traits.contains($0) }
                .map { String(describing: $0) }
            list.append(SharedDevice(name: device.name, types: types, traits: traits))
        }
        sharedDevices = list
    }

    private func writeReport() {
        var lines = ["Jarvis · devices Google Home shares with Jarvis", "Checked \(Date().formatted())", ""]
        lines += grantReport
        lines += consentLog
        lines.append("Alarm: " + (foundBy ?? "not found"))
        if let armState { lines.append("State: \(stateText) (\(armState))") }
        lines.append("")
        for device in sharedDevices {
            lines.append("• \(device.name)")
            lines.append("  types: " + (device.types.isEmpty ? "(none recognised)" : device.types.joined(separator: ", ")))
            lines.append("  traits: " + (device.traits.isEmpty ? "(none recognised)" : device.traits.joined(separator: ", ")))
        }
        if sharedDevices.isEmpty { lines.append("(no devices)") }
        lines.append("")
        lines.append("Sensor readings:")
        for sensor in sensors {
            lines.append("• \(sensor.name) [\(sensor.kind)]: \(sensor.stateText) (\(sensor.raw))" + (sensor.since.map { " since \($0.formatted(date: .omitted, time: .standard))" } ?? ""))
        }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("google-devices.txt"), atomically: true, encoding: .utf8)
    }

    private func apply(_ trait: Google.ArmDisarmTrait?) {
        guard let attributes = trait?.attributes else { return }
        isArmed = attributes.isArmed
        switch attributes.armState {
        case .armed?: armState = .armed
        case .disarmed?: armState = .disarmed
        case .preAlarm?: armState = .preAlarm
        case .alarm?: armState = .alarm
        case .exitCountdown?: armState = .exitCountdown
        default: armState = attributes.isArmed == true ? .armed : (attributes.isArmed == false ? .disarmed : .unknown)
        }
        let levelID = attributes.currentArmLevel ?? attributes.targetArmLevel
        currentArmLevel = levelID.map { id in
            attributes.availableArmLevels?.levels
                .first { $0.level == id }?
                .levelValues.first?.levelSynonym.first ?? id
        }
        lastUpdated = Date()
        error = nil
    }

    private func handle(_ failure: Error) {
        log("Error: \(Self.describeError(failure))")
        if let homeError = failure as? HomeError {
            switch homeError.code {
            case .permissionDenied, .unauthenticated:
                link = .needsReconnect
                error = "Google Home access was turned off or has expired"
                clearStatus()
                return
            case .cancelled:
                link = home == nil ? .notConnected : .connected
                return
            default:
                break
            }
        }
        if home == nil { link = .notConnected }
        error = "Couldn't reach Google Home: \(failure.localizedDescription)"
    }

    #else

    private init() {}
    func start() async {}
    func chooseDevices() async {}
    func refreshIfStale() async {}
    func allowMonitoredAlarm() async {}
    var askingConsent: Bool { false }
    func connect() async {}
    func reconnect() async {}

    #endif

    private func clearStatus() {
        name = nil
        armState = nil
        isArmed = nil
        currentArmLevel = nil
    }
}
