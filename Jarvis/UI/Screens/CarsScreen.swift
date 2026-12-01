import SwiftUI

/// Cars connected to the hub. The Ram comes through the community Uconnect
/// connector; its entities share one hub device, found from its location tracker.
@MainActor
enum Cars {
    /// Connectors that bring in cars.
    static let platforms = ["uconnect"]

    static func vehicles(_ hub: HubStore) -> [HubEntity] {
        platforms.flatMap { hub.list(platform: $0, domain: "device_tracker") }
    }

    /// "Ram 1500 Location" reads as "Ram 1500".
    static func name(_ vehicle: HubEntity) -> String {
        let name = vehicle.name
        if name.hasSuffix(" Location") { return String(name.dropLast(" Location".count)) }
        return name
    }

    /// The vehicle's entity whose id ends with the given words, such as "oil_life".
    static func part(_ hub: HubStore, _ vehicle: HubEntity, _ suffix: String, domain: String = "sensor") -> HubEntity? {
        hub.siblings(of: vehicle).first { $0.domain == domain && $0.entityId.hasSuffix(suffix) }
    }

    static func reading(_ entity: HubEntity?) -> String? {
        guard let entity, !entity.isOffline else { return nil }
        let unit = entity["unit_of_measurement"]?.string ?? ""
        let value: String
        if let number = Double(entity.state) {
            value = number.rounded() == number ? String(Int(number)) : String(format: "%.1f", number)
        } else {
            value = entity.state
        }
        if unit.isEmpty { return value }
        return unit == "%" ? "\(value)%" : "\(value) \(unit)"
    }

    /// Warnings the truck reports: low fuel, tires, stolen-vehicle status.
    static func warnings(_ hub: HubStore, _ vehicle: HubEntity) -> [String] {
        hub.siblings(of: vehicle)
            .filter { $0.domain == "binary_sensor" && $0.state == "on" }
            .map { $0.name.replacingOccurrences(of: name(vehicle) + " ", with: "") }
            .sorted()
    }

    static func lock(_ hub: HubStore, _ vehicle: HubEntity) -> HubEntity? {
        hub.siblings(of: vehicle).first { $0.domain == "lock" }
    }

    /// Remote commands the connector offers as buttons (horn, lights, and so on).
    static func commands(_ hub: HubStore, _ vehicle: HubEntity) -> [HubEntity] {
        hub.siblings(of: vehicle).filter { $0.domain == "button" && !$0.isOffline }
            .sorted { $0.name < $1.name }
    }
}

struct CarsTile: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size

    var body: some View {
        let vehicles = Cars.vehicles(hub)
        if vehicles.isEmpty {
            QuietTile(text: hub.hasLoaded ? "No cars connected yet" : "Waiting for the hub")
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(vehicles.prefix(size.height >= 2 ? 2 : 1)) { vehicle in
                    CarSummary(vehicle: vehicle, detailed: size.isExpanded)
                }
            }
        }
    }
}

struct CarSummary: View {
    @Environment(HubStore.self) private var hub
    let vehicle: HubEntity
    var detailed = false

    var body: some View {
        let fuel = Cars.reading(Cars.part(hub, vehicle, "fuel_remaining"))
        let range = Cars.reading(Cars.part(hub, vehicle, "driving_range"))
        let warnings = Cars.warnings(hub, vehicle)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(Cars.name(vehicle)).font(.headline).foregroundStyle(Theme.text)
                if let lock = Cars.lock(hub, vehicle) {
                    Image(systemName: lock.state == "locked" ? "lock.fill" : "lock.open.fill")
                        .foregroundStyle(lock.state == "locked" ? Theme.good : Theme.warm)
                }
            }
            HStack(spacing: 16) {
                if let fuel { Label(fuel, systemImage: "fuelpump.fill") }
                if let range { Label(range, systemImage: "road.lanes") }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.text)
            Text(FamilyPlaces.shared.whereabouts(vehicle, name: Cars.name(vehicle)))
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
            if !warnings.isEmpty {
                Label(warnings.joined(separator: ", "), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.alert)
                    .lineLimit(2)
            }
            if detailed {
                HStack(spacing: 16) {
                    if let odometer = Cars.reading(Cars.part(hub, vehicle, "odometer")) {
                        Label(odometer, systemImage: "gauge.with.dots.needle.33percent")
                    }
                    if let oil = Cars.reading(Cars.part(hub, vehicle, "oil_life")) {
                        Label("Oil \(oil)", systemImage: "drop.fill")
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.secondary)
            }
        }
    }
}

struct CarsScreen: View {
    @Environment(HubStore.self) private var hub

    var body: some View {
        let vehicles = Cars.vehicles(hub)
        if vehicles.isEmpty {
            NotConnectedNote(
                title: "No cars connected yet",
                detail: "The Ram and the Mercedes appear here once they're connected to the hub."
            )
        }
        ForEach(vehicles) { vehicle in
            CarPanel(vehicle: vehicle)
        }
        if !vehicles.isEmpty {
            NotConnectedNote(
                title: "The Mercedes isn't connected yet",
                detail: "It can be added once Mercedes me connect is active."
            )
        }
    }
}

struct CarPanel: View {
    @Environment(HubStore.self) private var hub
    let vehicle: HubEntity
    @State private var picture: PlatformImage?
    @State private var confirming: HubEntity?

    var body: some View {
        let parts = { (suffix: String) in Cars.reading(Cars.part(hub, vehicle, suffix)) }
        let health = Cars.part(hub, vehicle, "health_report")
        let lock = Cars.lock(hub, vehicle)
        let commands = Cars.commands(hub, vehicle)
        Panel(padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Cars.name(vehicle)).font(.title2.weight(.semibold)).foregroundStyle(Theme.text)
                        Text(FamilyPlaces.shared.whereabouts(vehicle, name: Cars.name(vehicle)))
                            .foregroundStyle(Theme.secondary)
                        if let updated = Cars.part(hub, vehicle, "last_info_update_at"),
                           let date = HubDate.parse(updated.state) {
                            Text("Truck last reported \(date.relativeText)")
                                .font(.caption)
                                .foregroundStyle(Theme.secondary.opacity(0.8))
                        }
                    }
                    Spacer()
                    if let picture {
                        pictureView(picture)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 220, maxHeight: 120)
                    }
                }

                let warnings = Cars.warnings(hub, vehicle)
                if !warnings.isEmpty {
                    Label(warnings.joined(separator: ", "), systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.alert)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], alignment: .leading, spacing: 12) {
                    fact("Fuel", parts("fuel_remaining"), "fuelpump.fill")
                    fact("Range", parts("driving_range"), "road.lanes")
                    fact("Odometer", parts("odometer"), "gauge.with.dots.needle.33percent")
                    fact("Oil life", parts("oil_life"), "drop.fill")
                    fact("12-volt battery", parts("12v_battery"), "minus.plus.batteryblock")
                    if let health, let days = health["daysToService"]?.double {
                        fact("Service due", "in \(Int(days)) days", "wrench.and.screwdriver")
                    }
                }

                SectionTitle(text: "Tires")
                HStack(spacing: 12) {
                    fact("Front left", parts("front_left_tire_pressure"), "circle.circle")
                    fact("Front right", parts("front_right_tire_pressure"), "circle.circle")
                    fact("Rear left", parts("rear_left_tire_pressure"), "circle.circle")
                    fact("Rear right", parts("rear_right_tire_pressure"), "circle.circle")
                }

                if let lock {
                    HStack(spacing: 12) {
                        Button {
                            Task { await hub.call("lock", "lock", entity: lock.entityId) }
                        } label: { Label("Lock", systemImage: "lock.fill") }
                        Button {
                            Task { await hub.call("lock", "unlock", entity: lock.entityId) }
                        } label: { Label("Unlock", systemImage: "lock.open.fill") }
                        Text(lock.state.capitalized).foregroundStyle(Theme.secondary)
                    }
                    .buttonStyle(.bordered)
                    .disabled(lock.isOffline)
                }
                if !commands.isEmpty {
                    HStack(spacing: 12) {
                        ForEach(commands) { command in
                            Button(command.name.replacingOccurrences(of: Cars.name(vehicle) + " ", with: "")) {
                                confirming = command
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                if lock == nil && commands.isEmpty {
                    Text("Lock, unlock and other remote controls aren't offered by the hub for this truck yet, so this is view only.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
            }
        }
        .confirmationDialog(confirming.map { "Send \"\($0.name)\" to the truck?" } ?? "",
                            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible) {
            Button("Send") {
                if let command = confirming {
                    Task { await hub.call("button", "press", entity: command.entityId) }
                }
                confirming = nil
            }
            Button("Cancel", role: .cancel) { confirming = nil }
        }
        .task(id: vehicle.entityId) { await loadPicture() }
    }

    private func fact(_ title: String, _ value: String?, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(Theme.secondary)
            Text(value ?? "–")
                .font(.headline)
                .foregroundStyle(Theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The truck's picture from the hub's image entity.
    private func loadPicture() async {
        guard let image = hub.siblings(of: vehicle).first(where: { $0.domain == "image" && $0.entityId.hasSuffix("_image") }),
              let link = image["entity_picture"]?.string,
              let parts = URLComponents(string: link) else { return }
        if let data = try? await hub.restGet(parts.path, query: parts.queryItems ?? []) {
            picture = PlatformImage(data: data)
        }
    }

    private func pictureView(_ image: PlatformImage) -> Image {
        #if os(macOS)
        return Image(nsImage: image)
        #else
        return Image(uiImage: image)
        #endif
    }
}
