import SwiftUI
import CryptoKit

/// The sprinkler winter lock. While it's on, Jarvis won't start any zone.
/// The on/off setting and a scrambled copy of the PIN live in the hub as two
/// helpers, so every device running Jarvis agrees.
@MainActor
enum WinterLock {
    static let flagId = "input_boolean.jarvis_sprinklers_winterized"
    static let pinId = "input_text.jarvis_sprinkler_pin"

    /// Missing or unknown counts as winterized: the safe side.
    static func isOn(_ hub: HubStore) -> Bool {
        hub.entities[flagId]?.state != "off"
    }

    /// The hub holds "<length>:<scrambled PIN>", or just the scrambled PIN
    /// if it was saved before the length was kept.
    private static func stored(_ hub: HubStore) -> (length: Int?, hash: String)? {
        guard let state = hub.entities[pinId]?.state else { return nil }
        if state.count == 64 { return (nil, state) }
        let parts = state.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[1].count == 64, let length = Int(parts[0]),
              (4...8).contains(length) else { return nil }
        return (length, parts[1])
    }

    static func hasPin(_ hub: HubStore) -> Bool {
        stored(hub) != nil
    }

    /// How many digits the PIN has, when the hub knows.
    static func pinLength(_ hub: HubStore) -> Int? {
        stored(hub)?.length
    }

    static func matches(_ hub: HubStore, pin: String) -> Bool {
        stored(hub)?.hash == scramble(pin)
    }

    static func scramble(_ pin: String) -> String {
        SHA256.hash(data: Data("jarvis-sprinkler-lock:\(pin)".utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    /// Creates the two helpers in the hub the first time, starting winterized.
    static func setUpIfNeeded(_ hub: HubStore) async {
        guard hub.status == .connected, hub.hasLoaded else { return }
        if hub.entities[flagId] == nil {
            _ = try? await hub.request([
                "type": "input_boolean/create",
                "name": "Jarvis sprinklers winterized",
                "icon": "mdi:snowflake",
                "initial": true,
            ])
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await hub.call("input_boolean", "turn_on", entity: flagId)
        }
        if hub.entities[pinId] == nil {
            _ = try? await hub.request([
                "type": "input_text/create",
                "name": "Jarvis sprinkler PIN",
                "icon": "mdi:lock",
                "min": 0,
                "max": 100,
                "mode": "password",
            ])
        }
    }

    static func setPin(_ hub: HubStore, pin: String) async {
        await hub.call("input_text", "set_value", entity: pinId, data: ["value": .string("\(pin.count):\(scramble(pin))")])
    }

    static func turnOff(_ hub: HubStore) async {
        await hub.call("input_boolean", "turn_off", entity: flagId)
    }

    static func turnOn(_ hub: HubStore) async {
        await hub.call("input_boolean", "turn_on", entity: flagId)
    }
}

/// The panel at the top of the Sprinklers screen.
struct WinterPanel: View {
    @Environment(HubStore.self) private var hub
    @State private var showingPin = false

    var body: some View {
        let locked = WinterLock.isOn(hub)
        Panel(padding: 20) {
            // The button sits under the words, so the words get the full
            // width on a phone instead of a narrow column.
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: locked ? "snowflake" : "sun.max")
                    .font(.system(size: 34))
                    .foregroundStyle(locked ? Theme.accent : Theme.warm)
                VStack(alignment: .leading, spacing: 8) {
                    Text(locked ? "Winterized" : "In service")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text(locked
                         ? "Zones can't be started from Jarvis. Taking it out of winter mode needs your PIN."
                         : "Zones can be started from Jarvis. Each start asks you to confirm.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if locked {
                        Button("Take out of winter mode") { showingPin = true }
                            .buttonStyle(.bordered)
                    } else {
                        Button("Winterize") { Task { await WinterLock.turnOn(hub) } }
                            .buttonStyle(.bordered)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .task(id: hub.hasLoaded) { await WinterLock.setUpIfNeeded(hub) }
        .sheet(isPresented: $showingPin) {
            WinterPinSheet(done: { showingPin = false })
                .presentationBackground(Theme.ground)
                .environment(hub)
                .preferredColorScheme(.dark)
        }
    }
}

/// Asks for the PIN, or has Brian choose one the first time.
struct WinterPinSheet: View {
    @Environment(HubStore.self) private var hub
    let done: () -> Void

    @State private var pin = ""
    @State private var firstEntry: String?
    @State private var message: String?

    private var choosing: Bool { !WinterLock.hasPin(hub) }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "snowflake")
                .font(.system(size: 36))
                .foregroundStyle(Theme.accent)
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.warm)
                    .multilineTextAlignment(.center)
            }
            Text(dots)
                .font(.title)
                .foregroundStyle(Theme.text)
                .accessibilityLabel("\(pin.count) digits entered")
            Keypad(pin: $pin)
                .onChange(of: pin) { _, new in
                    if let length = knownLength, new.count > length { pin = String(new.prefix(length)) }
                }
            HStack(spacing: 12) {
                Button("Cancel", action: done)
                    .buttonStyle(.bordered)
                Button(choosing ? "Next" : "Unlock", action: submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(pin.count < 4)
            }
        }
        .padding(28)
        .frame(minWidth: 300, maxWidth: 420)
        .background(DuskBackdrop())
    }

    /// The PIN's length, once the hub knows it. Not used while choosing a new PIN.
    private var knownLength: Int? { choosing ? nil : WinterLock.pinLength(hub) }

    /// One filled dot per digit typed, plus an empty dot for each digit still
    /// to go when the PIN's length is known.
    private var dots: String {
        let filled = String(repeating: "●", count: pin.count)
        if let length = knownLength {
            return filled + String(repeating: "○", count: max(0, length - pin.count))
        }
        return pin.isEmpty ? "–" : filled
    }

    private var title: String {
        if choosing {
            return firstEntry == nil ? "Choose a PIN for the winter lock (4 to 8 digits)" : "Enter the same PIN again"
        }
        return "Enter your PIN to take the sprinklers out of winter mode"
    }

    private func submit() {
        let entered = pin
        pin = ""
        if choosing {
            if let first = firstEntry {
                guard first == entered else {
                    firstEntry = nil
                    message = "Those didn't match. Start again."
                    return
                }
                Task {
                    await WinterLock.setPin(hub, pin: entered)
                    message = "PIN saved. Enter it once more to unlock."
                    firstEntry = nil
                }
            } else {
                firstEntry = entered
                message = nil
            }
        } else if WinterLock.matches(hub, pin: entered) {
            Task {
                if WinterLock.pinLength(hub) == nil {
                    // Saved before the length was kept: keep it now, same PIN.
                    await WinterLock.setPin(hub, pin: entered)
                }
                await WinterLock.turnOff(hub)
                done()
            }
        } else {
            message = "That PIN isn't right."
        }
    }
}
