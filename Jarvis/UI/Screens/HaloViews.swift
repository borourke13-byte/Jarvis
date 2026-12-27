import SwiftUI
import MapKit

/// Benji's Halo collar, as in the approved mockups (canvas page "Pets: Halo
/// collar", Brian 2026-12-27). Readings only, plus the call-home button,
/// which plays the Recall whistle only when Brian has turned it on in the
/// hub's Halo connector. Jarvis never turns that option on, never sends
/// static or other corrections, and never changes fences.
@MainActor
enum Halo {
    static func present(_ hub: HubStore) -> Bool { !Pets.halo(hub).isEmpty }

    static func tracker(_ hub: HubStore) -> HubEntity? {
        hub.entities.values.first { ($0.domain == "device_tracker") && (hub.platforms[$0.entityId] ?? "").contains("halo") }
    }

    static func coordinate(_ hub: HubStore) -> CLLocationCoordinate2D? {
        guard let tracker = tracker(hub), let lat = tracker["latitude"]?.double, let lon = tracker["longitude"]?.double else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    /// When the collar last reported (its telemetry time, else the tracker's).
    static func reported(_ hub: HubStore) -> Date? {
        if let telemetry = Pets.halo(hub, "sensor", "_last_telemetry"), let date = HubDate.parse(telemetry.state) { return date }
        return tracker(hub)?.lastUpdated
    }

    static func ago(_ date: Date?) -> String? {
        guard let date else { return nil }
        let minutes = max(0, Int(Date().timeIntervalSince(date) / 60))
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        return "\(minutes / 60) h \(minutes % 60) min ago"
    }

    static func breached(_ hub: HubStore) -> Bool { Pets.haloOn(hub, "_fence_breach") }

    static func breachTime(_ hub: HubStore) -> Date? {
        Pets.halo(hub, "binary_sensor", "_fence_breach")?.lastChanged
    }

    /// The fence he's in, or the last one Jarvis saw him in (for "left the … fence").
    static var lastFence: String?
    static func fence(_ hub: HubStore) -> String? {
        guard let fence = Pets.halo(hub, "sensor", "_current_fence")?.state,
              !["none", "unknown", "unavailable", ""].contains(fence.lowercased()) else { return nil }
        lastFence = fence
        return fence
    }

    /// "My Fence" stays "My Fence"; "Yard" becomes "Yard fence".
    static func fenceWords(_ name: String) -> String {
        name.lowercased().hasSuffix("fence") ? name : "\(name) fence"
    }

    static func leftText(_ hub: HubStore, name: String) -> String {
        let fence = lastFence.map { "the \(fenceWords($0))" } ?? "the fence"
        return "\(name) left \(fence)"
    }

    /// The Recall whistle button, which exists only once Brian turns it on.
    static func whistle(_ hub: HubStore) -> HubEntity? {
        hub.entities.values.first { entity in
            entity.domain == "button" && (hub.platforms[entity.entityId] ?? "").contains("halo")
                && (entity.entityId.contains("whistle") || entity.entityId.contains("recall"))
                // A button that was never pressed reads "unknown", so only "unavailable" hides it.
                && entity.state != "unavailable"
        }
    }

    /// The connector's whistle status, e.g. "Ready to try" when a press should go through.
    static func whistleStatus(_ hub: HubStore) -> String? {
        guard let sensor = hub.entities.values.first(where: { entity in
            entity.domain == "sensor" && (hub.platforms[entity.entityId] ?? "").contains("halo")
                && entity.entityId.hasSuffix("_recall_whistle_status")
        }), !sensor.isOffline else { return nil }
        return sensor.state
    }

    static func whistleReady(_ status: String?) -> Bool {
        guard let status else { return true }
        return status.lowercased().hasPrefix("ready")
    }

    // MARK: Fence outlines (sensor.halo_fence_outlines, read-only GeoJSON)

    struct Zone: Identifiable {
        let id: Int
        let name: String
        let type: String
        let ring: [CLLocationCoordinate2D]
        var color: Color {
            switch type {
            case "danger": return Theme.alert
            case "warning": return Theme.warm
            default: return Theme.good
            }
        }
    }

    static func outlines(_ hub: HubStore) -> HubEntity? {
        hub.entities["sensor.halo_fence_outlines"]
            ?? hub.entities.values.first { $0.entityId.hasSuffix("_fence_outlines") && (hub.platforms[$0.entityId] ?? "").contains("halo") }
    }

    static func zones(from geojson: JSONValue?) -> [Zone] {
        guard let features = geojson?["features"]?.array else { return [] }
        var zones: [Zone] = []
        for (index, feature) in features.enumerated() {
            let properties = feature["properties"]
            if properties?["enabled"]?.bool == false { continue }
            guard feature["geometry"]?["type"]?.string == "Polygon",
                  let outer = feature["geometry"]?["coordinates"]?.array?.first?.array else { continue }
            let ring = outer.compactMap { point -> CLLocationCoordinate2D? in
                guard let pair = point.array, pair.count >= 2, let lon = pair[0].double, let lat = pair[1].double else { return nil }
                return CLLocationCoordinate2D(latitude: lat, longitude: lon)
            }
            guard ring.count >= 3 else { continue }
            zones.append(Zone(id: index, name: properties?["name"]?.string ?? "Fence",
                              type: properties?["zone_type"]?.string ?? "safe", ring: ring))
        }
        return zones
    }
}

/// The Halo map: Benji's Halo location and, once turned on in the hub, the
/// fence outlines (read only).
struct HaloMap: View {
    @Environment(HubStore.self) private var hub
    @State private var zones: [Halo.Zone] = []
    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        let spot = Halo.coordinate(hub)
        let breached = Halo.breached(hub)
        ZStack(alignment: .bottomLeading) {
            Map(position: $camera, interactionModes: [.pan, .zoom]) {
                ForEach(zones) { zone in
                    MapPolygon(coordinates: zone.ring)
                        .foregroundStyle(zone.color.opacity(0.12))
                        .stroke(zone.color, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                }
                if let spot {
                    Annotation("Benji", coordinate: spot) {
                        Image(systemName: "pawprint.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color(hex: 0x0B1016))
                            .frame(width: 32, height: 32)
                            .background(Color(hex: 0xF2C14E), in: Circle())
                            .overlay(Circle().stroke(Color(hex: 0x0F151C), lineWidth: 2))
                            .shadow(color: breached ? Theme.alert : Theme.good, radius: 8)
                    }
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            if spot != nil {
                Label("Halo collar location · \(Halo.ago(Halo.reported(hub)) ?? "time unknown")", systemImage: "clock")
                    .font(.caption2)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color(hex: 0x0F151C).opacity(0.85), in: Capsule())
                    .foregroundStyle(Theme.secondary)
                    .padding(8)
            } else {
                Text("Halo hasn't sent a location yet")
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                    .padding(8)
            }
        }
        .overlay(alignment: .topTrailing) {
            if !zones.isEmpty {
                Text("Fence outlines: read only")
                    .font(.caption2)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color(hex: 0x0F151C).opacity(0.85), in: Capsule())
                    .foregroundStyle(Theme.secondary)
                    .padding(8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .task(id: Halo.outlines(hub)?.lastUpdated) { await loadZones() }
        .onAppear { if let spot { camera = .region(MKCoordinateRegion(center: spot, latitudinalMeters: 180, longitudinalMeters: 180)) } }
    }

    private func loadZones() async {
        guard let outlines = Halo.outlines(hub) else { zones = []; return }
        if outlines["geojson_truncated"]?.bool == true, let link = outlines["geojson_url"]?.string,
           let parts = URLComponents(string: link),
           let data = try? await hub.restGet(parts.path, query: parts.queryItems ?? []),
           let json = try? JSONDecoder().decode(JSONValue.self, from: data) {
            zones = Halo.zones(from: json)
        } else {
            zones = Halo.zones(from: outlines["geojson"])
        }
    }
}

/// "Call Benji home": the Recall whistle through the hub, with the mockup's
/// states. Turned off until the whistle button exists on the hub.
struct CallHomeButton: View {
    @Environment(HubStore.self) private var hub
    var compact = false
    @State private var phase: Phase = .ready
    @State private var sentAt: Date?
    @State private var refusal: String?
    @State private var confirming = false

    enum Phase { case ready, sending, sent, refused }

    var body: some View {
        let whistle = Halo.whistle(hub)
        VStack(alignment: .leading, spacing: 6) {
            if whistle == nil {
                row(title: "Call home is turned off",
                    detail: compact ? nil : "The Recall whistle isn't turned on in the hub's Halo connector.",
                    tint: Color.white.opacity(0.05), enabled: false) {}
            } else {
                switch phase {
                case .ready:
                    row(title: "Call Benji home", detail: compact ? nil : "Plays the Recall whistle on the collar",
                        tint: Theme.accent.opacity(0.22), enabled: true) { confirming = true }
                case .sending:
                    row(title: "Sending to Halo…", detail: compact ? nil : "Asking Halo to play the whistle",
                        tint: Theme.accent.opacity(0.14), enabled: false) {}
                case .sent:
                    row(title: "Sent to Halo",
                        detail: "Halo took the request at \((sentAt ?? Date()).formatted(date: .omitted, time: .shortened)). It doesn't confirm the collar played it.",
                        tint: Theme.good.opacity(0.14), enabled: false) {}
                    if !compact { note("You can press again in 60 seconds.") }
                case .refused:
                    row(title: "Halo refused the whistle", detail: refusal ?? "Try again shortly.",
                        tint: Theme.alert.opacity(0.16), enabled: true) { confirming = true }
                    if !compact { note("Halo refuses when the location is out of date, during a walk, and for 60 seconds after a press.") }
                }
            }
            if whistle != nil, let status = Halo.whistleStatus(hub), phase == .ready || phase == .refused {
                Label("Halo says: \(status.lowercased() == "ready" ? "Ready to try" : Pets.words(status))", systemImage: Halo.whistleReady(status) ? "checkmark.circle" : "clock")
                    .font(.caption)
                    .foregroundStyle(Halo.whistleReady(status) ? Theme.good : Theme.warm)
            }
            if !compact {
                note("Whistle sound only. Jarvis never sends static or other corrections, and never changes fences.")
            }
        }
        .confirmationDialog("Play the Recall whistle on Benji's collar?", isPresented: $confirming, titleVisibility: .visible) {
            if let whistle {
                Button("Call Benji home") { press(whistle) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Sound only. Halo may refuse if the location is out of date or he's on a walk.")
        }
    }

    private func press(_ whistle: HubEntity) {
        confirming = false
        phase = .sending
        Task {
            do {
                try await hub.callChecked("button", "press", entity: whistle.entityId)
                sentAt = Date()
                phase = .sent
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if phase == .sent { phase = .ready }
            } catch {
                refusal = HubStore.describe(error)
                phase = .refused
            }
        }
    }

    private func row(title: String, detail: String?, tint: Color, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "megaphone.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.08), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.bold))
                    if let detail { Text(detail).font(.caption).foregroundStyle(Theme.heading) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, compact ? 6 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .foregroundStyle(enabled ? Theme.text : Theme.secondary)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func note(_ text: String) -> some View {
        Label(text, systemImage: "info.circle")
            .font(.caption2)
            .foregroundStyle(Theme.secondary)
    }
}

/// The board pop-up when Benji leaves a fence, until dismissed.
struct HaloBreachBanner: View {
    @Environment(HubStore.self) private var hub
    @AppStorage("haloDismissedBreach") private var dismissed: Double = 0

    var body: some View {
        if Halo.breached(hub) {
            let pet = FamilyList.pets(hub).first.map { FamilyList.petName($0) } ?? "Benji"
            let at = Halo.breachTime(hub)
            if (at?.timeIntervalSince1970 ?? 1) != dismissed {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").font(.title3).foregroundStyle(Theme.alert)
                    Text("\(Halo.leftText(hub, name: pet))\(Halo.ago(at).map { " · \($0)" } ?? "")")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Spacer(minLength: 8)
                    Button("Dismiss") { dismissed = at?.timeIntervalSince1970 ?? 1 }
                        .buttonStyle(.plain)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(Theme.text)
                }
                .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
                .frame(minHeight: 52)
                .background(Color(hex: 0x2A1A1A), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.alert, lineWidth: 1))
            }
        }
    }
}
