import AppIntents
import Foundation

/// "Ask Jarvis" for Shortcuts and voice apps such as Flow: sends the words to
/// the hub's assistant (Claude when it's set up) and hands back its reply.
/// Runs without opening Jarvis, on its own short connection to the hub.
///
/// Safety (Brian's rule: nothing disarms, unlocks or opens by voice alone):
/// before every request it reads which devices the hub lets its assistant
/// reach, and refuses while any risky one is among them: locks, garage and
/// other covers, the alarm and its "Alarm armed" helper, valves, the cars'
/// controls, the sprinkler winter lock and the Halo whistle. Hiding those
/// from the assistant is done in the hub. Reading the list needs an admin
/// hub user, so on a phone signed in as a regular user this stays off.
struct AskJarvisIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Jarvis"
    static let description = IntentDescription("Ask Jarvis to do something in the house or answer a question. Jarvis replies in words.")
    static let openAppWhenRun = false

    @Parameter(title: "Request", requestValueDialog: "What would you like Jarvis to do?")
    var request: String

    static var parameterSummary: some ParameterSummary {
        Summary("Ask Jarvis \(\.$request)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let reply = await VoiceBridge.ask(request)
        return .result(value: reply, dialog: IntentDialog(stringLiteral: reply))
    }
}

struct JarvisShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskJarvisIntent(),
                    phrases: ["Ask \(.applicationName)", "Tell \(.applicationName)"],
                    shortTitle: "Ask Jarvis",
                    systemImageName: "waveform")
    }
}

/// One short WebSocket session per request.
enum VoiceBridge {
    private static let conversationKey = "voiceBridge.conversationId"
    private static let conversationAtKey = "voiceBridge.conversationAt"
    /// How long a follow-up ("The basement one") still belongs to the last request.
    private static let followUpWindow: TimeInterval = 4 * 60

    static func ask(_ text: String) async -> String {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return "I didn't hear a request." }
        let settings = HubSettings()
        guard let token = settings.token else {
            return "Jarvis isn't signed in to the hub on this device yet. Open Jarvis and finish setting it up."
        }
        let session: Session
        do {
            session = try await Session.open(settings: settings, token: token)
        } catch let problem as Problem {
            return problem.text
        } catch {
            return "Jarvis couldn't reach the hub."
        }
        defer { session.close() }

        do {
            // Which devices can the assistant reach, and is any of them risky?
            let registry = try await session.request(["type": "config/entity_registry/list"])
            var platforms: [String: String] = [:]
            var names: [String: String] = [:]
            for entry in registry.array ?? [] {
                guard let id = entry["entity_id"]?.string else { continue }
                platforms[id] = entry["platform"]?.string ?? ""
                names[id] = entry["name"]?.string ?? entry["original_name"]?.string
            }
            let exposure: JSONValue
            do {
                exposure = try await session.request(["type": "homeassistant/expose_entity/list"])
            } catch {
                return "Jarvis can't check which devices voice can reach from this phone's hub sign-in, so voice control stays off here."
            }
            let exposed = (exposure["exposed_entities"]?.object ?? [:])
                .filter { $0.value["conversation"]?.bool == true }
                .map(\.key)
            let risky = exposed.filter { isRisky($0, platform: platforms[$0] ?? "") }.sorted()
            if !risky.isEmpty {
                let list = risky.prefix(6).map { names[$0] ?? $0 }.joined(separator: ", ")
                let more = risky.count > 6 ? " and \(risky.count - 6) more" : ""
                return "Voice control is off for safety: the hub lets its assistant reach \(list)\(more). Hide those from Assist in the hub's voice assistant settings, then try again."
            }

            // Ask, keeping the conversation for a follow-up answer.
            var payload: [String: JSONValue] = ["type": "conversation/process", "text": .string(words)]
            if let agent = platforms.first(where: { $0.key.hasPrefix("conversation.") && $0.value == "anthropic" })?.key {
                payload["agent_id"] = .string(agent)
            }
            let defaults = UserDefaults.standard
            if let last = defaults.string(forKey: conversationKey),
               Date().timeIntervalSince1970 - defaults.double(forKey: conversationAtKey) < followUpWindow {
                payload["conversation_id"] = .string(last)
            }
            let result = try await session.request(payload)
            if let id = result["conversation_id"]?.string {
                defaults.set(id, forKey: conversationKey)
                defaults.set(Date().timeIntervalSince1970, forKey: conversationAtKey)
            }
            let speech = result["response"]?["speech"]?["plain"]?["speech"]?.string ?? "Done."
            let (reply, options) = await MainActor.run { HubStore.splitOptions(speech) }
            guard !options.isEmpty else { return reply }
            // Buttons don't show in a voice app, so the choices are read out.
            let choices = options.count == 1 ? options[0]
                : options.dropLast().joined(separator: ", ") + " or " + (options.last ?? "")
            return "\(reply) \(choices)?"
        } catch let problem as Problem {
            return problem.text
        } catch {
            return "The hub didn't answer that request."
        }
    }

    /// Devices voice must never reach. Readings (sensors) are fine.
    static func isRisky(_ id: String, platform: String) -> Bool {
        let domain = String(id.prefix { $0 != "." })
        if ["lock", "cover", "alarm_control_panel", "valve", "siren"].contains(domain) { return true }
        if ["input_boolean.alarm_armed", "input_boolean.jarvis_sprinklers_winterized",
            "input_text.jarvis_sprinkler_pin", "input_text.jarvis_ram_doors"].contains(id) { return true }
        let readOnly = ["sensor", "binary_sensor", "device_tracker", "image", "event", "calendar", "weather"]
        let guarded = ["mbapi2020", "uconnect", "rainbird", "halo_collar", "myq", "tryfi", "litterrobot"]
        if guarded.contains(platform) && !readOnly.contains(domain) { return true }
        // The stove: nothing that could set or start the oven by voice. Its lamp is fine.
        if platform == Stove.platform && !readOnly.contains(domain) && !["switch", "light"].contains(domain) { return true }
        if !readOnly.contains(domain),
           ["whistle", "recall", "engine", "remote_start", "horn", "lost_mode"].contains(where: { id.contains($0) }) { return true }
        return false
    }

    struct Problem: Error { let text: String }

    /// A bare Home Assistant WebSocket connection: sign in, send, read replies.
    final class Session: @unchecked Sendable {
        private let task: URLSessionWebSocketTask
        private var nextId = 1

        private init(task: URLSessionWebSocketTask) { self.task = task }

        /// Tries the address Jarvis used last, then the other one.
        static func open(settings: HubSettings, token: String) async throws -> Session {
            var home = settings
            home.useAway = false
            var away = settings
            away.useAway = true
            var tries: [(URL, TimeInterval)] = []
            if let url = home.webSocketURL { tries.append((url, 5)) }
            if settings.hasAwayAddress, let url = away.webSocketURL { tries.append((url, 15)) }
            if settings.useAway { tries.reverse() }
            var lastProblem: Error = Problem(text: "Jarvis couldn't reach the hub at home or away.")
            for (url, wait) in tries {
                do {
                    return try await connect(url, token: token, wait: wait)
                } catch let problem as Problem where problem.text.contains("access token") {
                    throw problem
                } catch {
                    lastProblem = error
                }
            }
            throw lastProblem
        }

        private static func connect(_ url: URL, token: String, wait: TimeInterval) async throws -> Session {
            let task = URLSession.shared.webSocketTask(with: url)
            task.resume()
            let session = Session(task: task)
            do {
                try await withTimeout(wait) {
                    _ = try await session.receive() // auth_required
                    try await session.send(["type": "auth", "access_token": .string(token)])
                    let answer = try await session.receive()
                    if answer["type"]?.string == "auth_invalid" {
                        throw Problem(text: "The hub didn't accept Jarvis's access token. Open Jarvis Settings and sign in again.")
                    }
                    guard answer["type"]?.string == "auth_ok" else { throw Problem(text: "The hub refused the sign-in.") }
                }
            } catch {
                session.close()
                throw error
            }
            return session
        }

        func request(_ payload: [String: JSONValue]) async throws -> JSONValue {
            let id = nextId
            nextId += 1
            var message = payload
            message["id"] = .int(id)
            try await send(message)
            return try await withTimeout(25) {
                while true {
                    let reply = try await self.receive()
                    guard reply["id"]?.int == id, reply["type"]?.string == "result" else { continue }
                    if reply["success"]?.bool == true { return reply["result"] ?? .null }
                    throw Problem(text: reply["error"]?["message"]?.string ?? "The hub refused the request.")
                }
            }
        }

        func close() { task.cancel(with: .normalClosure, reason: nil) }

        private func send(_ message: [String: JSONValue]) async throws {
            let data = try JSONEncoder().encode(JSONValue.object(message))
            try await task.send(.string(String(decoding: data, as: UTF8.self)))
        }

        private func receive() async throws -> JSONValue {
            let message = try await task.receive()
            let data: Data
            switch message {
            case .string(let text): data = Data(text.utf8)
            case .data(let bytes): data = bytes
            @unknown default: data = Data()
            }
            return try JSONDecoder().decode(JSONValue.self, from: data)
        }

        private static func withTimeout<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
            try await withThrowingTaskGroup(of: T.self) { group in
                group.addTask { try await work() }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                    throw Problem(text: "The hub took too long to answer.")
                }
                let value = try await group.next()!
                group.cancelAll()
                return value
            }
        }

        private func withTimeout<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
            try await Self.withTimeout(seconds, work)
        }
    }
}
