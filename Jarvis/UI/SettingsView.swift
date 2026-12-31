import SwiftUI

struct SettingsView: View {
    @Environment(HubStore.self) private var hub
    @State private var address = ""
    @State private var awayAddress = ""
    @State private var token = ""
    @AppStorage("keepScreenOn") private var keepScreenOn = false
    @AppStorage("greetingName") private var greetingName = ""
    @AppStorage("speakGreeting") private var speakGreeting = true
    @AppStorage("sayNameAs") private var sayNameAs = ""
    @AppStorage(HomeStyle.opensInKey) private var opensIn = HomeStyle.standard

    var body: some View {
        Form {
            ConnectionsSection()

            Section {
                TextField("Hub address", text: $address)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                TextField("Away address, such as https://….ui.nabu.casa", text: $awayAddress)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                SecureField(hub.settings.hasToken ? "Access token saved. Paste a new one to replace it." : "Paste the access token here", text: $token)
                Button("Save and connect") {
                    hub.settings.address = address
                    hub.settings.awayAddress = awayAddress
                    hub.settings.useAway = false
                    if !token.isEmpty { hub.settings.saveToken(token) }
                    token = ""
                    hub.connect()
                }
                .disabled(address.isEmpty || (token.isEmpty && !hub.settings.hasToken))
            } header: {
                Text("Home hub")
            } footer: {
                Text("To make an access token: open the hub in Safari, click your name at the bottom left, open the Security tab, and under Long-lived access tokens choose Create token. Name it Jarvis, copy it, and paste it above. The token is kept in this device's Keychain and never leaves it.\n\nThe away address lets Jarvis reach the hub when you're not on the home Wi-Fi. Jarvis switches between the two on its own. If Home Assistant Cloud's Remote access is on, Jarvis fills it in by itself the next time it connects at home.")
            }

            Section {
                TextField("Your first name", text: $greetingName)
                TextField("If your name is said wrong, spell it how it sounds", text: $sayNameAs)
                Toggle("Say the greeting when Jarvis opens", isOn: $speakGreeting)
                Button("Hear it now") {
                    JarvisVoice.shared.say(Greeting.spoken(hub: hub, chosenName: greetingName, sayNameAs: sayNameAs))
                }
            } header: {
                Text("Greeting")
            } footer: {
                Text("The name Jarvis greets you by on this device. Left blank, a Mac uses the first name on its user account, and an iPhone or iPad uses the first word of the name on your hub account\(hub.userName.map { " (\"\($0)\")" } ?? ""). The voice is a stand-in, the best British voice on this device, until Jarvis's own voice is made.")
            }

            if !FamilyList.people(hub).isEmpty {
                Section {
                    ForEach(FamilyList.people(hub)) { person in
                        FamilyHomeField(name: FamilyList.personName(person))
                    }
                } header: {
                    Text("Family homes")
                } footer: {
                    Text("For family who live somewhere other than this house. Anyone whose iPhone is at that address is shown there by the name you give it, such as \u{201C}Gi's Home\u{201D}. Press Return to save.")
                }
            }

            Section {
                Picker("Open Jarvis in", selection: $opensIn) {
                    Text("House view").tag(HomeStyle.house)
                    Text("Cards view").tag(HomeStyle.cards)
                }
            } footer: {
                Text("The switch at the top of the home screen changes the view until Jarvis is opened again.")
            }

            Section("Connection") {
                LabeledContent("Status", value: statusText)
                if hub.status == .connected {
                    LabeledContent("Using", value: hub.connectedAway ? "Away address" : "Home address")
                }
                if let heard = hub.lastHeardFrom {
                    LabeledContent("Last heard from the hub", value: heard.relativeText)
                }
                LabeledContent("Devices reported", value: "\(hub.entities.count)")
                if !hub.attempts.isEmpty {
                    DisclosureGroup("Connection details") {
                        ForEach(hub.attempts) { attempt in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(attempt.away ? "Away" : "Home") address · \(attempt.result)")
                                Text("\(attempt.at.formatted(date: .omitted, time: .standard)) · \(String(format: "%.1f", attempt.seconds)) s\(attempt.network.isEmpty ? "" : " · \(attempt.network)")\(attempt.transport.map { " · \($0)" } ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondary)
                                if let detail = attempt.detail {
                                    Text(detail)
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondary)
                                }
                            }
                        }
                    }
                }
                if hub.settings.hasToken {
                    Button("Forget the access token", role: .destructive) {
                        hub.settings.forgetToken()
                        hub.connect()
                    }
                }
            }

            #if os(iOS)
            GoogleHomeSection()

            Section {
                Toggle("Keep the screen on", isOn: $keepScreenOn)
            } footer: {
                Text("For a docked iPad: the board stays on instead of locking.")
            }
            #endif

            Section("About") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(DuskBackdrop())
        .navigationTitle("Settings")
        .onAppear {
            address = hub.settings.address
            awayAddress = hub.settings.awayAddress
        }
    }

    private var statusText: String {
        switch hub.status {
        case .notSetUp: return "Not set up"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .failed(let reason): return reason
        }
    }
}

struct FamilyHomeField: View {
    let name: String
    @State private var address = ""
    @State private var awayAddress = ""
    @State private var label = ""

    var body: some View {
        TextField("\(name)'s home address, if not here", text: $address)
            .onAppear { address = FamilyPlaces.shared.homeAddresses[name] ?? "" }
            .onSubmit { FamilyPlaces.shared.setHome(address, for: name) }
            .onDisappear {
                if address != (FamilyPlaces.shared.homeAddresses[name] ?? "") {
                    FamilyPlaces.shared.setHome(address, for: name)
                }
            }
        if !address.isEmpty {
            TextField("What to call it, such as \(name)'s home", text: $label)
                .onAppear { label = FamilyPlaces.shared.homeNames[name] ?? "" }
                .onSubmit { FamilyPlaces.shared.setHomeName(label, for: name) }
                .onDisappear {
                    if label != (FamilyPlaces.shared.homeNames[name] ?? "") {
                        FamilyPlaces.shared.setHomeName(label, for: name)
                    }
                }
        }
    }
}

#if os(iOS)
/// Connects Jarvis to Google Home so it can show the AT&T alarm's status.
/// Read only: Jarvis never arms or disarms through Google.
struct GoogleHomeSection: View {
    private var alarm: GoogleAlarm { GoogleAlarm.shared }

    var body: some View {
        Section {
            LabeledContent("Status", value: alarm.statusText)
            if let updated = alarm.lastUpdated, alarm.hasStatus {
                LabeledContent("Last update", value: updated.relativeText)
            }
            switch alarm.link {
            case .unavailable:
                EmptyView()
            case .notConnected:
                Button("Connect Google Home") { Task { await alarm.connect() } }
            case .connecting:
                Button("Connecting…") {}.disabled(true)
            case .connected:
                Button("Choose shared devices") { Task { await alarm.chooseDevices() } }
                Button("Reconnect") { Task { await alarm.reconnect() } }
            case .needsReconnect:
                Button("Reconnect Google Home") { Task { await alarm.reconnect() } }
            }
        } header: {
            Text("Google Home")
        } footer: {
            Text("Lets Jarvis show whether the AT&T Connected Life alarm is armed. Google asks you to sign in and choose what to share; share the alarm system. Jarvis only reads its status. Arming and disarming stay in the AT&T app.")
        }

        if alarm.link == .connected {
            Section {
                if alarm.sharedDevices.isEmpty {
                    Text("None").foregroundStyle(.secondary)
                }
                ForEach(alarm.sharedDevices) { device in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(device.name)
                        Text(device.types.isEmpty ? "No recognised type" : device.types.joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(device.traits.isEmpty ? "No recognised traits" : device.traits.joined(separator: ", "))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .textSelection(.enabled)
                }
            } header: {
                Text("Devices Google shares with Jarvis")
            } footer: {
                Text(alarm.foundBy.map { "Alarm found: \($0)." } ?? "If the alarm isn't listed, tap Choose shared devices above and include it.")
            }
        }
    }
}
#endif
