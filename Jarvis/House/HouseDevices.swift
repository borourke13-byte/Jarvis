import SwiftUI

/// Ties the devices Brian placed on the plan to the hub's devices, and says
/// what each one is doing. A device the hub doesn't list says so.
@MainActor
enum House {
    /// The hub's own ids, read from the hub's device list on 2026-12-28.
    private static let ids: [String: String] = [
        "kitchen1": "switch.kitchen_kitchen_plug_1",
        "kitchen2": "switch.kitchen_kitchen_cabinet_2",
        "kitchen3": "switch.kitchen_kitchen_plug_3",
        "lrplug1": "switch.living_room_living_room_plug_1",
        "tree": "switch.living_room_christmas_tree_plug",
        "lrtv": "media_player.living_room_tv_living_room",
        "sonos": "media_player.living_room_living_room",
        "btv1": "media_player.basenment_tv_basement_living_room",
        "btv2": "media_player.basenment_tv_basement_rec_area",
        "fire": "media_player.bedroom_fire_tv_192_168_4_57",
        "bell": "camera.front_door_front_door_doorbell",
        "camin": "camera.living_room_living_room_camera",
        "camout": "camera.backyard_backyard_camera",
        "keypad": "camera.garage_garage_keypad_camera",
        "printer": printerId,
        "brsensor": "sensor.bedroom_bedroom_temperature",
        "fibase": "sensor.kitchen_fb36c346104",
    ]

    private static let printerId = "sensor.office_hp_envy_inspire_7900_series"

    /// How full each ink cartridge is, for the printer's panel.
    static func ink(_ hub: HubStore) -> [(name: String, level: String)] {
        [("Black ink", "_black_cartridge"), ("Color ink", "_tri_color_cartridge")].compactMap { name, ending in
            guard let entity = hub.entities[printerId + ending], !entity.isOffline, let level = Double(entity.state) else { return nil }
            return (name, "\(Int(level.rounded()))%")
        }
    }

    static func entity(_ hub: HubStore, _ device: HousePlan.Device) -> HubEntity? {
        if let id = ids[device.id] { return hub.entities[id] }
        if isPatioLight(device) { return patioSwitch(hub, byDoor: device.id == "patiolamp") }
        switch device.k {
        case .thermo: return hub.list("climate").first
        case .garage: return Garage.doors(hub).first
        case .vac: return Vacuum.device(hub)
        case .litter: return Pets.litterRobot(hub)
        case .sprinkler: return Sprinklers.zones(hub).first
        case .car:
            let platform = device.id == "gle" ? "mbapi2020" : "uconnect"
            return Cars.vehicles(hub).first { Cars.platform(hub, $0) == platform }
        default: return nil
        }
    }

    /// The string lights, and the carriage light by the patio doors.
    static func isPatioLight(_ device: HousePlan.Device) -> Bool { device.id.hasPrefix("patio") }

    /// Brian adds these two after the house was drawn (2027-01-02), so they go
    /// by name: "Patio Lights" and "Patio Door Light". The shortest name wins,
    /// since a switch can bring extras such as "Patio Lights LED".
    private static func patioSwitch(_ hub: HubStore, byDoor: Bool) -> HubEntity? {
        (hub.list("switch") + hub.list("light")).filter {
            let name = $0.name.lowercased()
            return name.contains("patio") && name.contains("light") && name.contains("door") == byDoor
        }
        .min { ($0.name.count, $0.entityId) < ($1.name.count, $1.entityId) }
    }

    static func isKitchenLight(_ device: HousePlan.Device) -> Bool { device.id.hasPrefix("kitchen") }

    static func isOn(_ hub: HubStore, _ device: HousePlan.Device) -> Bool {
        #if DEBUG
        // For checking the lighting in the simulator, which has no hub:
        // launched with "-JarvisHouseSample YES", a few lights look on.
        if hub.status == .notSetUp, UserDefaults.standard.bool(forKey: "JarvisHouseSample") {
            return ["kitchen1", "kitchen2", "kitchen3", "tree", "lrtv", "patio", "patiolamp"].contains(device.id)
        }
        #endif
        guard let entity = Self.entity(hub, device), !entity.isOffline else { return false }
        switch device.k {
        case .light: return entity.state == "on"
        case .tv, .speaker: return MediaText.isActive(entity)
        case .garage: return entity.state != "closed"
        case .vac: return Vacuum.isCleaning(hub, entity)
        case .sprinkler: return Sprinklers.zones(hub).contains { $0.state == "on" }
        case .printer: return entity.state == "printing"
        default: return false
        }
    }

    static func status(_ hub: HubStore, _ device: HousePlan.Device) -> String {
        guard let entity = Self.entity(hub, device) else { return hub.hasLoaded ? "Not found on the hub" : "Waiting for the hub" }
        // A car's own entity can be quiet while its other readings are fine.
        if device.k == .car {
            return Cars.whereabouts(hub, entity) ?? Cars.noLocation
        }
        if device.k == .sprinkler, WinterLock.isOn(hub) {
            return entity.isOffline ? "Winterized, controller not reporting" : "Winterized"
        }
        if entity.isOffline { return "Not reporting" }
        switch device.k {
        case .light: return entity.state == "on" ? "On" : "Off"
        case .tv: return MediaText.isActive(entity) ? "On" : "Off"
        case .speaker: return entity.state == "playing" ? "Playing" : "Not playing"
        case .thermo: return "\(formatTemperature(entity["current_temperature"]?.double)) inside"
        case .garage: return entity.state.capitalized
        case .vac: return Vacuum.status(hub, entity)
        case .litter: return Pets.robotStatusText(hub, entity)
        case .camera, .bell: return "Ready"
        case .car: return ""
        case .sprinkler:
            let running = Sprinklers.zones(hub).filter { $0.state == "on" }.map(Sprinklers.shortName)
            return running.isEmpty ? "All zones off" : "Watering: \(running.joined(separator: ", "))"
        case .printer, .base: return entity.state.capitalized
        case .sensor:
            let someone = hub.entities["binary_sensor.bedroom_bedroom_occupancy"].flatMap { $0.isOffline ? nil : $0.state == "on" }
            let note = someone.map { $0 ? ", someone's there" : ", nobody there" } ?? ""
            return formatTemperature(Double(entity.state)) + note
        }
    }

    static func symbol(_ hub: HubStore, _ device: HousePlan.Device) -> String {
        switch device.k {
        case .light: return isOn(hub, device) ? "lightbulb.fill" : "lightbulb"
        case .tv: return "tv"
        case .speaker: return "hifispeaker.fill"
        case .thermo: return "thermometer.medium"
        case .camera: return "video.fill"
        case .bell: return "video.doorbell.fill"
        case .garage: return isOn(hub, device) ? "door.garage.open" : "door.garage.closed"
        case .vac: return "robotic.vacuum"
        case .litter: return "pawprint.fill"
        case .car: return "car.fill"
        case .printer: return "printer.fill"
        case .sprinkler: return "sprinkler.and.droplets.fill"
        case .sensor: return "sensor.fill"
        case .base: return "dot.radiowaves.left.and.right"
        }
    }

    /// The screen that has everything about a device, if there is one.
    static func area(_ device: HousePlan.Device) -> Area? {
        switch device.k {
        case .light: return .lights
        case .tv, .speaker: return .media
        case .thermo, .sensor: return .climate
        case .garage, .car: return .cars
        case .vac: return .appliances
        case .litter, .base: return .pets
        case .sprinkler: return .sprinklers
        case .printer: return nil
        case .camera, .bell: return device.id == "keypad" ? .cars : .cameras
        }
    }

    /// Every light, plug, TV and speaker that's on, whether or not it's on
    /// the plan, so "All off" is never wrong about one Brian didn't place.
    static func thingsOn(_ hub: HubStore) -> [HubEntity] {
        Lighting.all(hub).filter { $0.state == "on" }
            + MediaText.players(hub).filter { MediaText.isActive($0) }
    }

    /// The short way to say it where the words don't fit (Brian, 2026-12-29).
    static func count(_ things: [HubEntity]) -> String {
        things.isEmpty ? "All off" : "\(things.count) device\(things.count == 1 ? "" : "s") on"
    }

    /// What's on in words, such as "4 lights, 2 TVs and Sonos on". A bare count
    /// said nothing (Brian, 2026-12-29). Nil when there's nothing to name.
    static func summary(_ hub: HubStore, _ things: [HubEntity]) -> String? {
        // A plug placed on the plan as a light runs a lamp or the tree.
        let lamps = Set((HousePlan.shared?.devices ?? []).filter { $0.k == .light }.compactMap { entity(hub, $0)?.entityId })
        var lights = 0, plugs = 0, tvs = 0, sonos = 0, speakers = 0
        for thing in things {
            if thing.domain == "media_player" {
                if hub.platforms[thing.entityId] == "sonos" {
                    sonos += 1
                } else if MediaText.canPower(thing) {
                    tvs += 1
                } else {
                    speakers += 1
                }
            } else if thing.domain == "light" || lamps.contains(thing.entityId) {
                lights += 1
            } else {
                plugs += 1
            }
        }
        func count(_ number: Int, _ word: String) -> String? {
            number == 0 ? nil : "\(number) \(word)\(number == 1 ? "" : "s")"
        }
        let parts = [count(lights, "light"), count(plugs, "plug"), count(tvs, "TV"), count(speakers, "speaker"),
                     sonos == 0 ? nil : "Sonos"].compactMap { $0 }
        guard let last = parts.last else { return nil }
        let list = parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
        return list + " on"
    }

    /// The lights, plugs, TVs and speakers in a room that are on.
    static func thingsOn(_ hub: HubStore, in room: HousePlan.Room, _ plan: HousePlan) -> [HubEntity] {
        plan.devices(in: room)
            .filter { [.light, .tv, .speaker].contains($0.k) && isOn(hub, $0) }
            .compactMap { entity(hub, $0) }
    }

    /// The door opening Brian said to leave alone, so it isn't brought up again.
    static var leftOpen: Date?
    /// The last doorbell press the house turned to.
    static var answeredRing: Date?

    static func place(_ hub: HubStore, _ entity: HubEntity) -> String? {
        guard let plan = HousePlan.shared,
              let device = plan.devices.first(where: { ids[$0.id] == entity.entityId || (isPatioLight($0) && Self.entity(hub, $0)?.entityId == entity.entityId) }) else { return nil }
        return plan.place(of: device)
    }

    static func turnOff(_ hub: HubStore, _ entity: HubEntity) async {
        if entity.domain == "media_player" && !MediaText.canPower(entity) {
            await hub.call("media_player", "media_pause", entity: entity.entityId)
        } else {
            await hub.call(entity.domain, "turn_off", entity: entity.entityId)
        }
    }

    /// The alarm in one word, or nil when nothing reports it.
    static func alarm(_ hub: HubStore) -> String? {
        let google = GoogleAlarm.shared
        if google.hasStatus, google.armState == .alarm || google.armState == .preAlarm { return google.stateText }
        if let mirror = hub.alarmMirror, !mirror.isOffline { return mirror.state == "on" ? "Armed" : "Disarmed" }
        return google.hasStatus ? google.stateText : nil
    }

    /// The box around the house. No reading means no box: it must never look
    /// protected when Jarvis doesn't know that it is.
    static func shield(_ hub: HubStore) -> HouseLook.Shield? {
        #if DEBUG
        // In the simulator: "-JarvisHouseShield armed" or "-JarvisHouseShield sounding".
        if hub.status == .notSetUp, let sample = UserDefaults.standard.string(forKey: "JarvisHouseShield") {
            return sample == "sounding" ? .sounding : .armed
        }
        #endif
        let google = GoogleAlarm.shared
        if google.hasStatus, google.armState == .alarm || google.armState == .preAlarm { return .sounding }
        if let mirror = hub.alarmMirror, !mirror.isOffline { return mirror.state == "on" ? .armed : nil }
        return google.hasStatus && google.armState == .armed ? .armed : nil
    }

    /// The light outside right now, from the clock, the home's place on the
    /// hub and the weather Jarvis shows.
    static func sky(_ hub: HubStore, at date: Date) -> HouseSky {
        #if DEBUG
        // In the simulator: "-JarvisHouseSun 180,26,sunny" (compass, height, weather).
        if hub.status == .notSetUp, let sample = UserDefaults.standard.string(forKey: "JarvisHouseSun") {
            let parts = sample.split(separator: ",").map(String.init)
            if parts.count == 3, let azimuth = Double(parts[0]), let elevation = Double(parts[1]) {
                return HouseSky(azimuth: azimuth, elevation: elevation, weather: parts[2])
            }
        }
        #endif
        let home = hub.entities["zone.home"]
        // Without the hub's home, the middle of town is close enough for the sun.
        return HouseSky(at: date, latitude: home?["latitude"]?.double ?? 40.16, longitude: home?["longitude"]?.double ?? -83.08, weather: hub.weatherCondition)
    }

    static func look(_ hub: HubStore, floor: HouseFloor, at date: Date) -> HouseLook {
        guard let plan = HousePlan.shared else { return HouseLook(floor: floor) }
        let lit = plan.devices.filter { ($0.k == .light || $0.k == .tv) && isOn(hub, $0) }
        // The patio's own lights don't light a room.
        let here = lit.filter { $0.f == floor && !isPatioLight($0) }
        return HouseLook(
            floor: floor,
            shield: shield(hub),
            litRooms: Set(here.filter { $0.k == .light }.compactMap { plan.room(of: $0)?.id }),
            lamps: here.map { HouseLook.Lamp(position: HousePlan.point($0.x, $0.y, height: 5), isScreen: $0.k == .tv) },
            firstFloorLit: lit.contains { $0.f == .first && !isPatioLight($0) },
            upstairsLit: lit.contains { $0.f == .up },
            patioLit: lit.contains { $0.id == "patio" },
            patioLampLit: lit.contains { $0.id == "patiolamp" },
            garageOpen: plan.devices.contains { $0.k == .garage && isOn(hub, $0) },
            sky: floor == .out ? sky(hub, at: date) : nil
        )
    }
}
