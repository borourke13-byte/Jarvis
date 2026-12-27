import SwiftUI

struct MediaScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let players = MediaText.players(hub)
        if players.isEmpty {
            WaitingNote(empty: "No TVs or speakers found in the hub.")
        }
        ForEach(players) { player in
            PlayerPanel(entity: player)
        }
        NotConnectedNote(
            title: "Fire TV sticks aren't connected yet",
            detail: "They'll appear here once each stick is hooked up to the hub."
        )
    }
}

struct PlayerPanel: View {
    @Environment(HubStore.self) private var hub
    let entity: HubEntity
    @State private var volume: Double = 0
    @State private var dragging = false

    private var isOn: Bool { MediaText.isActive(entity) }
    /// Speakers like the Sonos have no power; their controls always show.
    private var showControls: Bool { isOn || (!MediaText.canPower(entity) && !entity.isOffline) }

    private var subtitle: String {
        if entity.isOffline { return "Off or unreachable" }
        if MediaText.canPower(entity) { return isOn ? MediaText.nowPlaying(entity) : "Off" }
        let title = entity["media_title"]?.string.map { " · " + MediaText.nowPlaying(entity) } ?? ""
        switch entity.state {
        case "playing": return "Playing" + title
        case "paused": return "Paused" + title
        default: return "Idle"
        }
    }

    var body: some View {
        Panel(padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .font(.title2)
                        .foregroundStyle(isOn ? Theme.accent : Theme.secondary)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(MediaText.name(entity, hub)).font(.headline).foregroundStyle(Theme.text)
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if MediaText.canPower(entity) {
                        RoundButton(symbol: "power", label: isOn ? "Turn off" : "Turn on", size: 44, tint: isOn ? Theme.accent.opacity(0.35) : Theme.raised) {
                            Task { await hub.call("media_player", isOn ? "turn_off" : "turn_on", entity: entity.entityId) }
                        }
                    }
                }

                if showControls {
                    HStack(spacing: 12) {
                        RoundButton(symbol: "backward.fill", label: "Previous", size: 44) {
                            Task { await hub.call("media_player", "media_previous_track", entity: entity.entityId) }
                        }
                        RoundButton(symbol: entity.state == "playing" ? "pause.fill" : "play.fill",
                                    label: entity.state == "playing" ? "Pause" : "Play", size: 52, tint: Theme.accent.opacity(0.35)) {
                            Task { await hub.call("media_player", "media_play_pause", entity: entity.entityId) }
                        }
                        RoundButton(symbol: "forward.fill", label: "Next", size: 44) {
                            Task { await hub.call("media_player", "media_next_track", entity: entity.entityId) }
                        }
                        Spacer()
                        let muted = entity["is_volume_muted"]?.bool ?? false
                        RoundButton(symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill", label: muted ? "Unmute" : "Mute", size: 44) {
                            Task { await hub.call("media_player", "volume_mute", entity: entity.entityId, data: ["is_volume_muted": .bool(!muted)]) }
                        }
                    }

                    if entity["volume_level"] != nil {
                        HStack {
                            Image(systemName: "speaker.fill").foregroundStyle(Theme.secondary)
                            Slider(value: $volume, in: 0...1, onEditingChanged: { editing in
                                dragging = editing
                                if !editing {
                                    Task { await hub.call("media_player", "volume_set", entity: entity.entityId, data: ["volume_level": .double(volume)]) }
                                }
                            })
                            .accessibilityLabel("\(MediaText.name(entity, hub)) volume")
                            Image(systemName: "speaker.wave.3.fill").foregroundStyle(Theme.secondary)
                        }
                    }

                    let sources = entity["source_list"]?.stringArray ?? []
                    if !sources.isEmpty {
                        Menu {
                            ForEach(sources, id: \.self) { source in
                                Button(source) {
                                    Task { await hub.call("media_player", "select_source", entity: entity.entityId, data: ["source": .string(source)]) }
                                }
                            }
                        } label: {
                            Label(entity["source"]?.string ?? "Choose input", systemImage: "rectangle.on.rectangle")
                                .padding(.horizontal, 14)
                                .frame(height: 44)
                                .background(Theme.raised, in: Capsule())
                                .foregroundStyle(Theme.text)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .onAppear(perform: syncVolume)
        .onChange(of: entity) { _, _ in syncVolume() }
    }

    private var icon: String {
        if MediaText.isSpeaker(entity, hub) {
            return "hifispeaker.fill"
        }
        return "tv"
    }

    private func syncVolume() {
        guard !dragging, let level = entity["volume_level"]?.double else { return }
        volume = level
    }
}
