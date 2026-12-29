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
    ]

    static func entity(_ hub: HubStore, _ device: HousePlan.Device) -> HubEntity? {
        if let id = ids[device.id] { return hub.entities[id] }
        switch device.k {
        case .thermo: return hub.list("climate").first
        case .garage: return Garage.doors(hub).first
        case .vac: return Vacuum.device(hub)
        case .litter: return Pets.litterRobot(hub)
        case .car:
            let platform = device.id == "gle" ? "mbapi2020" : "uconnect"
            return Cars.vehicles(hub).first { Cars.platform(hub, $0) == platform }
        default: return nil
        }
    }

    static func isKitchenLight(_ device: HousePlan.Device) -> Bool { device.id.hasPrefix("kitchen") }

    static func isOn(_ hub: HubStore, _ device: HousePlan.Device) -> Bool {
        #if DEBUG
        // For checking the lighting in the simulator, which has no hub:
        // launched with "-JarvisHouseSample YES", a few lights look on.
        if hub.status == .notSetUp, UserDefaults.standard.bool(forKey: "JarvisHouseSample") {
            return ["kitchen1", "kitchen2", "kitchen3", "tree", "lrtv"].contains(device.id)
        }
        #endif
        guard let entity = Self.entity(hub, device), !entity.isOffline else { return false }
        switch device.k {
        case .light: return entity.state == "on"
        case .tv, .speaker: return MediaText.isActive(entity)
        case .garage: return entity.state != "closed"
        case .vac: return Vacuum.isCleaning(hub, entity)
        default: return false
        }
    }

    static func status(_ hub: HubStore, _ device: HousePlan.Device) -> String {
        guard let entity = Self.entity(hub, device) else { return hub.hasLoaded ? "Not found on the hub" : "Waiting for the hub" }
        // A car's own entity can be quiet while its other readings are fine.
        if device.k == .car {
            return Cars.whereabouts(hub, entity) ?? Cars.noLocation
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
        case .vac: return Area.vacuum.symbol
        case .litter: return "pawprint.fill"
        case .car: return "car.fill"
        }
    }

    /// The screen that has everything about a device.
    static func area(_ device: HousePlan.Device) -> Area {
        switch device.k {
        case .light: return .lights
        case .tv, .speaker: return .media
        case .thermo: return .climate
        case .garage, .car: return .cars
        case .vac: return .vacuum
        case .litter: return .pets
        case .camera, .bell: return device.id == "keypad" ? .cars : .cameras
        }
    }

    /// Every light, plug, TV and speaker that's on, whether or not it's on
    /// the plan, so "All off" is never wrong about one Brian didn't place.
    static func thingsOn(_ hub: HubStore) -> [HubEntity] {
        Lighting.all(hub).filter { $0.state == "on" }
            + MediaText.players(hub).filter { MediaText.isActive($0) }
    }

    static func place(_ entity: HubEntity) -> String? {
        guard let plan = HousePlan.shared,
              let device = plan.devices.first(where: { ids[$0.id] == entity.entityId }) else { return nil }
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

    static func look(_ hub: HubStore, floor: HouseFloor) -> HouseLook {
        guard let plan = HousePlan.shared else { return HouseLook(floor: floor) }
        let lit = plan.devices.filter { ($0.k == .light || $0.k == .tv) && isOn(hub, $0) }
        let here = lit.filter { $0.f == floor }
        return HouseLook(
            floor: floor,
            litRooms: Set(here.filter { $0.k == .light }.compactMap { plan.room(of: $0)?.id }),
            lamps: here.map { HouseLook.Lamp(position: HousePlan.point($0.x, $0.y, height: 5), isScreen: $0.k == .tv) },
            firstFloorLit: lit.contains { $0.f == .first },
            upstairsLit: lit.contains { $0.f == .up },
            garageOpen: plan.devices.contains { $0.k == .garage && isOn(hub, $0) }
        )
    }
}
