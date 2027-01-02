import Foundation
import Network
import Observation

enum HubError: LocalizedError {
    case notSetUp
    case badToken
    case notConnected
    case unexpected(String)
    case hub(String)

    var errorDescription: String? {
        switch self {
        case .notSetUp: return "The hub address or access token hasn't been set up yet."
        case .badToken: return "The hub didn't accept the access token. Create a new one and paste it in Settings."
        case .notConnected: return "Not connected to the hub."
        case .unexpected(let detail): return "The hub sent something unexpected (\(detail))."
        case .hub(let message): return message
        }
    }
}

/// One try at reaching the hub, for Settings > Connection details.
struct ConnectionAttempt: Codable, Identifiable, Equatable {
    var id = UUID()
    let at: Date
    let away: Bool
    let seconds: Double
    let network: String
    let result: String
    /// For a failed away attempt: how far it got, and whether a plain HTTPS
    /// request to the same address worked.
    var detail: String?
    /// "URLSession" or "Network": which WebSocket was used.
    var transport: String?
}

/// Holds the live connection to Home Assistant and the current state of
/// every device it knows about. All screens read from here.
///
/// Protocol: https://developers.home-assistant.io/docs/api/websocket
@Observable
@MainActor
final class HubStore {
    enum Status: Equatable {
        case notSetUp
        case connecting
        case connected
        case failed(String)
    }

    private(set) var status: Status = .notSetUp
    private(set) var entities: [String: HubEntity] = [:]
    private(set) var userName: String?
    /// When the hub last told us anything. Shown when the connection drops,
    /// so the board never passes off old information as current.
    private(set) var lastHeardFrom: Date?
    private(set) var upcomingEvents: [CalendarEvent] = []
    /// True when the hub has calendars but none of them could be read.
    private(set) var calendarsUnavailable = false
    /// Calendar reads that failed in a row. One slow or failed read right
    /// after the hub starts isn't worth an error on the board.
    private var calendarFailures = 0
    /// Whether the calendar has been read at least once since connecting.
    private(set) var calendarLoaded = false
    private(set) var forecast: [ForecastDay] = []
    private(set) var lastReply: String?
    /// Choices Jarvis offered with its last reply, shown as buttons, such as
    /// "Living room TV" and "Basement TV" after "Which TV?".
    private(set) var replyOptions: [String] = []
    /// Keeps a back-and-forth going ("Which TV?" then "Basement"). The hub
    /// forgets a conversation after 5 minutes, so an older one starts fresh.
    @ObservationIgnored private var conversationId: String?
    @ObservationIgnored private var conversationAt: Date = .distantPast
    /// Which connector made each entity (for example "tryfi"), and which
    /// device it belongs to, from the hub's entity registry.
    private(set) var platforms: [String: String] = [:]
    private(set) var deviceIds: [String: String] = [:]
    /// "config" or "diagnostic" for settings and status readouts that belong
    /// to a device rather than being a device of their own.
    private(set) var entityCategories: [String: String] = [:]
    /// Entities hidden or turned off in the hub's own settings.
    private(set) var hiddenEntities: Set<String> = []
    /// Registry device id to "maker|model", to spot one TV that two
    /// connectors list as two devices (e.g. Google Cast beside webOS).
    private(set) var deviceMakeModel: [String: String] = [:]
    /// Cameras that only give live WebRTC video (no still pictures), from the
    /// hub's camera/capabilities command.
    private(set) var liveOnlyCameras: Set<String> = []

    var settings = HubSettings()
    /// True when the current connection goes through the away address.
    private(set) var connectedAway = false

    @ObservationIgnored private var socket: HubSocket?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var nextId = 1
    @ObservationIgnored private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    @ObservationIgnored private var subscriptions: [Int: (JSONValue) -> Void] = [:]
    @ObservationIgnored private var reconnectAttempt = 0
    @ObservationIgnored private var keepAliveTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    /// The last 10 connection attempts, newest first, for Settings >
    /// Connection details. Holds which address kind, how long, and the
    /// outcome; never the token or the host name.
    private(set) var attempts: [ConnectionAttempt] = []
    /// What the device's network looks like now (from NWPathMonitor).
    private(set) var network = NetworkState()

    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let metrics = SocketMetrics()
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private var attemptStarted = Date()
    @ObservationIgnored private var attemptAway = false
    @ObservationIgnored private var attemptTransport = "URLSession"
    /// Which WebSocket to use for the away address: the last one that
    /// worked there, or the other one after a failure.
    @ObservationIgnored private var awayTransport = UserDefaults.standard.string(forKey: "hubAwayTransport") ?? "URLSession" {
        didSet { UserDefaults.standard.set(awayTransport, forKey: "hubAwayTransport") }
    }
    /// URLSession's WebSocket on the away address gets this long to sign in
    /// before Jarvis switches to the other WebSocket.
    private static let awayURLSessionTimeout: UInt64 = 6
    @ObservationIgnored private var timedOutGeneration: Int?
    @ObservationIgnored private var pingCheck: UUID?
    private static let attemptsKey = "hubConnectionAttempts"
    private static let homeTimeout: UInt64 = 8
    private static let awayTimeout: UInt64 = 20

    init() {
        // Our own session, so cellular and Low Data Mode are always allowed
        // and a missing network fails at once instead of waiting.
        let config = URLSessionConfiguration.default
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.waitsForConnectivity = false
        session = URLSession(configuration: config, delegate: metrics, delegateQueue: nil)
        if let data = UserDefaults.standard.data(forKey: Self.attemptsKey),
           let saved = try? JSONDecoder().decode([ConnectionAttempt].self, from: data) {
            attempts = saved
        }
        startPathMonitor()
        if settings.hasToken { connect() }
    }

    // MARK: Network

    struct NetworkState: Equatable {
        var known = false
        var satisfied = true
        /// On Wi-Fi or Ethernet, where the home address can work.
        var local = true
        /// Why there's no usable network, in words, when there isn't one.
        var problem: String?
    }

    private func startPathMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            var state = NetworkState()
            state.known = true
            state.satisfied = path.status == .satisfied
            state.local = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            if path.status != .satisfied {
                switch path.unsatisfiedReason {
                case .cellularDenied:
                    state.problem = "Jarvis isn't allowed to use cellular data. Turn it on in Settings > Jarvis > Cellular Data."
                case .wifiDenied:
                    state.problem = "Jarvis isn't allowed to use Wi-Fi. Turn it on in Settings > Jarvis."
                case .localNetworkDenied:
                    state.problem = "Jarvis isn't allowed on the local network. Turn on Local Network in Settings > Jarvis."
                default:
                    state.problem = "This device has no internet connection."
                }
            }
            Task { @MainActor in self?.networkChanged(state) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "jarvis.network"))
    }

    private func networkChanged(_ state: NetworkState) {
        let old = network
        network = state
        #if os(iOS)
        if state.satisfied && state != old { Task { await GoogleAlarm.shared.refreshIfStale() } }
        #endif
        guard settings.hasToken, state != old else { return }
        guard state.satisfied else {
            if status != .connected, let problem = state.problem { status = .failed(problem) }
            return
        }
        let wantsAway = settings.hasAwayAddress && !state.local
        switch status {
        case .connected:
            // A home connection can't survive leaving the Wi-Fi.
            if !connectedAway && !state.local { reconnectNow(away: wantsAway) }
        case .connecting:
            if wantsAway && !attemptAway { reconnectNow(away: true) }
        default:
            // Back on Wi-Fi: try home first. Off it: go straight to away.
            reconnectNow(away: wantsAway)
        }
    }

    private func reconnectNow(away: Bool) {
        settings.useAway = away && settings.hasAwayAddress
        reconnectAttempt = 0
        connect()
    }

    // MARK: Connection

    func connect() {
        // Off Wi-Fi, the home address (homeassistant.local) can't work.
        if network.known, !network.local, settings.hasAwayAddress { settings.useAway = true }
        guard let token = settings.token, let url = settings.webSocketURL else {
            disconnect()
            status = .notSetUp
            return
        }
        disconnect()
        generation += 1
        let gen = generation
        status = .connecting
        attemptStarted = Date()
        attemptAway = settings.useAway && settings.hasAwayAddress
        attemptTransport = attemptAway ? awayTransport : "URLSession"
        let task: HubSocket = attemptTransport == "Network"
            ? NetworkHubSocket(url: url)
            : URLSessionHubSocket(session: session, url: url)
        socket = task
        task.start()
        Task { await self.run(task: task, token: token, gen: gen) }
        // Give up on an address that hasn't let us sign in by then: 8 seconds
        // for home (homeassistant.local can hang away from home); for away,
        // 6 with URLSession (then the other WebSocket gets a turn) and 20
        // with Network (cellular can be slow).
        let wait = !attemptAway ? Self.homeTimeout
            : (attemptTransport == "URLSession" ? Self.awayURLSessionTimeout : Self.awayTimeout)
        Task {
            try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            guard gen == self.generation, self.status == .connecting else { return }
            self.timedOutGeneration = gen
            task.close()
        }
    }

    func disconnect() {
        generation += 1
        keepAliveTask?.cancel()
        refreshTask?.cancel()
        socket?.close()
        socket = nil
        failPending(HubError.notConnected)
    }

    /// Called when the app comes back to the screen. A connection that went
    /// quiet while Jarvis was in the background is checked with a ping and
    /// replaced if it doesn't answer within 5 seconds.
    func reconnectIfNeeded() {
        guard settings.hasToken else { return }
        switch status {
        case .connecting:
            return
        case .connected:
            if !connectedAway && network.known && !network.local {
                reconnectNow(away: true)
                return
            }
            guard let task = socket else { connect(); return }
            let check = UUID()
            pingCheck = check
            let gen = generation
            task.sendPing { error in
                Task { @MainActor in
                    guard self.pingCheck == check else { return }
                    self.pingCheck = nil
                    if error != nil, gen == self.generation { self.connect() }
                }
            }
            Task {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard self.pingCheck == check, gen == self.generation else { return }
                self.pingCheck = nil
                self.connect()
            }
        default:
            reconnectAttempt = 0
            connect()
        }
    }

    private func run(task: HubSocket, token: String, gen: Int) async {
        do {
            let hello = try await receive(task)
            guard hello["type"]?.string == "auth_required" else {
                throw HubError.unexpected("no sign-in request")
            }
            try await send(task, ["type": "auth", "access_token": .string(token)])
            let auth = try await receive(task)
            switch auth["type"]?.string {
            case "auth_ok": break
            case "auth_invalid": throw HubError.badToken
            default: throw HubError.unexpected(auth["type"]?.string ?? "no reply to sign-in")
            }
            guard gen == generation else { return }
            status = .connected
            connectedAway = attemptAway
            record(away: attemptAway, result: "Connected")
            reconnectAttempt = 0
            lastHeardFrom = Date()
            startKeepAlive(task: task, gen: gen)
            Task { await self.loadEverything(gen: gen) }

            while true {
                let message = try await receive(task)
                guard gen == generation else { return }
                handle(message)
            }
        } catch {
            guard gen == generation else { return }
            let wasConnected = status == .connected
            let timedOut = timedOutGeneration == gen
            failPending(error)
            keepAliveTask?.cancel()
            socket = nil
            connectedAway = false
            if let hubError = error as? HubError, case .badToken = hubError {
                status = .failed(HubError.badToken.localizedDescription)
                record(away: attemptAway, result: "Token not accepted")
                return
            }
            let reason = connectionProblem(error, away: attemptAway, timedOut: timedOut, wasConnected: wasConnected)
            status = .failed(reason)
            record(away: attemptAway, result: wasConnected ? "Dropped: \(Self.code(error))" : (timedOut ? String(format: "No answer in %.0f s", Date().timeIntervalSince(attemptStarted)) : Self.code(error)))
            if attemptAway && !wasConnected, let attempt = attempts.first?.id {
                let taskId = task.metricsId
                Task { await self.investigate(attempt: attempt, taskId: taskId) }
            }
            // The away address failed: give the other WebSocket a turn,
            // straight away after URLSession's (it has stalled on cellular).
            if attemptAway && !wasConnected && settings.hasAwayAddress {
                let tried = attemptTransport
                awayTransport = tried == "URLSession" ? "Network" : "URLSession"
                if tried == "URLSession" {
                    settings.useAway = true
                    let next = generation
                    Task {
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        guard next == self.generation, self.status != .connected, self.status != .connecting else { return }
                        self.connect()
                    }
                    return
                }
            }
            // Off Wi-Fi only the away address can work: keep trying it.
            if network.known, !network.local, settings.hasAwayAddress {
                settings.useAway = true
                scheduleReconnect(gen: gen)
                return
            }
            // When one address fails, try the other one next (home Wi-Fi vs away).
            if settings.hasAwayAddress {
                settings.useAway.toggle()
                if reconnectAttempt == 0 || settings.useAway {
                    // Switch over right away the first time.
                    reconnectAttempt += 1
                    let next = generation
                    Task {
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        guard next == self.generation else { return }
                        self.connect()
                    }
                    return
                }
            }
            scheduleReconnect(gen: gen)
        }
    }

    /// Always tries again: after 2, 4, 8 … up to 30 seconds.
    private func scheduleReconnect(gen: Int) {
        reconnectAttempt += 1
        let delay = min(30.0, pow(2.0, Double(reconnectAttempt)))
        Task {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard gen == self.generation, self.status != .connected, self.status != .connecting else { return }
            self.connect()
        }
    }

    private func connectionProblem(_ error: Error, away: Bool, timedOut: Bool, wasConnected: Bool) -> String {
        if network.known, !network.satisfied, let problem = network.problem { return problem }
        let which = away ? "away address" : "home address"
        if timedOut {
            return "The hub didn't answer in time on the \(which). Trying again."
        }
        if wasConnected { return "Lost the connection to the hub. Reconnecting." }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorNotConnectedToInternet:
                return "This device has no internet connection."
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorTimedOut,
                 NSURLErrorNetworkConnectionLost, NSURLErrorDNSLookupFailed:
                return "Can't reach the hub on the \(which). Trying again."
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid:
                return "The \(which) gave a secure-connection error. Trying again."
            default:
                break
            }
        }
        return Self.describe(error)
    }

    /// A short code for the details list, such as "Error -1004".
    private static func code(_ error: Error) -> String {
        if let hubError = error as? HubError { return hubError.localizedDescription }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain { return "Error \(nsError.code)" }
        return "\(nsError.domain) \(nsError.code)"
    }

    /// After a failed away attempt: notes how far the connection got and
    /// tries a plain HTTPS request to the same address, so Connection
    /// details shows whether the network path or the live connection is at fault.
    private func investigate(attempt: UUID, taskId: Int?) async {
        try? await Task.sleep(nanoseconds: 1_000_000_000) // the timing report comes just after the cancel
        var parts: [String] = []
        if let taskId, let summary = metrics.summary(for: taskId) { parts.append(summary) }
        if let base = HubSettings.url(from: settings.awayAddress, defaultScheme: "https") {
            var request = URLRequest(url: base.appendingPathComponent("manifest.json"))
            request.timeoutInterval = 10
            let start = Date()
            do {
                let (_, response) = try await session.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                parts.append(String(format: "HTTPS check: %d in %.1f s", code, Date().timeIntervalSince(start)))
            } catch {
                parts.append(String(format: "HTTPS check: %@ after %.1f s", Self.code(error), Date().timeIntervalSince(start)))
            }
            let start2 = Date()
            do {
                let reply = try await NetworkHTTP.send(request, timeout: 10)
                parts.append(String(format: "Network HTTPS check: %d in %.1f s", reply.status, Date().timeIntervalSince(start2)))
            } catch {
                parts.append(String(format: "Network HTTPS check: %@ after %.1f s", Self.code(error), Date().timeIntervalSince(start2)))
            }
        }
        guard let index = attempts.firstIndex(where: { $0.id == attempt }) else { return }
        attempts[index].detail = parts.joined(separator: "\n")
        if let data = try? JSONEncoder().encode(attempts) {
            UserDefaults.standard.set(data, forKey: Self.attemptsKey)
        }
    }

    private func record(away: Bool, result: String) {
        let attempt = ConnectionAttempt(at: Date(), away: away,
                                        seconds: Date().timeIntervalSince(attemptStarted),
                                        network: network.known ? (network.satisfied ? (network.local ? "Wi-Fi" : "Cellular") : "None") : "",
                                        result: result, transport: attemptTransport)
        attempts = Array(([attempt] + attempts).prefix(10))
        if let data = try? JSONEncoder().encode(attempts) {
            UserDefaults.standard.set(data, forKey: Self.attemptsKey)
        }
    }

    private func startKeepAlive(task: HubSocket, gen: Int) {
        keepAliveTask?.cancel()
        keepAliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard !Task.isCancelled, gen == self.generation else { return }
                task.sendPing { error in
                    if error != nil { task.close() }
                }
            }
        }
    }

    private func loadEverything(gen: Int) async {
        do {
            _ = try await request(["type": "subscribe_events", "event_type": "state_changed"])
            let states = try await request(["type": "get_states"])
            guard gen == generation else { return }
            var fresh: [String: HubEntity] = [:]
            for item in states.array ?? [] {
                if let entity = HubEntity(json: item) { fresh[entity.entityId] = entity }
            }
            entities = fresh
            if let user = try? await request(["type": "auth/current_user"]) {
                userName = user["name"]?.string
            }
            await learnAwayAddress()
            await loadRegistry()
        } catch {
            return
        }
        refreshTask?.cancel()
        refreshTask = Task {
            while !Task.isCancelled, gen == self.generation {
                await self.refreshCalendar()
                await self.refreshForecast()
                await self.checkICloudSignIn()
                // Try again soon after a failed calendar read, otherwise every 15 minutes.
                let wait: UInt64 = self.calendarFailures > 0 ? 30 : 15 * 60
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            }
        }
    }

    /// Fills in the away address from the hub when it isn't set yet: the
    /// Home Assistant Cloud remote address if Remote access is on, else the
    /// hub's own "external URL" setting. Never replaces an address typed in.
    private func learnAwayAddress() async {
        guard !settings.hasAwayAddress else { return }
        var found: String?
        if let cloud = try? await request(["type": "cloud/status"]) {
            let domain = cloud["remote_domain"]?.string
            let enabled = cloud["prefs"]?["remote_enabled"]?.bool ?? cloud["remote_enabled"]?.bool ?? false
            if enabled, let domain, !domain.isEmpty { found = "https://" + domain }
        }
        if found == nil, let config = try? await request(["type": "get_config"]),
           let external = config["external_url"]?.string, external.lowercased().hasPrefix("https://") {
            found = external
        }
        if let found { settings.awayAddress = found }
    }

    /// Reads which connector made each entity. Runs at connect, and again
    /// when the hub reports an entity we haven't seen (a newly added device).
    private func loadRegistry() async {
        guard let registry = try? await request(["type": "config/entity_registry/list"]) else { return }
        var platformMap: [String: String] = [:]
        var deviceMap: [String: String] = [:]
        var categoryMap: [String: String] = [:]
        var hidden: Set<String> = []
        for item in registry.array ?? [] {
            guard let id = item["entity_id"]?.string else { continue }
            if let platform = item["platform"]?.string { platformMap[id] = platform }
            if let device = item["device_id"]?.string { deviceMap[id] = device }
            if let category = item["entity_category"]?.string { categoryMap[id] = category }
            if item["hidden_by"]?.string != nil || item["disabled_by"]?.string != nil { hidden.insert(id) }
        }
        platforms = platformMap
        deviceIds = deviceMap
        entityCategories = categoryMap
        hiddenEntities = hidden
        if let devices = try? await request(["type": "config/device_registry/list"]) {
            var makeModel: [String: String] = [:]
            for item in devices.array ?? [] {
                guard let id = item["id"]?.string, let maker = item["manufacturer"]?.string,
                      let model = item["model"]?.string else { continue }
                makeModel[id] = "\(maker.lowercased())|\(model.lowercased())"
            }
            deviceMakeModel = makeModel
        }
        writeTrackerCheck()
        await writeMediaDeviceCheck()
        await ensureICloudKeepAlive()
        await loadCameraCapabilities()
    }

    /// Temporary: the registry devices behind each TV and speaker (maker,
    /// model, name, area, connections; no tokens) in Application Support/
    /// Jarvis/media-devices.txt, to tell which TV is which.
    private func writeMediaDeviceCheck() async {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let registry = try? await request(["type": "config/device_registry/list"]) else { return }
        let folder = base.appendingPathComponent("Jarvis", isDirectory: true)
        func text(_ value: JSONValue?) -> String {
            guard let value else { return "-" }
            if let string = value.string { return string }
            if let int = value.int { return String(int) }
            if let array = value.array { return "[" + array.map { text($0) }.joined(separator: "; ") + "]" }
            return "?"
        }
        let devices = Dictionary((registry.array ?? []).compactMap { item in item["id"]?.string.map { ($0, item) } },
                                 uniquingKeysWith: { first, _ in first })
        var lines: [String] = []
        for player in list("media_player").sorted(by: { $0.entityId < $1.entityId }) {
            let id = deviceIds[player.entityId]
            let sharing = id.map { device in entities.values.filter { deviceIds[$0.entityId] == device && $0.entityId != player.entityId }.map(\.entityId).sorted() } ?? []
            var line = "\(player.entityId) | platform=\(platforms[player.entityId] ?? "?") | state=\(player.state) | supported_features=\(text(player["supported_features"])) | restored=\(text(player["restored"])) | device=\(id ?? "-") | same device: \(sharing.joined(separator: ","))"
            if let id, let device = devices[id] {
                for key in ["name", "name_by_user", "manufacturer", "model", "model_id", "sw_version", "hw_version", "area_id", "entry_type", "disabled_by", "via_device_id", "connections", "identifiers", "config_entries"] {
                    line += " | \(key)=\(text(device[key]))"
                }
            }
            lines.append(line)
        }
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("media-devices.txt"), atomically: true, encoding: .utf8)
    }

    /// Temporary: lists the location trackers the hub reports (names and
    /// which details they carry, no positions) in Application Support/Jarvis/
    /// tracker-check.txt on this device, to sort out the Family screen.
    private func writeTrackerCheck() {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let folder = base.appendingPathComponent("Jarvis", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var lines: [String] = []
        for tracker in list("device_tracker").sorted(by: { $0.entityId < $1.entityId }) {
            let keys = tracker.attributes.keys.filter { !["latitude", "longitude", "gps_accuracy"].contains($0) }.sorted()
            lines.append([
                tracker.entityId,
                "platform=\(platforms[tracker.entityId] ?? "?")",
                "name=\(tracker.name)",
                "state=\(tracker.state)",
                "device_name=\(tracker["device_name"]?.string ?? "-")",
                "owner_fullname=\(tracker["owner_fullname"]?.string ?? "-")",
                "has_location=\(tracker["latitude"] != nil)",
                "attributes=\(keys.joined(separator: ","))",
            ].joined(separator: " | "))
        }
        lines.append("person entities: " + list("person").map { "\($0.entityId) (\($0.name)) state=\($0.state)" }.joined(separator: "; "))
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("tracker-check.txt"), atomically: true, encoding: .utf8)
        // Every entity with its connector, name and the names of its details
        // (no values), to see what newly connected things offer.
        let all = entities.values.sorted { $0.entityId < $1.entityId }.map { entity in
            let platform = platforms[entity.entityId] ?? "?"
            // Car, weather (NWS) and myQ readings also get their value, to check how Jarvis shows them.
            // The robot vacuum and its readings also get their values, to build its tile.
            let isVacuumPart = (entity.domain == "vacuum" && platform != "litterrobot")
                || entity.entityId.contains("robot_vacuum") || platform == "tapo_rv30"
                // Pets: the Fi collar, the Litter-Robot and the Halo collar.
                || ["tryfi", "litterrobot", "localthings"].contains(platform) || platform.localizedCaseInsensitiveContains("halo")
            let vacuumInfo = isVacuumPart
                ? ["supported_features", "fan_speed", "fan_speed_list", "options", "unit_of_measurement"].compactMap { key -> String? in
                    guard let value = entity[key] else { return nil }
                    let text = value.string ?? value.int.map(String.init) ?? value.double.map { String($0) }
                        ?? (value.stringArray.isEmpty ? "?" : value.stringArray.joined(separator: ","))
                    return " | \(key)=\(text)"
                }.joined()
                : ""
            let showState = (["uconnect", "mbapi2020", "nws"].contains(platform) && ["sensor", "binary_sensor", "lock", "button", "switch"].contains(entity.domain)
                && !entity.entityId.hasSuffix("_car")) || entity.domain == "media_player"
                || platform.localizedCaseInsensitiveContains("myq")
                || isVacuumPart
            // TVs and speakers also get their input and device, to sort out duplicates.
            let mediaInfo = entity.domain == "media_player"
                ? " | source=\(entity["source"]?.string ?? "-") | device=\(deviceIds[entity.entityId] ?? "-")"
                : ""
            return "\(entity.entityId) | platform=\(platform) | name=\(entity.name)\(showState ? " | state=\(entity.state)" : "")\(mediaInfo)\(vacuumInfo)\(hiddenEntities.contains(entity.entityId) ? " | hidden" : "")\(entityCategories[entity.entityId].map { " | category=\($0)" } ?? "") | attributes=\(entity.attributes.keys.sorted().joined(separator: ","))"
        }
        try? all.joined(separator: "\n").write(to: folder.appendingPathComponent("entity-check.txt"), atomically: true, encoding: .utf8)
    }

    private func loadCameraCapabilities() async {
        var live: Set<String> = []
        for camera in list("camera") {
            guard let result = try? await request(["type": "camera/capabilities", "entity_id": .string(camera.entityId)]) else { continue }
            if result["frontend_stream_types"]?.stringArray.contains("web_rtc") == true {
                live.insert(camera.entityId)
            }
        }
        liveOnlyCameras = live
    }

    @ObservationIgnored private var registryReloadPending = false

    private func reloadRegistrySoon() {
        guard !registryReloadPending else { return }
        registryReloadPending = true
        Task {
            // Wait for a new connector to finish adding all its entities.
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            await self.loadRegistry()
            self.registryReloadPending = false
        }
    }

    private func handle(_ message: JSONValue) {
        lastHeardFrom = Date()
        switch message["type"]?.string {
        case "result":
            guard let id = message["id"]?.int, let continuation = pending.removeValue(forKey: id) else { return }
            if message["success"]?.bool == true {
                continuation.resume(returning: message["result"] ?? .null)
            } else {
                let text = message["error"]?["message"]?.string ?? "The hub refused the request."
                continuation.resume(throwing: HubError.hub(text))
            }
        case "event":
            if let id = message["id"]?.int, let handler = subscriptions[id] {
                handler(message["event"] ?? .null)
                return
            }
            guard let data = message["event"]?["data"], let id = data["entity_id"]?.string else { return }
            if let newState = data["new_state"], let entity = HubEntity(json: newState) {
                noticeDoorbell(entity, oldState: data["old_state"]?["state"]?.string)
                if entities[id] == nil && platforms[id] == nil && !platforms.isEmpty {
                    reloadRegistrySoon()
                }
                entities[id] = entity
            } else {
                entities[id] = nil
            }
        default:
            break
        }
    }

    // MARK: Doorbell

    /// A press of the doorbell button, while Jarvis is connected.
    struct DoorbellRing: Equatable {
        let at: Date
        /// The doorbell's camera, to watch live.
        let camera: String?
        /// The myQ garage keypad has a doorbell of its own.
        var atGarage = false
    }

    /// Set each time someone presses the doorbell, so the screen can jump to
    /// the doorbell's live view.
    private(set) var doorbellRing: DoorbellRing?

    /// The Nest doorbell's "Chime" event entity changes its state to the time
    /// of each press. A change from "unavailable" (the hub restarting) or to
    /// an old time is not a press.
    private func noticeDoorbell(_ entity: HubEntity, oldState: String?) {
        guard entity.domain == "event",
              entity["device_class"]?.string == "doorbell" || entity.entityId.hasSuffix("_chime"),
              let oldState, oldState != "unavailable", oldState != entity.state,
              !entity.isOffline,
              let pressed = HubDate.parse(entity.state), abs(pressed.timeIntervalSinceNow) < 120
        else { return }
        let device = deviceIds[entity.entityId]
        let camera = list("camera").first { device != nil && deviceIds[$0.entityId] == device } ?? doorbellCamera
        doorbellRing = DoorbellRing(at: Date(), camera: camera?.entityId,
                                    atGarage: platforms[entity.entityId]?.localizedCaseInsensitiveContains("myq") == true)
    }

    // MARK: Sending

    @discardableResult
    func request(_ payload: [String: JSONValue]) async throws -> JSONValue {
        guard let task = socket, status == .connected else { throw HubError.notConnected }
        let id = nextId
        nextId += 1
        var message = payload
        message["id"] = .int(id)
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task {
                do {
                    try await self.send(task, message)
                } catch {
                    if let waiting = self.pending.removeValue(forKey: id) {
                        waiting.resume(throwing: error)
                    }
                }
            }
        }
    }

    /// Starts a subscription, such as a camera's live video negotiation. The
    /// handler is registered before sending, so no early event is missed.
    func subscribe(_ payload: [String: JSONValue], onEvent: @escaping (JSONValue) -> Void) async throws -> Int {
        guard let task = socket, status == .connected else { throw HubError.notConnected }
        let id = nextId
        nextId += 1
        subscriptions[id] = onEvent
        var message = payload
        message["id"] = .int(id)
        do {
            _ = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<JSONValue, Error>) in
                pending[id] = continuation
                Task {
                    do {
                        try await self.send(task, message)
                    } catch {
                        if let waiting = self.pending.removeValue(forKey: id) {
                            waiting.resume(throwing: error)
                        }
                    }
                }
            }
        } catch {
            subscriptions[id] = nil
            throw error
        }
        return id
    }

    func unsubscribe(_ id: Int) {
        guard subscriptions.removeValue(forKey: id) != nil else { return }
        Task { try? await request(["type": "unsubscribe_events", "subscription": .int(id)]) }
    }

    /// Like call, but hands the hub's refusal back to the caller (the Halo
    /// call-home button shows it).
    func callChecked(_ domain: String, _ service: String, entity: String, data: [String: JSONValue] = [:]) async throws {
        try await request([
            "type": "call_service",
            "domain": .string(domain),
            "service": .string(service),
            "target": ["entity_id": .string(entity)],
            "service_data": .object(data),
        ])
    }

    /// Ask the hub to do something, such as turning on a light.
    /// Returns what went wrong, or nil when the hub carried it out.
    @discardableResult
    /// Pass no entity for an action that takes all it needs in `data` and
    /// refuses a target (such as MercedesME's engine start, keyed by VIN).
    func call(_ domain: String, _ service: String, entity: String?, data: [String: JSONValue] = [:]) async -> String? {
        do {
            var payload: [String: JSONValue] = [
                "type": "call_service",
                "domain": .string(domain),
                "service": .string(service),
                "service_data": .object(data),
            ]
            if let entity { payload["target"] = ["entity_id": .string(entity)] }
            try await request(payload)
            return nil
        } catch {
            let problem = Self.describe(error)
            lastReply = "That didn't work: \(problem)"
            return problem
        }
    }

    /// Send a typed or spoken request to the hub's assistant. When Claude is
    /// set up in the hub (the Anthropic connection), requests go to Claude;
    /// otherwise to the hub's own built-in assistant.
    func ask(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var payload: [String: JSONValue] = ["type": "conversation/process", "text": .string(trimmed)]
        if let agent = claudeAgent { payload["agent_id"] = .string(agent) }
        if let conversationId, Date().timeIntervalSince(conversationAt) < 4 * 60 {
            payload["conversation_id"] = .string(conversationId)
        }
        replyOptions = []
        do {
            let result = try await request(payload)
            conversationId = result["conversation_id"]?.string
            conversationAt = Date()
            let speech = result["response"]?["speech"]?["plain"]?["speech"]?.string ?? "Done."
            let (reply, options) = Self.splitOptions(speech)
            lastReply = reply
            replyOptions = options
        } catch {
            lastReply = Self.describe(error)
        }
    }

    /// Claude's conversation entity in the hub, if the Anthropic connection
    /// is set up.
    var claudeAgent: String? {
        list("conversation").first { platforms[$0.entityId] == "anthropic" }?.entityId
    }

    /// Claude is told (in the hub's Instructions) to end a question with a
    /// line such as "Options: Living room TV | Basement TV". That line
    /// becomes buttons and is taken out of the spoken reply.
    static func splitOptions(_ speech: String) -> (String, [String]) {
        var lines = speech.components(separatedBy: "\n")
        guard let index = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("options:") })
        else { return (speech, []) }
        let line = lines.remove(at: index)
        let list = line.drop { $0 != ":" }.dropFirst()
        let options = list.split(separator: "|")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(6)
        let reply = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (reply.isEmpty ? "Which one?" : reply, Array(options))
    }

    // MARK: Calendar and weather

    func refreshCalendar() async {
        // Family events only: the Rain Bird's watering schedule is a calendar too.
        // A calendar the hub marks unavailable can't be read, so it's skipped;
        // if another calendar (such as a CalDAV one) works, its events show.
        let allCalendars = list("calendar").filter { platforms[$0.entityId] != "rainbird" }
        let calendars = allCalendars.filter { $0.state != "unavailable" }
        if calendars.isEmpty && !allCalendars.isEmpty {
            calendarFailures += 1
            calendarsUnavailable = upcomingEvents.isEmpty
            return
        }
        guard !calendars.isEmpty else {
            upcomingEvents = []
            calendarsUnavailable = false
            calendarLoaded = true
            return
        }
        // From the start of today, six weeks ahead: enough for a month view.
        let now = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 42, to: now) ?? now.addingTimeInterval(42 * 24 * 3600)
        var events: [CalendarEvent] = []
        var readable = 0
        // Temporary: what each calendar returned, without event titles.
        var check: [String] = ["calendar check \(Date()) start=\(HubDate.string(now)) end=\(HubDate.string(end))"]
        for calendar in calendars {
            let path = "/api/calendars/\(calendar.entityId)"
            let query = [
                URLQueryItem(name: "start", value: HubDate.string(now)),
                URLQueryItem(name: "end", value: HubDate.string(end)),
            ]
            let data: Data
            do {
                // iCloud can take a while to answer the first read after
                // the hub starts, so the calendar gets more time than other reads.
                data = try await restGet(path, query: query, timeout: 45)
            } catch {
                check.append("\(calendar.entityId) state=\(calendar.state) request failed: \(error)")
                continue
            }
            guard let list = try? JSONDecoder().decode([JSONValue].self, from: data) else {
                check.append("\(calendar.entityId) state=\(calendar.state) unreadable answer: \(String(decoding: data.prefix(200), as: UTF8.self))")
                continue
            }
            readable += 1
            var unparsed = 0
            for item in list {
                let startText = item["start"]?["dateTime"]?.string ?? item["start"]?["date"]?.string
                if HubDate.parse(startText) == nil {
                    unparsed += 1
                    if unparsed <= 3 { check.append("  unparsed start: \(startText ?? "nil")") }
                }
            }
            check.append("\(calendar.entityId) state=\(calendar.state) events=\(list.count) unparsed=\(unparsed) firstStart=\(list.first?["start"].map { "\($0)" } ?? "-")")
            for (index, item) in list.enumerated() {
                let startText = item["start"]?["dateTime"]?.string ?? item["start"]?["date"]?.string
                guard let start = HubDate.parse(startText) else { continue }
                let endText = item["end"]?["dateTime"]?.string ?? item["end"]?["date"]?.string
                events.append(CalendarEvent(
                    id: "\(calendar.entityId)-\(item["uid"]?.string ?? String(index))-\(start.timeIntervalSince1970)",
                    calendarName: calendar.name,
                    summary: item["summary"]?.string ?? "Event",
                    start: start,
                    end: HubDate.parse(endText),
                    isAllDay: item["start"]?["date"] != nil,
                    location: item["location"]?.string
                ))
            }
        }
        if readable == 0 {
            calendarFailures += 1
            // Keep what was shown before, and only say the calendar can't be
            // reached once it has failed twice in a row.
            calendarsUnavailable = calendarFailures >= 2 && upcomingEvents.isEmpty
        } else {
            calendarFailures = 0
            calendarsUnavailable = false
            calendarLoaded = true
            upcomingEvents = events.sorted { $0.start < $1.start }
        }
        check.append("total shown=\(upcomingEvents.count) calendars=\(calendars.count)")
        if let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let folder = base.appendingPathComponent("Jarvis", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? check.joined(separator: "\n").write(to: folder.appendingPathComponent("calendar-check.txt"), atomically: true, encoding: .utf8)
        }
    }

    /// The weather Jarvis shows: the National Weather Service connector when
    /// the hub has it (Brian's pick), otherwise any weather entity.
    var weatherEntity: HubEntity? {
        list(platform: "nws", domain: "weather").first ?? list("weather").first
    }

    /// True when the weather comes from the National Weather Service.
    var weatherIsNWS: Bool {
        guard let weather = weatherEntity else { return false }
        return platforms[weather.entityId] == "nws"
    }

    /// The weather now, in the hub's words, plus "flurries" for very light
    /// snow, "pouring" for heavy rain and "mostlycloudy", which the National Weather Service
    /// connector doesn't tell apart. Nil while it isn't reporting.
    var weatherCondition: String? {
        guard let weather = weatherEntity, !weather.isOffline else { return nil }
        return weatherIsNWS ? StationReport.shared.refine(weather.state) : weather.state
    }

    func refreshForecast() async {
        guard let weather = weatherEntity else {
            forecast = []
            return
        }
        // NWS offers only "hourly" and "twice_daily" (day and night periods).
        let nws = platforms[weather.entityId] == "nws"
        do {
            let result = try await request([
                "type": "call_service",
                "domain": "weather",
                "service": "get_forecasts",
                "target": ["entity_id": .string(weather.entityId)],
                "service_data": ["type": .string(nws ? "twice_daily" : "daily")],
                "return_response": true,
            ])
            let items = result["response"]?[weather.entityId]?["forecast"]?.array ?? []
            forecast = nws ? Self.pairPeriods(items) : items.compactMap { item in
                guard let date = HubDate.parse(item["datetime"]?.string) else { return nil }
                return ForecastDay(
                    date: date,
                    condition: item["condition"]?.string ?? "",
                    high: item["temperature"]?.double,
                    low: item["templow"]?.double,
                    precipitationChance: item["precipitation_probability"]?.double
                )
            }
        } catch {
            forecast = []
        }
    }

    /// Turns NWS day and night periods into one entry per calendar day: the
    /// daytime period gives the high and the picture, the night that starts
    /// that evening gives the low, and the rain chance is the larger of the two.
    /// Late in the day the first entry is tonight only, so it has no high.
    private static func pairPeriods(_ items: [JSONValue]) -> [ForecastDay] {
        struct Period { let start: Date; let isDay: Bool; let temperature: Double?; let condition: String; let rain: Double? }
        let periods: [Period] = items.compactMap { item in
            guard let start = HubDate.parse(item["datetime"]?.string) else { return nil }
            return Period(
                start: start,
                isDay: item["is_daytime"]?.bool ?? true,
                temperature: item["temperature"]?.double,
                condition: item["condition"]?.string ?? "",
                rain: item["precipitation_probability"]?.double
            )
        }
        let calendar = Calendar.current
        var days: [Date: (day: Period?, night: Period?)] = [:]
        for period in periods {
            let key = calendar.startOfDay(for: period.start)
            var entry = days[key] ?? (nil, nil)
            if period.isDay { entry.day = entry.day ?? period } else { entry.night = entry.night ?? period }
            days[key] = entry
        }
        return days.keys.sorted().map { key in
            let entry = days[key]!
            let rains = [entry.day?.rain, entry.night?.rain].compactMap { $0 }
            return ForecastDay(
                date: key,
                condition: entry.day?.condition ?? entry.night?.condition ?? "",
                high: entry.day?.temperature,
                low: entry.night?.temperature,
                precipitationChance: rains.max()
            )
        }
    }

    // MARK: Plain web requests (calendar events, camera pictures)

    func restGet(_ path: String, query: [URLQueryItem] = [], timeout: TimeInterval = 15) async throws -> Data {
        guard let base = settings.baseURL, let token = settings.token,
              var parts = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        else { throw HubError.notSetUp }
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw HubError.notSetUp }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = timeout
        return try await perform(request, timeout: timeout)
    }

    func restPost(_ path: String, body: [String: Any], timeout: TimeInterval = 15) async throws -> Data {
        guard let base = settings.baseURL, let token = settings.token else { throw HubError.notSetUp }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = timeout
        return try await perform(request, timeout: timeout)
    }

    /// Sends a plain web request to the hub. While the live connection is on
    /// the away address through the Network WebSocket (URLSession's stalled
    /// there), the request goes through Network.framework too. Otherwise
    /// URLSession, falling back to Network.framework if an away request
    /// times out.
    private func perform(_ request: URLRequest, timeout: TimeInterval) async throws -> Data {
        let away = settings.useAway && settings.hasAwayAddress
        if away && (attemptTransport == "Network" || awayTransport == "Network") {
            let reply = try await NetworkHTTP.send(request, timeout: timeout)
            guard reply.status == 200 else { throw HubError.hub("The hub answered with code \(reply.status).") }
            return reply.body
        }
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw HubError.hub("The hub answered with code \(http.statusCode).")
            }
            return data
        } catch let error as URLError where away && [.timedOut, .networkConnectionLost, .cannotConnectToHost].contains(error.code) {
            let reply = try await NetworkHTTP.send(request, timeout: timeout)
            guard reply.status == 200 else { throw HubError.hub("The hub answered with code \(reply.status).") }
            return reply.body
        }
    }

    /// The hub's Apple iCloud sign-in has expired every few hours to a day
    /// since hub version 2026.11 (open bugs home-assistant/core #190817 and
    /// #191705). Owners there report that asking iCloud for an update every
    /// 10 minutes keeps the sign-in alive. Brian chose this on 2026-12-03.
    /// Adds that rule to the hub once; it shows in the hub's Automations as
    /// "Jarvis iCloud keep-alive" and can be turned off or deleted there.
    static let keepAliveId = "jarvis_icloud_keep_alive"

    /// True when the hub's Apple iCloud sign-in has run out and is waiting
    /// for Brian to sign in again, so family locations have stopped updating
    /// (2026-12-12: signed out at 7:50 am and the maps froze all day).
    private(set) var iCloudNeedsSignIn = false

    /// Asks the hub whether iCloud is waiting for a new sign-in: either a
    /// "reauth" flow the hub started after Apple refused it, or an iCloud
    /// connection that failed to start. Left as it was if the hub won't say.
    func checkICloudSignIn() async {
        guard platforms.values.contains("icloud") else { iCloudNeedsSignIn = false; return }
        guard let flows = try? await request(["type": "config_entries/flow/progress"]) else { return }
        let reauthWaiting = (flows.array ?? []).contains {
            $0["handler"]?.string == "icloud" && $0["context"]?["source"]?.string == "reauth"
        }
        var failedToStart = false
        if let entries = try? await request(["type": "config_entries/get", "domain": "icloud"]) {
            failedToStart = (entries.array ?? []).contains { $0["state"]?.string == "setup_error" }
        }
        iCloudNeedsSignIn = reauthWaiting || failedToStart
    }

    private func ensureICloudKeepAlive() async {
        guard platforms.values.contains("icloud") else { return }
        let exists = list("automation").contains { $0["id"]?.string == Self.keepAliveId }
        guard !exists else { return }
        let rule: [String: Any] = [
            "alias": "Jarvis iCloud keep-alive",
            "description": "Added by Jarvis. Refreshes iCloud every 10 minutes so the sign-in doesn't expire (workaround for HA core issue 190817).",
            "triggers": [["trigger": "time_pattern", "minutes": "/10"]],
            "conditions": [],
            "actions": [["action": "icloud.update", "data": [:] as [String: Any]]],
            "mode": "single",
        ]
        _ = try? await restPost("/api/config/automation/config/\(Self.keepAliveId)", body: rule)
    }

    func cameraPicture(_ entityId: String) async -> Data? {
        try? await restGet("/api/camera_proxy/\(entityId)")
    }

    // MARK: Samples

    /// The simulator has no hub: "-JarvisLitterSample YES" fills the Pets card
    /// and page with made-up Litter-Robot readings, only while no hub is set up.
    var showsLitterSample: Bool {
        status == .notSetUp && UserDefaults.standard.bool(forKey: "JarvisLitterSample")
    }

    func loadLitterSample() {
        guard showsLitterSample, platforms["vacuum.litter_robot_4_litter_box"] == nil else { return }
        let now = Date()
        let sleep = Calendar.current.startOfDay(for: now).addingTimeInterval(22 * 3600)
        let readings: [(String, String)] = [
            ("vacuum.litter_robot_4_litter_box", "docked"), ("sensor.litter_robot_4_status_code", "rdy"),
            ("sensor.litter_robot_4_waste_drawer", "21"), ("sensor.litter_robot_4_litter_level", "90"),
            ("sensor.litter_robot_4_pet_weight", "11.4"), ("sensor.litter_robot_4_last_seen", now.ISO8601Format()),
            ("sensor.litter_robot_4_total_cycles", "1284"), ("sensor.litter_robot_4_hopper_status", "enabled"),
            ("sensor.litter_robot_4_sleep_mode_start_time", sleep.ISO8601Format()),
            ("sensor.litter_robot_4_sleep_mode_end_time", sleep.addingTimeInterval(8 * 3600).ISO8601Format()),
            ("binary_sensor.litter_robot_4_power_status", "on"), ("binary_sensor.litter_robot_4_sleeping", "off"),
            ("select.litter_robot_4_clean_cycle_wait_time_minutes", "7"), ("select.litter_robot_4_globe_light", "auto"),
            ("select.litter_robot_4_globe_brightness", "medium"), ("select.litter_robot_4_panel_brightness", "low"),
            ("switch.litter_robot_4_panel_lockout", "off"), ("sensor.sample_cat_visits_today", "2"),
        ]
        for (id, state) in readings {
            entities[id] = HubEntity(entityId: id, state: state)
            platforms[id] = "litterrobot"
        }
    }

    // MARK: Lookups used by the screens

    func list(_ domain: String) -> [HubEntity] {
        entities.values
            .filter { $0.domain == domain }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func list(_ domains: [String]) -> [HubEntity] {
        entities.values
            .filter { domains.contains($0.domain) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Cameras with the doorbell first (the one Jarvis shows by default),
    /// then the rest by name.
    var cameras: [HubEntity] {
        // The vacuum's map is a "camera" on the hub; it's on the vacuum screen instead.
        let all = list("camera").filter { platforms[$0.entityId] != "tapo_rv30" }
        let isDoorbell = { (camera: HubEntity) in
            camera.entityId.localizedCaseInsensitiveContains("doorbell") || camera.name.localizedCaseInsensitiveContains("doorbell")
        }
        let doorbells = all.filter(isDoorbell)
        let front = doorbells.filter { $0.name.localizedCaseInsensitiveContains("front") || $0.entityId.localizedCaseInsensitiveContains("front") }
        let first = front + doorbells.filter { !front.contains($0) }
        return first + all.filter { !isDoorbell($0) }
    }

    /// The camera to show when none has been chosen: the (front) doorbell.
    var doorbellCamera: HubEntity? {
        cameras.first { $0.entityId.localizedCaseInsensitiveContains("doorbell") || $0.name.localizedCaseInsensitiveContains("doorbell") }
    }

    var hasLoaded: Bool { !entities.isEmpty }

    /// The hub switch "Alarm armed" that Google Home automations keep in step
    /// with the AT&T alarm. Status only: Jarvis never changes it.
    var alarmMirror: HubEntity? {
        entities["input_boolean.alarm_armed"]
            ?? list("input_boolean").first { $0.name.localizedCaseInsensitiveCompare("Alarm armed") == .orderedSame }
    }

    /// Everything one connector made, such as every Fi collar entity.
    func list(platform: String, domain: String? = nil) -> [HubEntity] {
        entities.values
            .filter { platforms[$0.entityId] == platform && (domain == nil || $0.domain == domain) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The other entities on the same device, such as a collar's battery sensor.
    func siblings(of entity: HubEntity) -> [HubEntity] {
        guard let device = deviceIds[entity.entityId] else { return [] }
        return entities.values.filter { $0.entityId != entity.entityId && deviceIds[$0.entityId] == device }
    }

    // MARK: Plumbing

    private func send(_ task: HubSocket, _ payload: [String: JSONValue]) async throws {
        let data = try JSONEncoder().encode(JSONValue.object(payload))
        try await task.sendText(String(decoding: data, as: UTF8.self))
    }

    private func receive(_ task: HubSocket) async throws -> JSONValue {
        let data = try await task.receiveData()
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    private func failPending(_ error: Error) {
        subscriptions.removeAll()
        let waiting = pending
        pending.removeAll()
        for continuation in waiting.values { continuation.resume(throwing: error) }
    }

    static func describe(_ error: Error) -> String {
        if let hubError = error as? HubError { return hubError.localizedDescription }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorTimedOut,
                 NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet:
                return "Can't reach the hub."
            default:
                break
            }
        }
        return error.localizedDescription
    }
}
