import SwiftUI

/// Arming is one tap. Disarming always needs the alarm PIN, per Brian's rule.
struct SecurityScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let alarms = hub.list("alarm_control_panel")
        let google = GoogleAlarm.shared
        let mirror = hub.alarmMirror
        if let mirror {
            MirrorAlarmPanel(entity: mirror)
        } else if google.isAvailable && (google.hasStatus || google.link == .needsReconnect) {
            GoogleAlarmPanel()
        }
        if google.isAvailable && !google.sensors.isEmpty {
            GoogleSensorsPanel()
        } else if google.isAvailable && (google.hasStatus || google.link == .needsReconnect) {
            EmptyView()
        } else if mirror != nil {
            EmptyView()
        } else if alarms.isEmpty, google.isAvailable {
            NotConnectedNote(
                title: google.tileHint,
                detail: "Settings → Google Home → Connect Google Home. Sign in with the Google account that has the AT&T alarm, and share the alarm system. Jarvis only shows its status; arming and disarming stay in the AT&T app."
            )
        } else if alarms.isEmpty {
            NotConnectedNote(
                title: "The AT&T Connected Life alarm isn't connected yet",
                detail: "Once the hub can reach it, you'll be able to arm it here with one tap. Disarming will always need your PIN."
            )
        }
        if !(google.isAvailable && google.hasStatus) {
            ForEach(alarms) { alarm in
                AlarmPanel(entity: alarm)
            }
        }
        if !hub.list("camera").isEmpty {
            Text("Cameras")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.heading)
                .padding(.top, 8)
            CamerasScreen()
        }
    }
}

/// The alarm as Google Home reports it (iPhone and iPad). Status only:
/// there are no buttons that arm or disarm.
struct GoogleAlarmPanel: View {
    private var alarm: GoogleAlarm { GoogleAlarm.shared }

    var body: some View {
        Panel(padding: 24) {
            VStack(alignment: .leading, spacing: 16) {
                if alarm.link == .needsReconnect {
                    Label("Reconnect Google Home", systemImage: "exclamationmark.triangle")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Theme.warm)
                    Text("Google Home access was turned off or has expired, so Jarvis can't see the alarm. Open Settings and choose Reconnect Google Home.")
                        .foregroundStyle(Theme.secondary)
                } else {
                    HStack(spacing: 16) {
                        Image(systemName: alarm.symbol)
                            .font(.system(size: 56))
                            .foregroundStyle(alarm.stateColor)
                        VStack(alignment: .leading) {
                            Text(alarm.name ?? "Alarm").font(.headline).foregroundStyle(Theme.secondary)
                            Text(alarm.stateText)
                                .font(.largeTitle.weight(.semibold))
                                .foregroundStyle(alarm.armState == .disarmed ? Theme.text : alarm.stateColor)
                        }
                    }
                    if let updated = alarm.lastUpdated {
                        Text("Updated \(updated.relativeText)").font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
                Text("Arming and disarming happen in the AT&T app.")
                    .font(.callout)
                    .foregroundStyle(Theme.secondary)
            }
        }
    }
}

/// The alarm's armed state from the hub switch "Alarm armed", which Google
/// Home automations keep in step with the AT&T alarm. Status only.
struct MirrorAlarmPanel: View {
    let entity: HubEntity

    var body: some View {
        let armed = entity.state == "on"
        Panel(padding: 24) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    Image(systemName: armed ? "lock.shield.fill" : "shield")
                        .font(.system(size: 56))
                        .foregroundStyle(armed ? Theme.good : Theme.secondary)
                    VStack(alignment: .leading) {
                        Text("AT&T alarm").font(.headline).foregroundStyle(Theme.secondary)
                        Text(entity.isOffline ? "Unknown" : (armed ? "Armed" : "Disarmed"))
                            .font(.largeTitle.weight(.semibold))
                            .foregroundStyle(armed ? Theme.good : Theme.text)
                    }
                    if entity.isOffline { OfflineBadge() }
                }
                if let changed = entity.lastChanged {
                    Text("Since \(changed.relativeText), as reported by Google Home")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
                Text("Arming and disarming happen in the AT&T app.")
                    .font(.callout)
                    .foregroundStyle(Theme.secondary)
            }
        }
    }
}

struct AlarmPanel: View {
    @Environment(HubStore.self) private var hub
    let entity: HubEntity
    @State private var pin = ""

    private var isArmed: Bool { entity.state.hasPrefix("armed") || entity.state == "triggered" || entity.state == "pending" }

    var body: some View {
        Panel(padding: 24) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    Image(systemName: isArmed ? "lock.shield.fill" : "shield")
                        .font(.system(size: 56))
                        .foregroundStyle(isArmed ? Theme.good : Theme.secondary)
                    VStack(alignment: .leading) {
                        Text(entity.name).font(.headline).foregroundStyle(Theme.secondary)
                        Text(AlarmText.state(entity.state)).font(.largeTitle.weight(.semibold)).foregroundStyle(Theme.text)
                    }
                    if entity.isOffline { OfflineBadge() }
                }

                if isArmed {
                    Text("Enter your PIN to disarm").foregroundStyle(Theme.secondary)
                    Text(String(repeating: "●", count: pin.count).padding(toLength: max(pin.count, 4), withPad: "○", startingAt: 0))
                        .font(.title)
                        .foregroundStyle(Theme.text)
                        .accessibilityLabel("\(pin.count) digits entered")
                    Keypad(pin: $pin)
                    Button {
                        let code = pin
                        pin = ""
                        Task { await hub.call("alarm_control_panel", "alarm_disarm", entity: entity.entityId, data: ["code": .string(code)]) }
                    } label: {
                        Text("Disarm")
                            .font(.headline)
                            .frame(maxWidth: 320, minHeight: 50)
                            .background(Theme.alert, in: Capsule())
                            .foregroundStyle(Theme.ground)
                    }
                    .buttonStyle(.plain)
                    .disabled(pin.count < 4)
                } else {
                    HStack(spacing: 12) {
                        armButton("Arm home", service: "alarm_arm_home")
                        armButton("Arm away", service: "alarm_arm_away")
                    }
                }
            }
        }
    }

    private func armButton(_ title: String, service: String) -> some View {
        Button {
            Task { await hub.call("alarm_control_panel", service, entity: entity.entityId) }
        } label: {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .frame(maxWidth: 200, minHeight: 50)
                .background(Theme.accent, in: Capsule())
                .foregroundStyle(Theme.ground)
        }
        .buttonStyle(.plain)
        .disabled(entity.isOffline)
    }
}

struct Keypad: View {
    @Binding var pin: String
    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "", "0", "⌫"]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(84), spacing: 14), count: 3), spacing: 14) {
            ForEach(keys, id: \.self) { key in
                if key.isEmpty {
                    Color.clear.frame(width: 72, height: 72)
                } else {
                    Button {
                        if key == "⌫" {
                            if !pin.isEmpty { pin.removeLast() }
                        } else if pin.count < 8 {
                            pin.append(key)
                        }
                    } label: {
                        Text(key)
                            .font(.title.weight(.medium))
                            .frame(width: 72, height: 72)
                            .background(Theme.raised, in: Circle())
                            .foregroundStyle(Theme.text)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(key == "⌫" ? "Delete" : key)
                }
            }
        }
        .frame(maxWidth: 300)
    }
}

/// Doors, windows and motion from Google Home (iPhone and iPad). Read only.
struct GoogleSensorsPanel: View {
    private var google: GoogleAlarm { GoogleAlarm.shared }

    var body: some View {
        Panel(padding: 24) {
            VStack(alignment: .leading, spacing: 18) {
                section("Doors", google.sensors.filter { $0.kind == .door })
                section("Windows", google.sensors.filter { $0.kind == .window })
                section("Motion", google.sensors.filter { $0.kind == .motion })
                if !google.hasStatus {
                    Text("Google doesn't share the alarm's armed status with Jarvis. Arming and disarming happen in the AT&T app.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ sensors: [GoogleAlarm.Sensor]) -> some View {
        if !sensors.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline).foregroundStyle(Theme.secondary)
                ForEach(sensors) { sensor in
                    HStack {
                        Image(systemName: icon(sensor))
                            .frame(width: 28)
                            .foregroundStyle(sensor.active == true ? Theme.warm : Theme.secondary)
                        Text(sensor.name).foregroundStyle(Theme.text)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(sensor.stateText)
                                .fontWeight(.semibold)
                                .foregroundStyle(sensor.active == true ? Theme.warm : (sensor.active == false ? Theme.good : Theme.secondary))
                            if let since = sensor.since {
                                Text("since \(since.formatted(date: .omitted, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func icon(_ sensor: GoogleAlarm.Sensor) -> String {
        switch sensor.kind {
        case .door: return sensor.active == true ? "door.left.hand.open" : "door.left.hand.closed"
        case .window: return sensor.active == true ? "window.casement" : "window.casement.closed"
        case .motion: return sensor.active == true ? "figure.walk.motion" : "figure.stand"
        }
    }
}
