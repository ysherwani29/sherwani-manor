import SwiftUI

/// Which Home Assistant entities belong to which rooms and people.
/// Everything here is an invented example: replace the entity IDs, rooms and people with your own.
struct Person: Identifiable, Hashable {
    /// The person.* entity. Home Assistant's presence integration decides home or away (see `Presence`);
    /// this counts only while that is missing and none of their devices' Bermuda trackers has a reading.
    let id: String
    let name: String
    /// Their key in Home Assistant's presence integration (homeassistant/hearthside_presence.yaml).
    let key: String
    /// The phone and watch Bermuda follows round the house.
    let devices: [TrackedDevice]
    /// Their name in the Yale app, which the lock's operator sensor reads when they open the front door
    /// from outside with their fingerprint or code. Home Assistant's presence integration reads it.
    var lockName: String? = nil
    let color: Color

    /// On while they are home. Attributes: since (when they got home or left), by_door.
    var homeSensor: String { "binary_sensor.\(key)_home" }
    /// The room id they are in, "home" when no room is known, or "away". Attributes: floor_id,
    /// room_since, source.
    var placeSensor: String { "sensor.\(key)_place" }
}

/// A phone or watch that Bermuda follows through the Bluetooth proxies. The app reads only its tracker,
/// for home or away while Home Assistant's presence integration is missing; the integration reads the rest.
struct TrackedDevice: Hashable {
    enum Kind: Hashable { case phone, watch }

    let kind: Kind
    /// Bermuda's name for the device: its sensors are `sensor.<name>_area`, `_floor` and `_distance`,
    /// and its tracker is `device_tracker.<name>_bermuda_tracker`.
    let name: String

    /// The area of the nearest proxy ("Office", "Master Bedroom", "Dining Room"), or "unknown".
    var area: String { "sensor.\(name)_area" }
    /// That area's floor ("First Floor", "Second Floor", "Third Floor").
    var floor: String { "sensor.\(name)_floor" }
    /// Feet from the nearest proxy.
    var distance: String { "sensor.\(name)_distance" }
    /// Home or not_home, by whether any proxy has heard the device lately.
    var tracker: String { "device_tracker.\(name)_bermuda_tracker" }
}

struct HomeScene: Identifiable, Hashable {
    let id: String          // scene.* or script.* entity
    let name: String
    let systemImage: String
    /// Set for a routine that opens or closes every blind in one room.
    var blinds: Blinds? = nil
    /// Set for a routine that moves a room's TV down or up on its motorized mount.
    var tv: TVMount? = nil
    /// Set for a routine that arms the alarm or turns it off. These run in the app, not as a
    /// script in Home Assistant, so turning the alarm off always goes through the app's own check.
    var alarm: AlarmRoutine? = nil
    /// A shorter name for its button on Home, where a heading says what it is: "Open Office".
    var short: String? = nil

    var buttonTitle: String { short ?? name }

    struct Blinds: Hashable {
        let room: String
        let opens: Bool
    }

    struct TVMount: Hashable {
        let room: String
        let lowers: Bool
    }

    /// Arm Home, Arm Away or Disarm. Its id is the app's own, not a Home Assistant entity: there is
    /// no script behind it, and there must never be one that turns the alarm off.
    static func alarm(_ routine: AlarmRoutine) -> HomeScene {
        switch routine {
        case .arm(.home): HomeScene(id: "alarm.arm_home", name: "Arm Home", systemImage: "checkmark.shield", alarm: routine)
        case .arm(.away): HomeScene(id: "alarm.arm_away", name: "Arm Away", systemImage: "lock.shield", alarm: routine)
        case .disarm: HomeScene(id: "alarm.disarm", name: "Disarm", systemImage: "shield.slash", alarm: routine)
        }
    }

    /// The Home Assistant script that opens or closes every blind in a room:
    /// "script.close_primary_bedroom_blinds", "Close Primary Bedroom Blinds".
    static func blinds(opening opens: Bool, room: String) -> HomeScene {
        let verb = opens ? "Open" : "Close"
        let roomName = HouseLayout.room(id: room)?.0.name ?? room
        return HomeScene(id: "script.\(verb.lowercased())_\(room)_blinds", name: "\(verb) \(roomName) Blinds",
                         // The app draws its own blinds icon (`BlindsIcon`); this symbol is the fallback.
                         systemImage: opens ? "blinds.horizontal.open" : "blinds.horizontal.closed",
                         blinds: Blinds(room: room, opens: opens), short: "\(verb) \(roomName)")
    }

    /// The Home Assistant script that moves a room's TV down or up on its motorized mount:
    /// "script.living_room_tv_down", "Living Room TV Down". How the script moves the mount is up to
    /// it: an infrared or radio remote through `remote.send_command`, for example.
    static func tv(lowering lowers: Bool, room: String) -> HomeScene {
        let way = lowers ? "Down" : "Up"
        let roomName = HouseLayout.room(id: room)?.0.name ?? room
        return HomeScene(id: "script.\(room)_tv_\(way.lowercased())", name: "\(roomName) TV \(way)",
                         // The app draws its own TV icon (`TVMountIcon`); this symbol is the fallback.
                         systemImage: lowers ? "arrow.down.to.line" : "arrow.up.to.line",
                         // The full name on its button too, so it says which room's TV moves.
                         tv: TVMount(room: room, lowers: lowers))
    }
}

enum HouseConfig {
    /// Aqara FP2 presence sensors per room id.
    static let presence: [String: String] = [
        "kitchen": "binary_sensor.kitchen_presence",
        "dining_room": "binary_sensor.dining_room_presence",
        "entry_hall": "binary_sensor.parlor_hallway_presence",
        "primary_bedroom": "binary_sensor.primary_bedroom_presence",
        "hall_2": "binary_sensor.second_floor_hallway_presence",
        "guest_bedroom": "binary_sensor.guest_bedroom_presence",
        "office": "binary_sensor.office_presence",
        "hall_3": "binary_sensor.third_floor_landing_presence",
        "playroom": "binary_sensor.playroom_presence",
        "living_room": "binary_sensor.living_room_presence",
    ]

    /// The FP2's light sensor (lux) per room id, used to color rooms on the floor plan.
    static let illuminance: [String: String] = [
        "kitchen": "sensor.kitchen_illuminance",
        "dining_room": "sensor.dining_room_illuminance",
        "entry_hall": "sensor.parlor_hallway_illuminance",
        "primary_bedroom": "sensor.primary_bedroom_illuminance",
        "hall_2": "sensor.second_floor_hallway_illuminance",
        "guest_bedroom": "sensor.guest_bedroom_illuminance",
        "office": "sensor.office_illuminance",
        "hall_3": "sensor.third_floor_landing_illuminance",
        "playroom": "sensor.playroom_illuminance",
        "living_room": "sensor.living_room_illuminance",
    ]

    /// One light (dimmer) per room id.
    static let lights: [String: String] = [:]

    /// The people Home Assistant's presence integration places in rooms, from Bermuda's readings of their
    /// devices, the presence sensors and the front door (see `Presence`). Their devices and lock names are
    /// listed again in homeassistant/hearthside_presence.yaml, which is what decides; here they are for the
    /// fallback while the integration is missing, and for demo mode.
    static let people: [Person] = [
        Person(id: "person.robin_hale", name: "Robin", key: "robin",
               devices: [TrackedDevice(kind: .phone, name: "robin_s_iphone"),
                         TrackedDevice(kind: .watch, name: "robin_s_apple_watch")],
               lockName: "Robin Hale", color: .blue),
        Person(id: "person.morgan", name: "Morgan", key: "morgan",
               devices: [TrackedDevice(kind: .phone, name: "morgan_s_iphone")],
               lockName: "Morgan Hale", color: .pink),
    ]

    /// How many people home the house can't name, from the presence integration. Attributes: rooms
    /// (where a sensor sees someone nobody tracked accounts for), guests (in with their own door code),
    /// guest_since.
    static let othersHome = "sensor.others_home"

    /// The Yale lock on the front door, through Yale's cloud (the August integration). Commands go here.
    static let frontDoor = "lock.front_door"
    /// The same lock over Bluetooth, straight from the lock through the ESPHome proxies (Yale Access
    /// Bluetooth). Read only, never commanded; see `Readings` for how the two are merged.
    static let frontDoorBluetooth = "lock.front_door_bluetooth"
    /// Who or what last worked the lock, through Yale's cloud: only the cloud says.
    static let frontDoorOperator = "sensor.front_door_operator"
    /// The lock's battery level, through Yale's cloud and over Bluetooth. The app shows the Bluetooth
    /// one, the lock's own: the cloud's figure can lag behind it or differ.
    static let frontDoorBattery = "sensor.front_door_battery"
    static let frontDoorBatteryBluetooth = "sensor.front_door_bluetooth_battery"
    /// The lock's door sensor, through Yale's cloud and over Bluetooth.
    static let frontDoorContact = "binary_sensor.front_door_door"
    static let frontDoorContactBluetooth = "binary_sensor.front_door_bluetooth_door"
    /// Readings Home Assistant hears both through Yale's cloud and over Bluetooth: the cloud's id, which
    /// the app uses everywhere, and its Bluetooth twin. `Readings` picks between them.
    static let bluetoothTwins: [String: String] = [
        frontDoor: frontDoorBluetooth,
        frontDoorContact: frontDoorContactBluetooth,
    ]
    /// Readings the app takes from Bluetooth whenever Bluetooth has one, and from Yale's cloud only when
    /// it has none: the cloud's id, which the app uses everywhere, and the Bluetooth one.
    static let bluetoothFirst: [String: String] = [
        frontDoorBattery: frontDoorBatteryBluetooth,
    ]
    /// The contact sensor that says whether each door is open, by the door's id on the floor plan.
    static let doorContacts: [String: String] = ["front_door": frontDoorContact]
    /// The lock on each door, by the door's id on the floor plan.
    static let doorLocks: [String: String] = ["front_door": frontDoor]
    static let doorbell = "event.front_doorbell_chime"

    /// The alarm panel. The app expects one that arms without a code; disarming needs one, which Home
    /// Assistant checks (see homeassistant/README.md).
    static let alarm = "alarm_control_panel.house_alarm"
    /// The switches Home Assistant sends with every arm. The integration keeps their last value, so
    /// the app sets each before arming (see `AlarmRules.armingSwitches`).
    static let alarmExitSounds = "switch.house_alarm_exit_sounds"
    static let alarmEntryDelay = "switch.house_alarm_entry_delay"
    static let alarmArmStayInstant = "switch.house_alarm_arm_stay_instant"
    static let alarmForceArm = "switch.house_alarm_force_arm"
    /// On when the panel bypasses open doors and windows by itself when armed (a panel setting).
    static let alarmAutoBypass = "binary_sensor.house_alarm_auto_bypass"
    /// What set the alarm off, when it goes off.
    static let alarmFire = "binary_sensor.house_alarm_fire_alarm"
    static let alarmCarbonMonoxide = "binary_sensor.house_alarm_co_alarm"
    static let alarmPolice = "binary_sensor.house_alarm_police_alarm"
    /// The alarm's own contact on the front door. The Yale lock's contact already reports the door, so
    /// House Check leaves this one out, and Activity shows it only when the lock's did not report.
    static let alarmFrontDoor = "binary_sensor.zone1_front_door"
    /// The alarm's contact on the same door as each of the lock's door sensors, read while the lock is
    /// silent (see `Readings`).
    static let alarmContacts: [String: String] = [frontDoorContact: alarmFrontDoor]
    /// The panel's zones the app shows, by kind, with the app room each is in. The Basement has no app room.
    static let alarmZones: [AlarmZone] = [
        AlarmZone(entityId: alarmFrontDoor, name: "Front door", kind: .opening, room: "vestibule"),
        AlarmZone(entityId: "binary_sensor.zone2_guest_bedroom_window", name: "Guest bedroom window", kind: .opening, room: "guest_bedroom"),
        AlarmZone(entityId: "binary_sensor.zone3_living_room_window", name: "Living room window", kind: .opening, room: "living_room"),
        AlarmZone(entityId: "binary_sensor.zone4_back_door", name: "Back door", kind: .opening, room: "living_room"),
        AlarmZone(entityId: "binary_sensor.zone5_office_window", name: "Office window", kind: .opening, room: "office"),
        AlarmZone(entityId: "binary_sensor.zone6_kitchen_left_window", name: "Kitchen left window", kind: .opening, room: "kitchen"),
        AlarmZone(entityId: "binary_sensor.zone7_kitchen_right_window", name: "Kitchen right window", kind: .opening, room: "kitchen"),
        AlarmZone(entityId: "binary_sensor.zone8_basement_door", name: "Basement door", kind: .opening, room: nil, place: "Basement"),
        AlarmZone(entityId: "binary_sensor.zone9_roof_hatch", name: "Roof hatch", kind: .opening, room: "hall_3"),
        AlarmZone(entityId: "binary_sensor.zone10_living_room_glass", name: "Living room glass break", kind: .glassBreak, room: "living_room"),
        AlarmZone(entityId: "binary_sensor.zone11_boiler_leak", name: "Boiler room", kind: .water, room: nil, place: "Basement"),
        AlarmZone(entityId: "binary_sensor.zone12_kitchen_leak", name: "Kitchen", kind: .water, room: "kitchen"),
        AlarmZone(entityId: "binary_sensor.zone13_primary_bath_leak", name: "Primary en-suite", kind: .water, room: "primary_bath"),
        AlarmZone(entityId: "binary_sensor.zone14_basement_cold", name: "Basement low temperature", kind: .lowTemperature, room: nil, place: "Basement"),
        AlarmZone(entityId: "binary_sensor.zone15_hallway_motion", name: "Hallway motion", kind: .motion, room: "hall_2"),
        AlarmZone(entityId: "binary_sensor.zone16_first_floor_co", name: "1st floor CO detector", kind: .carbonMonoxide, room: "entry_hall"),
        AlarmZone(entityId: "binary_sensor.zone17_laundry_leak", name: "Laundry", kind: .water, room: "laundry"),
        AlarmZone(entityId: "binary_sensor.zone18_upstairs_co", name: "Upstairs CO detector", kind: .carbonMonoxide, room: nil),
        AlarmZone(entityId: "binary_sensor.zone19_kitchen_heat", name: "Kitchen heat sensor", kind: .heat, room: "kitchen"),
        AlarmZone(entityId: "binary_sensor.zone20_second_floor_smoke", name: "2nd floor smoke detector", kind: .smoke, room: "hall_2"),
        AlarmZone(entityId: "binary_sensor.zone21_basement_smoke", name: "Basement smoke detector", kind: .smoke, room: nil, place: "Basement"),
        AlarmZone(entityId: "binary_sensor.zone22_third_floor_smoke", name: "3rd floor smoke detector", kind: .smoke, room: "hall_3"),
    ]
    static let cameras = ["camera.front_doorbell", "camera.backyard_camera"]
    /// Each camera's motion event entity and the place it watches, as it reads in "Motion at the ...".
    static let cameraMotion: [String: String] = [
        "event.front_doorbell_motion": "front door",
        "event.backyard_camera_motion": "backyard",
    ]
    /// The motorized shades, by floor and then from left to right as you face each window.
    /// Each is the blind's cover id without "cover."; its
    /// battery entities share that name.
    static let shades: [Shade] = [
        .matter("guest_bedroom_left_blind", room: "guest_bedroom", name: "Left"),
        .matter("guest_bedroom_right_blind", room: "guest_bedroom", name: "Right"),
        .matter("primary_bedroom_left_blind", room: "primary_bedroom", name: "Left"),
        .matter("primary_bedroom_middle_blind", room: "primary_bedroom", name: "Middle"),
        .matter("primary_bedroom_right_blind", room: "primary_bedroom", name: "Right"),
        .matter("office_left_blind", room: "office", name: "Left"),
        .matter("office_right_blind", room: "office", name: "Right"),
    ]
    /// The heating and cooling units, by floor (see `ClimateUnit`). A unit with no controller in Home
    /// Assistant yet has no entity: the app lists it as not connected.
    static let climateUnits: [ClimateUnit] = [
        ClimateUnit(id: "kitchen", name: "Kitchen", rooms: ["kitchen"], entityId: nil, sharesOutdoorUnit: true),
        ClimateUnit(id: "dining_living", name: "Dining & Living Room", rooms: ["dining_room", "living_room"], entityId: nil),
        ClimateUnit(id: "guest_bedroom", name: "Guest Bedroom", rooms: ["guest_bedroom", "hall_2"], entityId: nil),
        ClimateUnit(id: "primary_bedroom", name: "Primary Bedroom", rooms: ["primary_bedroom", "primary_bath"], entityId: nil),
        ClimateUnit(id: "office", name: "Office", rooms: ["office", "hall_3"], entityId: "climate.office"),
        ClimateUnit(id: "playroom_studio", name: "Playroom & Studio", rooms: ["playroom", "studio"], entityId: "climate.playroom"),
    ]
    static let speakers = [
        "media_player.living_room", "media_player.kitchen",
        "media_player.kitchen_2", "media_player.bedroom",
    ]
    /// What each speaker is, shown under its name on the Music screen until Home Assistant's device
    /// registry answers (the app reads the model from there).
    static let speakerModels = [
        "media_player.living_room": "Sonos Amp",
        "media_player.kitchen": "Sonos Amp",
        "media_player.kitchen_2": "Sonos Era 100",
        "media_player.bedroom": "Sonos Era 300",
    ]
    static let vacuum = "vacuum.kitchen_vacuum"
    /// The Matic robot vacuum, over Matter, and the error it reports (see `MaticStatus`).
    static let matic = "vacuum.matic"
    static let maticError = "sensor.matic_operational_error"
    static let litterRobotDrawer = "sensor.litter_robot_4_waste_drawer"
    static let feederFood = "sensor.feeder_robot_food_level"
    /// How much litter is in the globe, as a percentage.
    static let litterRobotLitterLevel = "sensor.litter_robot_4_litter_level"
    /// Pet controls: the litter box itself (starting it runs a clean cycle), its reset button,
    /// and the feeder's snack button.
    static let litterRobot = "vacuum.litter_robot_4_litter_box"
    static let litterRobotReset = "button.litter_robot_4_reset"
    static let feederSnack = "button.feeder_robot_give_snack"
    /// What the litter box is doing (a short status code) and when the feeder last dispensed, for the Activity page.
    static let litterRobotStatus = "sensor.litter_robot_4_status_code"
    static let feederLastFeeding = "sensor.feeder_robot_last_feeding"

    /// More of the Litter-Robot, for its own screen. A row is left out when Home Assistant has no such entity.
    static let litterRobotPetWeight = "sensor.litter_robot_4_pet_weight"
    static let litterRobotWaitTime = "select.litter_robot_4_clean_cycle_wait_time_minutes"
    static let litterRobotGlobeLight = "select.litter_robot_4_globe_light"
    static let litterRobotGlobeBrightness = "select.litter_robot_4_globe_brightness"
    static let litterRobotPanelBrightness = "select.litter_robot_4_panel_brightness"
    static let litterRobotPanelLock = "switch.litter_robot_4_panel_lockout"
    /// Unknown while sleep mode is off.
    static let litterRobotSleepStart = "sensor.litter_robot_4_sleep_mode_start_time"
    static let litterRobotSleepEnd = "sensor.litter_robot_4_sleep_mode_end_time"
    /// On when the sensor that sees the cat needs wiping.
    static let litterRobotLaserDirty = "binary_sensor.litter_robot_4_laser_dirty"
    static let litterRobotHopper = "sensor.litter_robot_4_hopper_status"
    /// On when there is new firmware to install.
    static let litterRobotFirmware = "update.litter_robot_4_firmware"

    /// More of the feeder, for its own screen.
    static let feederNextFeeding = "sensor.feeder_robot_next_feeding"
    /// In cups.
    static let feederDispensedToday = "sensor.feeder_robot_food_dispensed_today"
    static let feederMealSize = "select.feeder_robot_meal_insert_size"
    static let feederGravityMode = "switch.feeder_robot_gravity_mode"
    static let feederNightLight = "switch.feeder_robot_night_light_mode"
    static let feederPanelLock = "switch.feeder_robot_panel_lockout"

    /// Names the app uses where Home Assistant's are unclear: both kitchen speakers are called
    /// "Kitchen" there.
    static let displayNames: [String: String] = ["media_player.kitchen_2": "Kitchen 2"]

    /// On when Home Assistant finds the front door lock or the alarm exposed to Assist, which would
    /// let anyone who can speak to a Voice speaker work them. Written by the hearthside_voice integration.
    static let voiceExposed = "binary_sensor.hearthside_voice_exposed"

    /// The house's weather, from Met.no in Home Assistant.
    static let weather = "weather.home"

    /// The house's electricity, as statistics rather than entities: what the utility measured, and its
    /// cost as Home Assistant's `hearthside_energy` integration estimates it.
    static let energyUsage = "opower:utility_elec_0000000000_energy_consumption"
    static let energyCost = "hearthside_energy:home_power_cost"

    /// What each camera is called in the app.
    static let cameraNames: [String: String] = [
        "camera.front_doorbell": "Front Door",
        "camera.backyard_camera": "Backyard",
    ]

    /// The events each camera's screen lists under "Recent": its motion, and the doorbell for the front door.
    static let cameraEvents: [String: [String]] = [
        "camera.front_doorbell": ["event.front_doorbell_motion", doorbell],
        "camera.backyard_camera": ["event.backyard_camera_motion"],
    ]

    /// Which room each device is in, for the room screens. Presence sensors come from `presence`.
    /// The backyard camera watches the yard from the back of the house, so it is listed
    /// with the Kitchen.
    static let placedDevices: [(room: String, device: RoomDevice)] = [
        ("living_room", RoomDevice(entityId: "media_player.living_room", kind: .speaker, name: nil, detail: "Speaker")),
        ("kitchen", RoomDevice(entityId: "media_player.kitchen", kind: .speaker, name: nil, detail: "Speaker")),
        ("kitchen", RoomDevice(entityId: "media_player.kitchen_2", kind: .speaker, name: nil, detail: "Speaker")),
        ("kitchen", RoomDevice(entityId: vacuum, kind: .vacuum, name: "Vacuum", detail: "Robot vacuum")),
        ("kitchen", RoomDevice(entityId: matic, kind: .vacuum, name: "Matic", detail: "Robot vacuum and mop")),
        ("kitchen", RoomDevice(entityId: "camera.backyard_camera", kind: .camera, name: "Backyard", detail: "Camera, overlooking the yard")),
        ("primary_bedroom", RoomDevice(entityId: "media_player.bedroom", kind: .speaker, name: nil, detail: "Speaker")),
        ("vestibule", RoomDevice(entityId: frontDoor, kind: .lock, name: "Front door lock", detail: "Yale")),
        ("vestibule", RoomDevice(entityId: frontDoorContact, kind: .doorSensor, name: "Front door sensor", detail: "Contact sensor")),
        ("vestibule", RoomDevice(entityId: "camera.front_doorbell", kind: .camera, name: "Doorbell camera", detail: "Front Door")),
        ("dining_room", RoomDevice(entityId: feederFood, kind: .feeder, name: "Feeder", detail: "Whisker Feeder-Robot")),
        ("hall_3", RoomDevice(entityId: litterRobot, kind: .litterRobot, name: "Litter-Robot", detail: "Whisker Litter-Robot 4")),
    ]

    /// The routines: scenes and scripts to make in Home Assistant. The blinds and TV ones are scripts.
    static let scenes: [HomeScene] = [
        HomeScene(id: "scene.arrive_home", name: "Arrive Home", systemImage: "house"),
        HomeScene(id: "script.leave_home", name: "Leave Home", systemImage: "door.left.hand.open"),
        HomeScene(id: "scene.good_night", name: "Good Night", systemImage: "moon"),
        HomeScene(id: "scene.movie_night", name: "Movie Night", systemImage: "tv"),
    ] + [HomeScene.alarm(.arm(.home)), .alarm(.arm(.away)), .alarm(.disarm)] + ["primary_bedroom", "office", "guest_bedroom"].flatMap { room in
        [HomeScene.blinds(opening: true, room: room), .blinds(opening: false, room: room)]
    } + [HomeScene.tv(lowering: true, room: "living_room"), .tv(lowering: false, room: "living_room")]
}
