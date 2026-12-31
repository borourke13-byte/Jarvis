import SwiftUI
import MapKit
import UniformTypeIdentifiers

/// Cars connected to the hub: the Ram through the community Uconnect
/// connector, the Mercedes through the community MercedesME 2020 connector.
/// Each car is one hub device; Jarvis keeps one of its entities as the car
/// and finds the rest as that entity's siblings.
@MainActor
enum Cars {
    /// Connectors that bring in cars.
    static let platforms = ["uconnect", "mbapi2020"]

    static func vehicles(_ hub: HubStore) -> [HubEntity] {
        var result: [HubEntity] = []
        for platform in platforms {
            let all = hub.list(platform: platform)
            let devices = Set(all.compactMap { hub.deviceIds[$0.entityId] })
            for device in devices.sorted() {
                let parts = all.filter { hub.deviceIds[$0.entityId] == device }
                if let anchor = parts.first(where: { $0.domain == "device_tracker" })
                    ?? parts.first(where: { $0.domain == "sensor" && $0.entityId.hasSuffix("_car") })
                    ?? parts.first {
                    result.append(anchor)
                }
            }
        }
        return result
    }

    static func platform(_ hub: HubStore, _ vehicle: HubEntity) -> String {
        hub.platforms[vehicle.entityId] ?? ""
    }

    static func name(_ hub: HubStore, _ vehicle: HubEntity) -> String {
        if platform(hub, vehicle) == "mbapi2020" { return "GLE 450" }
        let name = vehicle.name
        if name.hasSuffix(" Location") { return String(name.dropLast(" Location".count)) }
        return name
    }

    /// A part's own name, without the car name or the VIN the hub puts first.
    static func partName(_ hub: HubStore, _ vehicle: HubEntity, _ part: HubEntity) -> String {
        var words = part.name.split(separator: " ").map(String.init)
        if let first = words.first, first.count == 17, first.allSatisfy({ $0.isLetter || $0.isNumber }) {
            words.removeFirst()
        }
        let text = words.joined(separator: " ")
        let prefix = name(hub, vehicle) + " "
        return text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
    }

    /// The car's entity whose id ends with one of the given words. Each
    /// connector names things its own way, so callers list both.
    static func part(_ hub: HubStore, _ vehicle: HubEntity, _ suffixes: String..., domain: String = "sensor") -> HubEntity? {
        let siblings = [vehicle] + hub.siblings(of: vehicle)
        for suffix in suffixes {
            if let match = siblings.first(where: { $0.domain == domain && $0.entityId.hasSuffix(suffix) }) { return match }
        }
        return nil
    }

    static func reading(_ entity: HubEntity?) -> String? {
        guard let entity, !entity.isOffline, !entity.state.isEmpty else { return nil }
        let unit = entity["unit_of_measurement"]?.string ?? ""
        if entity.state == "unknown" { return nil }
        let value: String
        if entity.entityId.hasSuffix("_starter_battery_state") {
            // MercedesME 2020 codes, from its README.
            switch entity.state {
            case "0": return "OK"
            case "1": return "Partly charged"
            case "2": return "Car not available"
            case "3": return "Remote service off"
            case "4": return "Car no longer available"
            default: return entity.state
            }
        }
        if let number = Double(entity.state) {
            // Whole numbers above 100 (odometer, range), otherwise one decimal
            // only when it isn't .0 (12.6 V, but 36 psi).
            let tenth = (number * 10).rounded() / 10
            if abs(number) >= 100 || tenth.rounded() == tenth {
                value = Int(number.rounded()).formatted(.number.grouping(.automatic))
            } else {
                value = tenth.formatted(.number.precision(.fractionLength(1)))
            }
        } else {
            value = entity.state.capitalized
        }
        if unit.isEmpty { return value }
        return unit == "%" ? "\(value)%" : "\(value) \(unit)"
    }

    /// Warnings the car reports: low fuel or fluids, tires, stolen vehicle.
    /// (The Mercedes window reading's codes aren't documented, so it isn't used.)
    static func warnings(_ hub: HubStore, _ vehicle: HubEntity) -> [String] {
        let siblings = hub.siblings(of: vehicle).filter { $0.domain == "binary_sensor" }
        let result = siblings
            .filter { entity in entity.state == "on" && ["warning", "low_fuel", "stolen"].contains { entity.entityId.contains($0) } }
            .map { partName(hub, vehicle, $0) }
        return result.sorted()
    }

    static func lock(_ hub: HubStore, _ vehicle: HubEntity) -> HubEntity? {
        hub.siblings(of: vehicle).first { $0.domain == "lock" }
    }

    /// Locked or not, from a lock control if the hub has one, otherwise
    /// from the Mercedes lock reading. Codes per the MercedesME 2020 README:
    /// 0 unlocked, 1 locked from inside, 2 locked from outside, 3 partly unlocked.
    static func lockStatus(_ hub: HubStore, _ vehicle: HubEntity) -> (locked: Bool, text: String)? {
        if let lock = lock(hub, vehicle), !lock.isOffline {
            return (lock.state == "locked", lock.state.capitalized)
        }
        guard let sensor = part(hub, vehicle, "_lock"), !sensor.isOffline else { return nil }
        switch sensor.state {
        case "0": return (false, "Unlocked")
        case "1": return (true, "Locked from inside")
        case "2": return (true, "Locked")
        case "3": return (false, "Partly unlocked")
        default: return nil
        }
    }

    /// The lock icon on the Garage tile: what the car reports, or for a car
    /// that doesn't report its locks, the last command Jarvis sent.
    static func lockIndicator(_ hub: HubStore, _ vehicle: HubEntity) -> (locked: Bool, text: String)? {
        if let reported = lockStatus(hub, vehicle) { return reported }
        guard let last = CarLockMemory.last(hub, vehicle) else { return nil }
        return (last.locked, last.locked ? "Locked from Jarvis" : "Unlocked from Jarvis")
    }

    /// The car's location, when the connector reports one.
    static func whereabouts(_ hub: HubStore, _ vehicle: HubEntity) -> String? {
        guard vehicle.domain == "device_tracker" else { return nil }
        return FamilyPlaces.shared.whereabouts(vehicle, name: name(hub, vehicle))
    }

    /// Where the car is on the map, when the hub knows.
    static func coordinate(_ vehicle: HubEntity) -> CLLocationCoordinate2D? {
        guard vehicle.domain == "device_tracker",
              let lat = vehicle["latitude"]?.double, let lon = vehicle["longitude"]?.double else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    static let noLocation = "Location not available yet"

    /// Remote commands the connector offers as buttons (horn, lights, and so
    /// on). Its "Update Data" only makes the hub check again, which it does
    /// every few minutes anyway, so that one is left out.
    static func commands(_ hub: HubStore, _ vehicle: HubEntity) -> [HubEntity] {
        hub.siblings(of: vehicle).filter { $0.domain == "button" && $0.takesCommands && !$0.entityId.hasSuffix("_update_data") }
            .sorted { $0.name < $1.name }
    }

    /// A picture for a remote command's button, from its id.
    static func commandSymbol(_ command: HubEntity) -> String {
        let id = command.entityId
        if id.contains("horn") { return "speaker.wave.2.fill" }
        if id.contains("signal_position") || id.contains("light") { return "headlight.high.beam.fill" }
        if id.contains("picture") { return "camera.fill" }
        if id.contains("preclimate") || id.contains("climate") || id.contains("comfort") { return "fan.fill" }
        if id.contains("alarm") { return "bell.slash.fill" }
        if id.contains("window") || id.contains("ventilat") { return "wind" }
        if id.contains("trunk") || id.contains("tailgate") || id.contains("liftgate") { return "car.side.rear.open.fill" }
        return "car.fill"
    }

    /// The Mercedes' VIN, which MercedesME 2020 puts on every entity it makes
    /// and needs for engine start and stop. Never shown on screen.
    static func mercedesVin(_ hub: HubStore, _ vehicle: HubEntity) -> String? {
        guard platform(hub, vehicle) == "mbapi2020" else { return nil }
        for part in [vehicle] + hub.siblings(of: vehicle) {
            if let vin = part["vin"]?.string, vin.count == 17 { return vin }
        }
        return nil
    }

    /// Whether the Mercedes reports a remote start running: true, false, or
    /// nil when it doesn't say.
    static func mercedesRunning(_ hub: HubStore, _ vehicle: HubEntity) -> Bool? {
        let part = hub.siblings(of: vehicle).first {
            $0.domain == "binary_sensor" && ($0.entityId.contains("remote_start") || $0.entityId.contains("remotestart"))
        }
        guard let part, !part.isOffline else { return nil }
        return part.state == "on"
    }

    /// Remote start, when the connector offers it: the Ram's is a switch
    /// named Engine, on to start and off to stop.
    static func engine(_ hub: HubStore, _ vehicle: HubEntity) -> HubEntity? {
        guard platform(hub, vehicle) == "uconnect" else { return nil }
        return hub.siblings(of: vehicle).first {
            $0.domain == "switch" && $0.entityId.contains("engine") && $0.takesCommands
        }
    }
}

/// The last lock or unlock Jarvis sent to a car that doesn't report its own
/// locks (the Ram). Kept in a hub helper, so every device running Jarvis
/// agrees. It's dropped once the car has been driven, or when a command's
/// result isn't known.
@MainActor
enum CarLockMemory {
    static let id = "input_text.jarvis_ram_doors"

    private static func odometer(_ hub: HubStore, _ vehicle: HubEntity) -> String? {
        guard let entity = Cars.part(hub, vehicle, "odometer"), !entity.isOffline else { return nil }
        return entity.state
    }

    /// Held as "locked|<time>|<odometer>".
    static func last(_ hub: HubStore, _ vehicle: HubEntity) -> (locked: Bool, at: Date)? {
        guard Cars.platform(hub, vehicle) == "uconnect", let state = hub.entities[id]?.state else { return nil }
        let parts = state.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, ["locked", "unlocked"].contains(parts[0]),
              let at = HubDate.parse(parts[1]), parts[2] == odometer(hub, vehicle) else { return nil }
        return (parts[0] == "locked", at)
    }

    /// Pass nil when it isn't known how a command ended.
    static func remember(_ hub: HubStore, _ vehicle: HubEntity, locked: Bool?) async {
        guard Cars.platform(hub, vehicle) == "uconnect" else { return }
        if hub.entities[id] == nil {
            guard locked != nil else { return }
            _ = try? await hub.request([
                "type": "input_text/create",
                "name": "Jarvis Ram doors",
                "icon": "mdi:car-door-lock",
                "min": 0,
                "max": 100,
            ])
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        var value = ""
        if let locked, let miles = odometer(hub, vehicle) {
            value = "\(locked ? "locked" : "unlocked")|\(Date().formatted(.iso8601))|\(miles)"
        }
        _ = try? await hub.request([
            "type": "call_service",
            "domain": "input_text",
            "service": "set_value",
            "target": ["entity_id": .string(id)],
            "service_data": ["value": .string(value)],
        ])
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
            // Cars side by side when the tile is wide, stacked when it's tall;
            // each car gets an equal share of the space.
            let sideBySide = size.width >= 2 && size.width >= size.height
            let share = sideBySide ? size.height : max(1, size.height / vehicles.count)
            let layout = sideBySide
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 14))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            layout {
                ForEach(vehicles) { vehicle in
                    CarCard(vehicle: vehicle, rows: share, wide: !sideBySide && size.width >= 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
    }
}

/// One car on the Garage tile. With more room it adds its photo, mileage,
/// oil, tire pressures and when it last reported.
struct CarCard: View {
    @Environment(HubStore.self) private var hub
    @Environment(\.tileSize) private var size
    let vehicle: HubEntity
    /// Board rows of height this car has.
    let rows: Int
    /// Room to put the photo beside the details.
    var wide = false
    @State private var picture: PlatformImage?

    var body: some View {
        let fuelPart = Cars.part(hub, vehicle, "fuel_remaining", "fuel_level")
        let range = Cars.reading(Cars.part(hub, vehicle, "driving_range", "range_liquid"))
        let warnings = Cars.warnings(hub, vehicle)
        let showPhoto = rows >= 2 && picture != nil
        let layout = wide && showPhoto
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 14))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        layout {
            if showPhoto, let picture {
                photo(picture)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: wide ? 220 : .infinity, maxHeight: .infinity)
                    .frame(minHeight: 70)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(Cars.name(hub, vehicle))
                        .font(.system(size: 16 * min(size.scale, 1.3), weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if let lock = Cars.lockIndicator(hub, vehicle) {
                        Image(systemName: lock.locked ? "lock.fill" : "lock.open.fill")
                            .foregroundStyle(lock.locked ? Theme.good : Theme.warm)
                            .accessibilityLabel(lock.text)
                    }
                }
                gap
                // A one-cell tile shows fuel and range as words, without the bar.
                FuelGauge(part: fuelPart, range: range, showBar: size.isExpanded)
                if size.isExpanded {
                    gap
                    Label(Cars.whereabouts(hub, vehicle) ?? Cars.noLocation, systemImage: "mappin.and.ellipse")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !warnings.isEmpty {
                    gap
                    Label(warnings.joined(separator: ", "), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.alert)
                        .lineLimit(2)
                }
                if rows >= 2 || size.isExpanded {
                    gap
                    let odometer = Cars.reading(Cars.part(hub, vehicle, "odometer"))
                    let oil = Cars.reading(Cars.part(hub, vehicle, "oil_life"))
                    // Side by side when they fit, one under the other when not.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { mileage(odometer, oil) }
                        VStack(alignment: .leading, spacing: 4) { mileage(odometer, oil) }
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                }
                if rows >= 2 {
                    let pressures = [("FL", "front_left_tire_pressure", "tire_pressure_front_left"),
                                     ("FR", "front_right_tire_pressure", "tire_pressure_front_right"),
                                     ("RL", "rear_left_tire_pressure", "tire_pressure_rear_left"),
                                     ("RR", "rear_right_tire_pressure", "tire_pressure_rear_right")]
                        .compactMap { tire in Cars.reading(Cars.part(hub, vehicle, tire.1, tire.2)).map { "\(tire.0) \($0)" } }
                    if !pressures.isEmpty {
                        gap
                        // All four on one line when they fit, else front and rear on two.
                        ViewThatFits(in: .horizontal) {
                            Label(pressures.joined(separator: "  "), systemImage: "circle.circle")
                                .lineLimit(1)
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pressures.prefix(2).joined(separator: "  "))
                                    Text(pressures.dropFirst(2).joined(separator: "  "))
                                }
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            } icon: {
                                Image(systemName: "circle.circle")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                    }
                    if let updated = Cars.part(hub, vehicle, "last_info_update_at", "last_location_update_at"),
                       let date = HubDate.parse(updated.state) {
                        gap
                        Text("Reported \(date.relativeText)")
                            .font(.caption2)
                            .foregroundStyle(Theme.secondary.opacity(0.8))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .task(id: vehicle.entityId) {
            CarPictures.applyRequests(hub, vehicle)
            if let data = CarPictures.load(vehicle.entityId) { picture = PlatformImage(data: data) } else { picture = nil }
        }
    }

    /// Space between lines that grows with the tile, so the lines spread out
    /// evenly instead of bunching at the top.
    private var gap: some View {
        Spacer(minLength: 6).frame(maxHeight: rows >= 2 ? 22 : 10)
    }

    @ViewBuilder
    private func mileage(_ odometer: String?, _ oil: String?) -> some View {
        if let odometer {
            Label(odometer, systemImage: "gauge.with.dots.needle.33percent").lineLimit(1).fixedSize()
        }
        if let oil {
            Label("Oil \(oil)", systemImage: "drop.fill").lineLimit(1).fixedSize()
        }
    }

    private func photo(_ image: PlatformImage) -> Image {
        #if os(macOS)
        Image(nsImage: image)
        #else
        Image(uiImage: image)
        #endif
    }
}

/// Fuel as a bar when the car reports a percentage, with the range beside it.
struct FuelGauge: View {
    let part: HubEntity?
    let range: String?
    var showBar = true

    var body: some View {
        // Every car shows its range the same way (Brian, 2026-12-02): on its
        // own line under the fuel bar, or beside the fuel on a one-cell tile.
        Group {
            if showBar {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) { fuel }
                    if let range {
                        // Same size for every car: wrap rather than shrink.
                        Text("\(range) range")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    fuel
                    if let range { rangeText("· \(range)") }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func rangeText(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Theme.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    @ViewBuilder
    private var fuel: some View {
        let percent = part.flatMap { $0["unit_of_measurement"]?.string == "%" ? Double($0.state) : nil }
        Image(systemName: "fuelpump.fill")
            .font(.caption)
            .foregroundStyle(Theme.secondary)
        if let percent, showBar {
            Capsule().fill(Color.white.opacity(0.1))
                .frame(height: 6)
                .overlay(alignment: .leading) {
                    GeometryReader { bar in
                        Capsule()
                            .fill(percent < 20 ? Theme.alert : Theme.accent)
                            .frame(width: bar.size.width * min(max(percent / 100, 0), 1))
                    }
                }
                .frame(minWidth: 40, maxWidth: 140)
            Text("\(Int(percent.rounded()))%")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.text)
                .fixedSize()
        } else if let percent {
            Text("\(Int(percent.rounded()))%")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.text)
                .fixedSize()
        } else if let fuel = Cars.reading(part) {
            Text(fuel).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
        }
    }
}

struct CarSummary: View {
    @Environment(HubStore.self) private var hub
    let vehicle: HubEntity
    var detailed = false
    var tires = false

    var body: some View {
        let fuel = Cars.reading(Cars.part(hub, vehicle, "fuel_remaining", "fuel_level"))
        let range = Cars.reading(Cars.part(hub, vehicle, "driving_range", "range_liquid"))
        let warnings = Cars.warnings(hub, vehicle)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(Cars.name(hub, vehicle)).font(.headline).foregroundStyle(Theme.text)
                if let lock = Cars.lockIndicator(hub, vehicle) {
                    Image(systemName: lock.locked ? "lock.fill" : "lock.open.fill")
                        .foregroundStyle(lock.locked ? Theme.good : Theme.warm)
                        .accessibilityLabel(lock.text)
                }
            }
            HStack(spacing: 14) {
                if let fuel { Label(fuel, systemImage: "fuelpump.fill") }
                if let range { Label(range, systemImage: "road.lanes") }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.text)
            Label(Cars.whereabouts(hub, vehicle) ?? Cars.noLocation, systemImage: "mappin.and.ellipse")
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
                HStack(spacing: 14) {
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
            if tires {
                let pressures = [("FL", "front_left_tire_pressure", "tire_pressure_front_left"),
                                 ("FR", "front_right_tire_pressure", "tire_pressure_front_right"),
                                 ("RL", "rear_left_tire_pressure", "tire_pressure_rear_left"),
                                 ("RR", "rear_right_tire_pressure", "tire_pressure_rear_right")]
                    .compactMap { tire in Cars.reading(Cars.part(hub, vehicle, tire.1, tire.2)).map { "\(tire.0) \($0)" } }
                if !pressures.isEmpty {
                    Label(pressures.joined(separator: "  "), systemImage: "circle.circle")
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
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
    }
}

struct CarPanel: View {
    @Environment(HubStore.self) private var hub
    let vehicle: HubEntity
    @State private var picture: PlatformImage?
    @State private var choosingPicture = false
    @State private var confirming: HubEntity?
    /// "lock" or "unlock" while the car's 4-digit PIN is being asked for.
    @State private var lockAction: String?
    @State private var carCode = ""
    /// The engine action being confirmed: true to start, false to stop.
    @State private var engineStart: Bool?
    /// What was just sent ("Lock"), until the hub answers. A car can take a
    /// minute to report back.
    @State private var sending: String?
    @State private var outcome: (text: String, failed: Bool)?

    private func reading(_ suffixes: String...) -> String? {
        let siblings = [vehicle] + hub.siblings(of: vehicle)
        for suffix in suffixes {
            if let match = siblings.first(where: { $0.domain == "sensor" && $0.entityId.hasSuffix(suffix) }) {
                return Cars.reading(match)
            }
        }
        return nil
    }

    var body: some View {
        let name = Cars.name(hub, vehicle)
        let health = Cars.part(hub, vehicle, "health_report")
        let lock = Cars.lock(hub, vehicle)
        let lockStatus = Cars.lockStatus(hub, vehicle)
        let commands = Cars.commands(hub, vehicle)
        let engine = Cars.engine(hub, vehicle)
        let mercedesVin = Cars.mercedesVin(hub, vehicle)
        let facts: [(String, String?, String)] = [
            ("Fuel", reading("fuel_remaining", "fuel_level"), "fuelpump.fill"),
            ("Range", reading("driving_range", "range_liquid"), "road.lanes"),
            ("Odometer", reading("odometer"), "gauge.with.dots.needle.33percent"),
            ("Oil life", reading("oil_life"), "drop.fill"),
            ("Battery", reading("12v_battery", "starter_battery_state"), "minus.plus.batteryblock"),
            ("Doors", lockStatus?.text, "lock"),
            ("Service due", health?["daysToService"]?.double.map { "in \(Int($0)) days" }, "wrench.and.screwdriver"),
        ]
        let tires: [(String, String?)] = [
            ("Front left", reading("front_left_tire_pressure", "tire_pressure_front_left")),
            ("Front right", reading("front_right_tire_pressure", "tire_pressure_front_right")),
            ("Rear left", reading("rear_left_tire_pressure", "tire_pressure_rear_left")),
            ("Rear right", reading("rear_right_tire_pressure", "tire_pressure_rear_right")),
        ]
        Panel(padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(name).font(.title2.weight(.semibold)).foregroundStyle(Theme.text)
                        Label(Cars.whereabouts(hub, vehicle) ?? Cars.noLocation, systemImage: "mappin.and.ellipse")
                            .foregroundStyle(Theme.secondary)
                        if let updated = Cars.part(hub, vehicle, "last_info_update_at"),
                           let date = HubDate.parse(updated.state) {
                            Text("Last reported \(date.relativeText)")
                                .font(.caption)
                                .foregroundStyle(Theme.secondary.opacity(0.8))
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        if let picture {
                            pictureView(picture)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 220, maxHeight: 120)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        HStack(spacing: 12) {
                            Button(picture == nil ? "Add a picture…" : "Change picture…") { choosingPicture = true }
                            if picture != nil {
                                Button("Remove picture") {
                                    CarPictures.remove(vehicle.entityId)
                                    picture = nil
                                }
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }

                if let spot = Cars.coordinate(vehicle) {
                    Map(initialPosition: .region(MKCoordinateRegion(center: spot, latitudinalMeters: 1500, longitudinalMeters: 1500))) {
                        Marker(name, systemImage: "car.fill", coordinate: spot)
                            .tint(Theme.accent)
                    }
                    // Re-centers when the car moves.
                    .id("\(spot.latitude),\(spot.longitude)")
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityLabel("Map showing where the \(name) is")
                }

                let warnings = Cars.warnings(hub, vehicle)
                if !warnings.isEmpty {
                    Label(warnings.joined(separator: ", "), systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.alert)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], alignment: .leading, spacing: 12) {
                    ForEach(facts.filter { $0.1 != nil }, id: \.0) { fact in
                        factView(fact.0, fact.1, fact.2)
                    }
                }

                if tires.contains(where: { $0.1 != nil }) {
                    SectionTitle(text: "Tires")
                    HStack(spacing: 12) {
                        ForEach(tires, id: \.0) { tire in
                            factView(tire.0, tire.1, "circle.circle")
                        }
                    }
                }

                if let lock {
                    // The button matching the car's current state is lit and
                    // says so: green "Locked", or amber "Unlocked".
                    // A car that doesn't report its locks shows the last
                    // command Jarvis sent, and says that's what it is.
                    let reported = Cars.lockStatus(hub, vehicle)?.locked
                    let remembered = reported == nil ? CarLockMemory.last(hub, vehicle) : nil
                    let current = reported ?? remembered?.locked
                    HStack(spacing: 12) {
                        lockButton(current == true ? "Locked" : "Lock", "lock.fill", lit: current == true, tint: Theme.good) { press("lock", lock) }
                        lockButton(current == false ? "Unlocked" : "Unlock", "lock.open.fill", lit: current == false, tint: Theme.warm) { press("unlock", lock) }
                    }
                    .disabled(!lock.takesCommands || sending != nil)
                    .opacity(lock.takesCommands && sending == nil ? 1 : 0.5)
                    .sheet(isPresented: Binding(get: { lockAction == "lock" || lockAction == "unlock" }, set: { if !$0 { lockAction = nil; carCode = "" } })) {
                        carCodeSheet(lock)
                    }
                    if let remembered {
                        Text("\(remembered.locked ? "Locked" : "Unlocked") from Jarvis \(remembered.at.relativeText). The \(name) doesn't report its locks, so Jarvis can't see the key fob or doors being used.")
                            .font(.caption)
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if engine == nil, mercedesVin != nil {
                    // MercedesME 2020 starts the engine with an action keyed
                    // by VIN. The car or account may refuse it; the hub's
                    // answer is shown below the buttons.
                    let running = Cars.mercedesRunning(hub, vehicle)
                    HStack(spacing: 12) {
                        if running != true {
                            lockButton("Start engine", "power", lit: false, tint: Theme.good) { engineStart = true }
                        }
                        if running != false {
                            lockButton("Stop engine", "stop.fill", lit: false, tint: Theme.warm) { engineStart = false }
                        }
                    }
                    .disabled(sending != nil)
                    .opacity(sending == nil ? 1 : 0.5)
                }
                if engine != nil {
                    // The car may not report whether it's running, so both
                    // are offered unless it does.
                    let running = engine.flatMap { $0.isOffline ? nil : $0.state == "on" }
                    HStack(spacing: 12) {
                        if running != true {
                            lockButton("Start engine", "power", lit: false, tint: Theme.good) { engineStart = true }
                        }
                        if running != false {
                            lockButton("Stop engine", "stop.fill", lit: false, tint: Theme.warm) { engineStart = false }
                        }
                    }
                    .disabled(sending != nil)
                    .opacity(sending == nil ? 1 : 0.5)
                }
                if !commands.isEmpty {
                    // The same pills as Lock and Start engine (Brian,
                    // 2026-12-31), on as many rows as they need.
                    PillRows(spacing: 12) {
                        ForEach(commands) { command in
                            lockButton(Cars.partName(hub, vehicle, command), Cars.commandSymbol(command), lit: false, tint: Theme.accent) {
                                confirming = command
                            }
                        }
                    }
                    .disabled(sending != nil)
                    .opacity(sending == nil ? 1 : 0.5)
                }
                if let sending {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("\(sending) sent. Waiting for the \(name) to answer, which can take a minute…")
                    }
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
                } else if let outcome {
                    Text(outcome.text)
                        .font(.footnote)
                        .foregroundStyle(outcome.failed ? Theme.alert : Theme.good)
                        .textSelection(.enabled)
                }
                if lock == nil && engine == nil && mercedesVin == nil && commands.isEmpty {
                    Text("Lock, unlock and other remote controls aren't offered by the hub for this car yet, so this is view only.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
            }
        }
        .confirmationDialog(confirming.map { "Send \"\(Cars.partName(hub, vehicle, $0))\" to the \(name)?" } ?? "",
                            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible) {
            Button("Send") {
                if let command = confirming {
                    send(Cars.partName(hub, vehicle, command), "button", "press", command)
                }
                confirming = nil
            }
            Button("Cancel", role: .cancel) { confirming = nil }
        }
        .confirmationDialog(engineStart == false ? "Stop the \(name)'s engine?" : "Start the \(name)'s engine?",
                            isPresented: Binding(get: { engineStart != nil }, set: { if !$0 { engineStart = nil } }),
                            titleVisibility: .visible) {
            Button(engineStart == false ? "Stop engine" : "Start engine") {
                if let engine, let start = engineStart {
                    send(start ? "Start" : "Stop", "switch", start ? "turn_on" : "turn_off", engine)
                } else if let vin = Cars.mercedesVin(hub, vehicle), let start = engineStart {
                    mercedesEngine(start: start, vin: vin)
                }
                engineStart = nil
            }
            Button("Cancel", role: .cancel) { engineStart = nil }
        } message: {
            if engineStart != false { Text("Never start it in a closed garage: the exhaust is deadly.") }
        }
        .sheet(isPresented: Binding(get: { lockAction == "start" }, set: { if !$0 { lockAction = nil; carCode = "" } })) {
            carCodeSheet(nil)
        }
        .task(id: vehicle.entityId) { await loadPicture() }
        .fileImporter(isPresented: $choosingPicture, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let allowed = url.startAccessingSecurityScopedResource()
            defer { if allowed { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url), let image = PlatformImage(data: data) {
                CarPictures.save(data, for: vehicle.entityId)
                picture = image
            }
        }
    }

    private func factView(_ title: String, _ value: String?, _ symbol: String) -> some View {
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

    /// The picture chosen on this device, or else the hub's image of the car.
    private func loadPicture() async {
        CarPictures.applyRequests(hub, vehicle)
        if CarPictures.isHidden(vehicle.entityId) { picture = nil; return }
        if let data = CarPictures.load(vehicle.entityId), let image = PlatformImage(data: data) {
            picture = image
            return
        }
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

/// Buttons side by side, each at its own width, going on to the next row
/// when one doesn't fit.
struct PillRows: Layout {
    var spacing: CGFloat = 12

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> (spots: [CGRect], size: CGSize) {
        var spots: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            spots.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (spots, CGSize(width: widest, height: y + rowHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, in: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, spot) in zip(subviews, arrange(subviews, in: bounds.width).spots) {
            subview.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(spot.size))
        }
    }
}

/// Pictures of the cars chosen on this device, kept in Application Support.
enum CarPictures {
    private static var folder: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let url = base.appendingPathComponent("Jarvis/CarPictures", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func save(_ data: Data, for id: String) {
        guard let folder else { return }
        try? data.write(to: folder.appendingPathComponent(id), options: .atomic)
        UserDefaults.standard.removeObject(forKey: hiddenKey(id))
    }

    /// Deletes this device's picture and stops the hub's own image of the
    /// car from showing in its place.
    static func remove(_ id: String) {
        if let folder { try? FileManager.default.removeItem(at: folder.appendingPathComponent(id)) }
        UserDefaults.standard.set(true, forKey: hiddenKey(id))
    }

    static func isHidden(_ id: String) -> Bool {
        UserDefaults.standard.bool(forKey: hiddenKey(id))
    }

    private static func hiddenKey(_ id: String) -> String { "jarvis.carPicture.hidden.\(id)" }

    /// Brian asked (2026-12-29) for the Ram's picture to go on every device.
    /// Done once per device, so a picture added later stays.
    @MainActor
    static func applyRequests(_ hub: HubStore, _ vehicle: HubEntity) {
        let key = "jarvis.carPicture.ramRemoved.v1"
        guard Cars.platform(hub, vehicle) == "uconnect", !UserDefaults.standard.bool(forKey: key) else { return }
        remove(vehicle.entityId)
        UserDefaults.standard.set(true, forKey: key)
    }

    static func load(_ id: String) -> Data? {
        guard let folder else { return nil }
        return try? Data(contentsOf: folder.appendingPathComponent(id))
    }
}


extension CarPanel {
    /// The hub only takes a lock or unlock for this car with its 4-digit
    /// Mercedes PIN when no PIN is saved in the hub's MercedesME settings
    /// (the lock then reports a code_format). Jarvis asks for it each time
    /// and never stores it.
    fileprivate func needsCode(_ lock: HubEntity) -> Bool {
        if let format = lock["code_format"]?.string, !format.isEmpty { return true }
        return false
    }

    @ViewBuilder
    fileprivate func lockButton(_ title: String, _ symbol: String, lit: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        // Drawn by hand so it stays lit even when the Mac window is in the
        // background (macOS greys out prominent buttons in inactive windows).
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.body.weight(lit ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .foregroundStyle(lit ? Theme.ground : Theme.text)
                .background(Capsule().fill(lit ? tint : Theme.raised))
                .overlay(Capsule().strokeBorder(lit ? Color.clear : Theme.secondary.opacity(0.4), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Sends a command and says on the car's own panel how it went.
    fileprivate func send(_ title: String, _ domain: String, _ service: String, _ entity: HubEntity, data: [String: JSONValue] = [:]) {
        guard sending == nil else { return }
        sending = title
        outcome = nil
        Task {
            let problem = await hub.call(domain, service, entity: entity.entityId, data: data)
            if domain == "lock", Cars.lockStatus(hub, vehicle) == nil {
                await CarLockMemory.remember(hub, vehicle, locked: problem == nil ? service == "lock" : nil)
            }
            sending = nil
            let time = Date().formatted(date: .omitted, time: .shortened)
            if let problem {
                outcome = ("\(title) didn't work (\(time)): \(problem)", true)
            } else {
                outcome = ("\(title) went through at \(time).", false)
            }
        }
    }

    /// Starts or stops the Mercedes through MercedesME 2020. Start needs the
    /// car's Mercedes PIN: the hub uses the one saved in its settings, and
    /// when there is none Jarvis asks for it (never stored) and tries again.
    fileprivate func mercedesEngine(start: Bool, vin: String, pin: String? = nil) {
        guard sending == nil else { return }
        let title = start ? "Start" : "Stop"
        sending = title
        outcome = nil
        Task {
            var data: [String: JSONValue] = ["vin": .string(vin)]
            if let pin { data["pin"] = .string(pin) }
            let problem = await hub.call("mbapi2020", start ? "engine_start" : "engine_stop", entity: nil, data: data)
            sending = nil
            let time = Date().formatted(date: .omitted, time: .shortened)
            if let problem {
                if start, pin == nil, problem.localizedCaseInsensitiveContains("pin") {
                    carCode = ""
                    lockAction = "start"
                    return
                }
                // The VIN is never shown.
                let masked = problem.replacingOccurrences(of: vin, with: "the car")
                outcome = ("\(title) didn't work (\(time)): \(masked)", true)
            } else {
                outcome = ("\(title) went through at \(time). The car can take a minute to answer.", false)
            }
        }
    }

    fileprivate func press(_ action: String, _ lock: HubEntity) {
        if needsCode(lock) {
            carCode = ""
            lockAction = action
        } else {
            send(action.capitalized, "lock", action, lock)
        }
    }

    @ViewBuilder
    fileprivate func carCodeSheet(_ lock: HubEntity?) -> some View {
        VStack(spacing: 22) {
            Text(lockAction == "start" ? "Start the engine" : lockAction == "unlock" ? "Unlock the car" : "Lock the car")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Theme.text)
            Text("Enter the car's 4-digit Mercedes PIN.")
                .foregroundStyle(Theme.secondary)
            HStack(spacing: 14) {
                ForEach(0..<4, id: \.self) { index in
                    Circle()
                        .fill(index < carCode.count ? Theme.accent : Color.clear)
                        .overlay(Circle().stroke(Theme.secondary, lineWidth: 1.5))
                        .frame(width: 16, height: 16)
                }
            }
            Keypad(pin: Binding(get: { carCode }, set: { carCode = String($0.prefix(4)) }))
            HStack(spacing: 14) {
                Button("Cancel") { lockAction = nil; carCode = "" }
                    .buttonStyle(.bordered)
                Button(lockAction == "start" ? "Start" : lockAction == "unlock" ? "Unlock" : "Lock") {
                    let action = lockAction ?? "lock"
                    let code = carCode
                    lockAction = nil
                    carCode = ""
                    if action == "start" {
                        if let vin = Cars.mercedesVin(hub, vehicle) { mercedesEngine(start: true, vin: vin, pin: code) }
                    } else if let lock {
                        send(action.capitalized, "lock", action, lock, data: ["code": .string(code)])
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(carCode.count != 4)
            }
        }
        .padding(28)
        .presentationBackground(Theme.ground)
    }
}
