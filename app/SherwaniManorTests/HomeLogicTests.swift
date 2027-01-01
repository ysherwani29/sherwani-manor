import Foundation
import Testing
@testable import SherwaniManor

// MARK: - Greeting and weather

@Suite("Greeting")
struct GreetingTests {
    @Test("Morning from 5 am, afternoon from noon, evening from 5 pm", arguments: [
        (0, "evening"), (4, "evening"), (5, "morning"), (11, "morning"),
        (12, "afternoon"), (16, "afternoon"), (17, "evening"), (23, "evening"),
    ])
    func partOfDay(hour: Int, part: String) {
        #expect(Greeting.text(hour: hour, name: "Robin Hale") == "Good \(part), Robin")
    }

    @Test func usesTheFirstNameOnly() {
        #expect(Greeting.firstName("Robin Hale") == "Robin")
        #expect(Greeting.firstName("Morgan") == "Morgan")
    }

    @Test func withoutANameItStillGreets() {
        #expect(Greeting.text(hour: 9, name: nil) == "Good morning")
        #expect(Greeting.text(hour: 9, name: "") == "Good morning")
    }
}

@Suite("Weather line")
struct WeatherTests {
    @Test func readsLikeTheDesign() {
        #expect(WeatherSummary.line(state: "partlycloudy", temperature: 46) == "46° · Partly cloudy · Springfield")
        #expect(WeatherSummary.line(state: "clear-night", temperature: 47.6) == "48° · Clear · Springfield")
    }

    @Test func noLineWithoutAReading() {
        #expect(WeatherSummary.line(state: nil, temperature: 40) == nil)
        #expect(WeatherSummary.line(state: "unavailable", temperature: nil) == nil)
    }

    @Test func eachWeatherShowsInFrontOfTheHouse() {
        #expect(WeatherSummary.effect("rainy") == WeatherEffect(rain: .steady, clouds: .steady))
        #expect(WeatherSummary.effect("pouring") == WeatherEffect(rain: .heavy, clouds: .heavy))
        #expect(WeatherSummary.effect("lightning-rainy") == WeatherEffect(rain: .heavy, lightning: true, clouds: .heavy))
        #expect(WeatherSummary.effect("lightning") == WeatherEffect(lightning: true, clouds: .heavy))
        #expect(WeatherSummary.effect("snowy") == WeatherEffect(snow: .steady, clouds: .steady))
        #expect(WeatherSummary.effect("snowy-rainy") == WeatherEffect(rain: .light, snow: .light, clouds: .steady))
        #expect(WeatherSummary.effect("hail") == WeatherEffect(hail: true, clouds: .steady))
        #expect(WeatherSummary.effect("fog") == WeatherEffect(fog: true))
        #expect(WeatherSummary.effect("windy") == WeatherEffect(wind: true))
        #expect(WeatherSummary.effect("windy-variant") == WeatherEffect(wind: true, clouds: .light))
        #expect(WeatherSummary.effect("partlycloudy") == WeatherEffect(clouds: .light))
        #expect(WeatherSummary.effect("cloudy") == WeatherEffect(clouds: .heavy))
        #expect(WeatherSummary.effect("sunny") == WeatherEffect(sun: true))
        #expect(WeatherSummary.effect("clear-night") == WeatherEffect(stars: true))
    }

    @Test func nothingForUnusualOrUnknownWeather() {
        for state in ["exceptional", "unavailable", "unknown"] {
            #expect(WeatherSummary.effect(state) == nil)
        }
        #expect(WeatherSummary.effect(nil) == nil)
    }

    @Test func everyConditionWithWordsHasWeatherOrIsUnusual() {
        let conditions = ["clear-night", "cloudy", "fog", "hail", "lightning", "lightning-rainy", "partlycloudy",
                          "pouring", "rainy", "snowy", "snowy-rainy", "sunny", "windy", "windy-variant"]
        for state in conditions {
            #expect(WeatherSummary.condition(state) != nil)
            #expect(WeatherSummary.effect(state) != nil)
        }
    }
}

// MARK: - Rooms

@Suite("Room list")
struct RoomListTests {
    private func names(_ floorId: String) -> [String] {
        let floor = HouseLayout.floors.first { $0.id == floorId }!
        return HouseLayout.listedRooms(on: floor).map(\.name)
    }

    @Test func floorsInOrder() {
        #expect(HouseLayout.floors.map(\.name) == ["Parlor Floor", "Second Floor", "Third Floor"])
    }

    @Test func parlorFloor() {
        #expect(names("parlor") == ["Kitchen", "Powder Room", "Dining Room", "Entry Hallway", "Living Room", "Vestibule"])
    }

    @Test func secondFloor() {
        #expect(names("bedroom") == ["Guest En-suite", "Guest Bedroom", "Hallway", "Primary En-suite",
                                     "Primary Closet", "Primary Bedroom"])
    }

    @Test func thirdFloor() {
        #expect(names("top") == ["Bathroom", "Office", "Landing", "Laundry", "Playroom", "Studio"])
    }

    @Test("Closets and the roof stair stay in the plan but are not listed", arguments: ["entry_closet", "hall_closet", "roof_stair"])
    func hiddenRooms(id: String) throws {
        let (room, _) = try #require(HouseLayout.room(id: id))
        #expect(!room.isListed)
    }

    @Test("Renamed rooms keep their ids and answer to their old names", arguments: [
        ("Entry Hall", "entry_hall"), ("Parlor Hallway", "entry_hall"), ("Primary Bath", "primary_bath"),
        ("Second Floor Hallway", "hall_2"), ("Third Floor Landing", "hall_3"), ("Master Bedroom", "primary_bedroom"),
        ("Guest En-suite", "bath_2"), ("Landing", "hall_3"), ("Bathroom", "bath_3"),
    ])
    func oldNamesStillMatch(name: String, id: String) {
        #expect(HouseLayout.room(matching: name)?.0.id == id)
    }
}

@Suite("Devices per room")
struct RoomDeviceTests {
    private func kinds(_ roomId: String) -> [RoomDevice.Kind] { RoomDevices.devices(in: roomId).map(\.kind) }

    @Test func kitchen() {
        // The presence sensor first, then the speakers, the two vacuums and the backyard camera.
        #expect(kinds("kitchen") == [.presence, .speaker, .speaker, .vacuum, .vacuum, .camera])
        #expect(RoomDevices.devices(in: "kitchen").map(\.entityId).contains(HouseConfig.matic))
        #expect(RoomDevices.devices(in: "kitchen").last?.entityId == "camera.backyard_camera")
    }

    @Test func vestibuleHasTheFrontDoor() {
        #expect(kinds("vestibule") == [.lock, .doorSensor, .camera])
    }

    @Test func petsAreWhereTheyLive() {
        #expect(kinds("hall_3") == [.presence, .litterRobot])
        #expect(kinds("dining_room") == [.presence, .feeder])
    }

    @Test func roomsWithoutDevices() {
        #expect(RoomDevices.devices(in: "powder_room").isEmpty)
        #expect(RoomDevices.devices(in: "studio").isEmpty)
    }

    @Test func everyPlacedDeviceIsInARealRoom() {
        for placed in HouseConfig.placedDevices {
            #expect(HouseLayout.room(id: placed.room) != nil, "\(placed.room)")
        }
        for shade in HouseConfig.shades {
            #expect(HouseLayout.room(id: shade.room) != nil, "\(shade.room)")
        }
    }

    @Test func shadesAreListedInTheirRooms() {
        #expect(kinds("office") == [.presence, .shade, .shade])
        #expect(RoomDevices.devices(in: "primary_bedroom").filter { $0.kind == .shade }.map(\.name)
                == ["Left Window", "Middle Window", "Right Window"])
    }

    @Test func countWording() {
        #expect(RoomDevices.countText(0) == "No devices")
        #expect(RoomDevices.countText(1) == "1 device")
        #expect(RoomDevices.countText(4) == "4 devices")
    }
}

// MARK: - Alerts

@Suite("Alert rules")
struct AlertRuleTests {
    /// A house where everything is fine, with overrides.
    private func alerts(_ overrides: [String: String] = [:], changed: [String: Date] = [:], now: Date = Date()) -> [HomeAlert] {
        var values: [String: String] = [
            HouseConfig.frontDoor: "locked",
            HouseConfig.doorContacts["front_door"]!: "off",
            HouseConfig.frontDoorBattery: "82",
            HouseConfig.litterRobotStatus: "rdy",
            HouseConfig.litterRobotDrawer: "40",
            HouseConfig.litterRobotLitterLevel: "90",
            HouseConfig.feederFood: "64",
            HouseConfig.litterRobot: "docked",
        ]
        for camera in HouseConfig.cameras { values[camera] = "streaming" }
        values.merge(overrides) { _, new in new }
        return AlertRules.alerts(state: { id in
            values[id].map { EntityState(entityId: id, state: $0, lastChanged: changed[id]) }
        }, now: now)
    }

    @Test func nothingWhenAllIsWell() {
        #expect(alerts().isEmpty)
    }

    @Test func drawerAlmostFull() throws {
        let alert = try #require(alerts([HouseConfig.litterRobotDrawer: "86"]).first)
        #expect(alert.title == "Waste drawer almost full")
        #expect(alert.detail == "Litter-Robot · 86% · empty it soon")
        #expect(alert.severity == .warning)
        #expect(alerts([HouseConfig.litterRobotDrawer: "79"]).isEmpty)
        #expect(alerts([HouseConfig.litterRobotStatus: "df1"]).first?.title == "Waste drawer almost full")
    }

    @Test func maticStoppedWithAnError() throws {
        #expect(alerts([HouseConfig.matic: "cleaning", HouseConfig.maticError: "no_error"]).isEmpty)
        let alert = try #require(alerts([HouseConfig.matic: "error", HouseConfig.maticError: "stuck"]).first)
        #expect(alert.title == "Matic needs attention")
        #expect(alert.detail == "Robot vacuum · Stuck")
        #expect(alert.severity == .warning)
        // An error left over from earlier says nothing once the robot is back at work.
        #expect(alerts([HouseConfig.matic: "docked", HouseConfig.maticError: "stuck"]).isEmpty)
    }

    @Test func drawerFullIsCritical() {
        #expect(alerts([HouseConfig.litterRobotStatus: "dfs"]).first?.severity == .critical)
        #expect(alerts([HouseConfig.litterRobotDrawer: "100"]).first?.title == "Waste drawer full")
    }

    @Test func foodAndLitter() {
        #expect(alerts([HouseConfig.feederFood: "20"]).map(\.id) == ["food"])
        #expect(alerts([HouseConfig.feederFood: "25"]).isEmpty)
        #expect(alerts([HouseConfig.litterRobotLitterLevel: "35"]).map(\.id) == ["litter"])
        #expect(alerts([HouseConfig.litterRobotLitterLevel: "45"]).isEmpty)
    }

    @Test func doorOpenOnlyAfterFiveMinutes() {
        let contact = HouseConfig.doorContacts["front_door"]!
        let now = Date()
        #expect(alerts([contact: "on"], changed: [contact: now.addingTimeInterval(-120)], now: now).isEmpty)
        let open = alerts([contact: "on"], changed: [contact: now.addingTimeInterval(-6 * 60)], now: now)
        #expect(open.map(\.id) == ["door-open"])
        #expect(open.first?.detail == "Open for 6 min")
    }

    @Test func lockProblems() {
        #expect(alerts([HouseConfig.frontDoor: "jammed"]).first?.severity == .critical)
        #expect(alerts([HouseConfig.frontDoorBattery: "15"]).map(\.id) == ["lock-battery"])
        #expect(alerts([HouseConfig.frontDoorBattery: "20"]).isEmpty)
    }

    @Test func offlineDevices() {
        let camera = HouseConfig.cameras[1]
        let list = alerts([camera: "unavailable", HouseConfig.litterRobot: "unavailable"])
        #expect(list.map(\.title) == ["Litter-Robot offline", "Backyard offline"])
    }

    @Test func shadeBatteryLow() throws {
        let middle = shade("Primary Bedroom · Middle")
        let alert = try #require(alerts([middle.battery: "9"]).first)
        #expect(alert.title == "Shade battery low")
        #expect(alert.detail == "Primary Bedroom · Middle · 9%")
        #expect(alert.severity == .warning)
        #expect(alerts([middle.battery: "20"]).isEmpty)
        // The shade's own flag counts too, but not while it is charging.
        #expect(alerts([middle.battery: "35", middle.batteryLow: "on"]).count == 1)
        #expect(alerts([middle.battery: "9", middle.chargeState: "charging"]).isEmpty)
    }

    @Test func shadeOffline() {
        let office = shade("Office · Left")
        // An offline shade's last battery reading is out of date, so it is only reported as offline.
        let list = alerts([office.id: "unavailable", office.battery: "5"])
        #expect(list.map(\.title) == ["Office Left shade offline"])
    }

    @Test func mostSeriousFirst() {
        let list = alerts([HouseConfig.feederFood: "10", HouseConfig.frontDoor: "jammed", HouseConfig.litterRobotDrawer: "90"])
        #expect(list.first?.id == "lock-jammed")
        #expect(list.map(\.id) == ["lock-jammed", "drawer", "food"])
    }

    @Test func everyLowBatteryHasItsOwnCardOnHome() {
        let middle = shade("Primary Bedroom · Middle"), office = shade("Office · Left")
        // Two shade batteries and the lock's, each on a card, then the drawer and food on one.
        let cards = AlertRules.homeCards(alerts([HouseConfig.litterRobotDrawer: "90", HouseConfig.feederFood: "10",
                                                 middle.battery: "9", office.battery: "12",
                                                 HouseConfig.frontDoorBattery: "15"]))
        #expect(cards.map(\.alert.id) == ["lock-battery", "shade-battery-\(middle.id)", "shade-battery-\(office.id)", "drawer"])
        #expect(cards.map(\.more) == [0, 0, 0, 1])
        // A critical alert stays first.
        let jammed = AlertRules.homeCards(alerts([HouseConfig.frontDoor: "jammed", middle.battery: "9"]))
        #expect(jammed.map(\.alert.id) == ["lock-jammed", "shade-battery-\(middle.id)"])
        // Batteries alone, and nothing at all.
        #expect(AlertRules.homeCards(alerts([middle.battery: "9"])).map(\.more) == [0])
        #expect(AlertRules.homeCards(alerts()).isEmpty)
    }
}

@Suite("Alerts marked as read")
struct ReadAlertsTests {
    private func alert(_ id: String, _ severity: HomeAlert.Severity = .warning) -> HomeAlert {
        HomeAlert(id: id, severity: severity, title: id, detail: "", systemImage: "exclamationmark.triangle")
    }

    @Test func aReadAlertLeavesHomeButStaysListed() {
        let alerts = [alert("drawer"), alert("food")]
        var marks = ReadAlerts()
        #expect(marks.unread(alerts).map(\.id) == ["drawer", "food"])
        marks.markRead(alerts[0])
        #expect(marks.unread(alerts).map(\.id) == ["food"])     // what Home shows
        #expect(marks.read(alerts).map(\.id) == ["drawer"])     // still on the Alerts screen
    }

    @Test func canBeMarkedUnreadAgain() {
        var marks = ReadAlerts()
        marks.markRead(alert("food"))
        marks.markUnread(alert("food"))
        #expect(marks.isEmpty)
        #expect(!marks.isRead(alert("food")))
    }

    @Test func aMoreSeriousAlertCountsAsNew() {
        var marks = ReadAlerts()
        marks.markRead(alert("drawer", .warning))                // "almost full", read
        #expect(!marks.isRead(alert("drawer", .critical)))       // now "full"
        marks.markRead(alert("drawer", .critical))
        #expect(marks.isRead(alert("drawer", .warning)))         // easing off does not bring it back
    }

    @Test func anAlertThatComesBackShowsAgain() {
        var marks = ReadAlerts()
        marks.markRead(alert("food"))
        marks.markRead(alert("drawer"))
        marks.forgetEnded(current: [alert("drawer")])            // the feeder was refilled
        #expect(marks.isRead(alert("drawer")))
        #expect(!marks.isRead(alert("food")))                    // low again later: back on Home
    }

    @Test func survivesBeingSaved() {
        var marks = ReadAlerts()
        marks.markRead(alert("lock-jammed", .critical))
        #expect(ReadAlerts(marks: marks.marks) == marks)
    }

    @Test func settingsNote() {
        let alerts = [alert("drawer"), alert("food")]
        var marks = ReadAlerts()
        #expect(marks.summary([]) == "None")
        #expect(marks.summary(alerts) == "2 new")
        marks.markRead(alerts[0])
        #expect(marks.summary(alerts) == "1 new · 1 read")
        marks.markRead(alerts[1])
        #expect(marks.summary(alerts) == "2 read")
    }
}

@Suite("Pet screens")
struct PetScreenTests {
    @Test("Food in eighths of a cup", arguments: [
        (0.0, "None"), (0.125, "⅛ cup"), (0.25, "¼ cup"), (0.5, "½ cup"), (0.75, "¾ cup"), (1.0, "1 cup"),
        (1.25, "1¼ cups"), (2.0, "2 cups"), (0.3, "0.30 cups"),
    ])
    func cups(value: Double, text: String) {
        #expect(PetFormat.cups(value) == text)
    }

    @Test func weight() {
        #expect(PetFormat.weight(14.65, unit: "lb") == "14.7 lb")   // rounded to a tenth
        #expect(PetFormat.weight(4.5, unit: "kg") == "4.5 kg")
        #expect(PetFormat.weight(10, unit: nil) == "10.0 lb")
    }

    @Test func settingChoicesInWords() {
        #expect(PetFormat.option("7", for: HouseConfig.litterRobotWaitTime) == "7 min")
        #expect(PetFormat.option("0.125", for: HouseConfig.feederMealSize) == "⅛ cup")
        #expect(PetFormat.option("auto", for: HouseConfig.litterRobotGlobeLight) == "Auto")
        #expect(PetFormat.option("unknown", for: HouseConfig.litterRobotPanelBrightness) == "Not set")
    }

    @Test func sleepMode() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        #expect(PetFormat.sleepMode(start: nil, end: nil) == "Off")
        let start = try #require(ISO8601DateFormatter.haDate("2026-11-30T23:00:00+00:00"))
        let end = try #require(ISO8601DateFormatter.haDate("2026-12-01T07:00:00+00:00"))
        let text = PetFormat.sleepMode(start: start, end: end, timeZone: utc)
        #expect(text.hasPrefix("11:00") && text.contains("–") && text.contains("7:00"))
    }

    @Test func hopper() {
        #expect(PetFormat.hopper("enabled").title == "Ready")
        #expect(!PetFormat.hopper("enabled").needsAttention)
        #expect(PetFormat.hopper("litter_low").title == "Litter low")
        #expect(PetFormat.hopper("jammed").needsAttention)
        #expect(PetFormat.hopper("motor_ot_amps").title == "Motor fault")
    }

    @Test func timesSayTheDayWhenItIsNotToday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try #require(ISO8601DateFormatter.haDate("2026-11-30T15:00:00+00:00"))
        func text(_ iso: String) throws -> String {
            PetFormat.time(try #require(ISO8601DateFormatter.haDate(iso)), now: now, calendar: calendar)
        }
        #expect(try !text("2026-11-30T13:42:00+00:00").contains(","))            // today: the time alone
        #expect(try text("2026-12-01T09:00:00+00:00").hasPrefix("Tomorrow, 9:00"))
        #expect(try text("2026-11-29T03:03:55+00:00").hasPrefix("Yesterday, 3:03"))
        #expect(try text("2026-11-20T09:00:00+00:00").hasPrefix("Nov 20, 9:00"))
    }

    @Test func readsTimesWithAndWithoutFractions() {
        #expect(ISO8601DateFormatter.haDate("2026-12-01T09:00:00+00:00") != nil)          // a timestamp sensor
        #expect(ISO8601DateFormatter.haDate("2026-11-30T13:42:00.123456+00:00") != nil)   // last_changed
        #expect(ISO8601DateFormatter.haDate("unknown") == nil)
    }

    @Test func countsVisitsAndCleanCycles() throws {
        let start = Date(timeIntervalSince1970: 1_796_000_000)
        func event(_ code: String, _ minutes: Double) throws -> ActivityItem {
            try #require(ActivityFeed.item(entityId: HouseConfig.litterRobotStatus, state: code,
                                           date: start.addingTimeInterval(minutes * 60)))
        }
        let day = LitterDay(events: [try event("cd", 0), try event("ccp", 7), try event("cd", 300), try event("ccp", 307),
                                     try event("df1", 310)])
        #expect(day.visits == 2)
        #expect(day.cleanCycles == 2)
        #expect(day.lastVisit == start.addingTimeInterval(300 * 60))
        #expect(LitterDay(events: []).lastVisit == nil)
    }

    /// A night as the Litter-Robot 4 really reports it: each cycle pauses partway and carries on, and
    /// the wait after a visit is only sometimes reported.
    @Test func oneLinePerVisitAndPerCleanCycle() {
        let codes = ["cd", "cst", "ccp", "csi", "ccp", "rdy",            // a visit, then its cycle
                     "cd", "ccp", "csi", "ccp", "csi", "ccp", "rdy",     // a visit with no wait reported, and two pauses
                     "ccp", "p", "ccp", "rdy"]                           // a cycle started and paused by hand
        let events: [[String: Any]] = codes.enumerated().map { index, code in
            ["entity_id": HouseConfig.litterRobotStatus, "state": code, "when": 1_796_000_000.0 + Double(index) * 60]
        }
        // Out of order on purpose: the lines must not depend on the order Home Assistant answers in.
        let day = LitterDay(events: ActivityFeed.items(fromLogbook: events.reversed()).items)
        #expect(day.visits == 2)
        #expect(day.cleanCycles == 3)
    }

    @Test func aCycleCarryingOnIsNotANewOne() {
        let now = Date()
        func line(_ state: String, after previous: String?) -> ActivityItem? {
            ActivityFeed.item(entityId: HouseConfig.litterRobotStatus, state: state, date: now, previous: previous)
        }
        #expect(line("ccp", after: "cd") != nil)
        #expect(line("ccp", after: "rdy") != nil)
        #expect(line("ccp", after: nil) != nil)      // nothing known before it: count it
        #expect(line("ccp", after: "csi") == nil)
        #expect(line("ccp", after: "p") == nil)
        #expect(line("cst", after: "cd") == nil)     // the detection already made the visit's line
    }

    @Test func whereTheDevicesAre() {
        #expect(RoomDevices.place(of: HouseConfig.litterRobot) == "Landing · Third Floor")
        #expect(RoomDevices.place(of: HouseConfig.feederFood) == "Dining Room · Parlor Floor")
        #expect(RoomDevices.place(of: "sensor.nothing") == nil)
    }
}

// MARK: - 3D model and small helpers

@Suite("3D model")
struct House3DModelTests {
    @Test func theGeneratedModelLoads() throws {
        let model = try #require(House3DModel.shared)
        #expect(model.boxes.count > 300)
        #expect(model.lines.count > 500)
        #expect(model.floors.map(\.id) == ["parlor", "bedroom", "top"])
    }

    /// Choosing a floor takes these away, so they must be the two end walls and nothing inside the house.
    @Test func streetAndRearWallsAreMarked() throws {
        let model = try #require(House3DModel.shared)
        let facades = model.boxes.filter(\.isFacade)
        #expect(facades.contains { $0.kind == "brick" })    // the street wall
        #expect(facades.contains { $0.kind == "glass" })    // and its windows
        let depth = model.footprint[3]
        #expect(facades.contains { max($0.a.y, $0.b.y) <= 0.01 })           // the rear wall
        #expect(facades.contains { min($0.a.y, $0.b.y) >= depth - 3 })      // the street wall
        for box in facades {
            #expect(!box.isPartyWall)
            #expect(!["floor", "partition", "chimney", "deck"].contains(box.kind))
            // Wholly behind the rear wall's inside face or wholly in front of the street wall's.
            #expect(max(box.a.y, box.b.y) <= 0.01 || min(box.a.y, box.b.y) >= depth - 3)
        }
        #expect(model.lines.contains { $0.isFacade })
        #expect(model.boxes.contains { !$0.isFacade && $0.kind == "partition" })
    }

    @Test func layersByHeight() throws {
        let model = try #require(House3DModel.shared)
        #expect(model.layer(ofHeight: 0) == 0)       // basement
        #expect(model.layer(ofHeight: 9) == 0)       // Parlor Floor
        #expect(model.layer(ofHeight: 19.5) == 1)   // Second Floor
        #expect(model.layer(ofHeight: 29.5) == 2)   // Third Floor
        #expect(model.layer(ofHeight: 39.5) == 3)    // roof
    }

    @Test func pointInRoom() throws {
        let (kitchen, _) = try #require(HouseLayout.room(id: "kitchen"))
        let outline = kitchen.points.map { SIMD2(Float($0.x), Float($0.y)) }
        #expect(PlanGeometry.contains([16, 27], in: outline))
        #expect(!PlanGeometry.contains([9, 24], in: outline))     // the Entry Closet, cut out of the Kitchen's corner
    }

    @Test func triangulatesAnLShapedRoom() throws {
        let (kitchen, _) = try #require(HouseLayout.room(id: "kitchen"))
        let outline = kitchen.points.map { SIMD2(Float($0.x), Float($0.y)) }
        let indices = PlanGeometry.triangulate(outline)
        #expect(indices.count == (outline.count - 2) * 3)
    }
}

@Suite("Avatars")
struct AvatarTests {
    @Test func initials() {
        #expect(Avatar.initials("Robin") == "R")
        #expect(Avatar.initials("Robin Hale") == "R")
        #expect(Avatar.initials("Person 2") == "P2")
    }
}

// MARK: - Shades

/// A shade by where it is: "Primary Bedroom · Middle".
private func shade(_ place: String) -> Shade {
    guard let shade = HouseConfig.shades.first(where: { $0.place == place }) else { fatalError("No shade at \(place)") }
    return shade
}

@Suite("Shades")
struct ShadeTests {
    private let left = shade("Primary Bedroom · Left"), middle = shade("Primary Bedroom · Middle"),
                right = shade("Primary Bedroom · Right")

    private func reading(_ state: String, _ position: Int? = nil) -> ShadeReading {
        ShadeReading(EntityState(entityId: "cover.x", state: state,
                                 attributes: position.map { ["current_position": $0] } ?? [:]))
    }

    @Test func sevenShadesInThreeRooms() {
        #expect(HouseConfig.shades.map(\.place) == ["Guest Bedroom · Left", "Guest Bedroom · Right",
                                                    "Primary Bedroom · Left", "Primary Bedroom · Middle",
                                                    "Primary Bedroom · Right", "Office · Left", "Office · Right"])
        #expect(Set(HouseConfig.shades.map(\.id)).count == 7)
        // House order: the rooms with shades, floor by floor, for the Home card.
        #expect(ShadeFloors.rooms.map(\.id) == ["guest_bedroom", "primary_bedroom", "office"])
        #expect(left.title == "Left Window")
        #expect(left.fullName == "Primary Bedroom Left shade")
    }

    @Test func aMatterShadesEntitiesShareOneName() {
        let shade = Shade.matter("study_blind", room: "office", name: "Left")
        #expect(shade.id == "cover.study_blind")
        #expect(shade.battery == "sensor.study_blind_battery")
        #expect(shade.batteryLow == "binary_sensor.study_blind_battery")
        #expect(shade.chargeState == "sensor.study_blind_battery_charge_state")
    }

    @Test func readsThePosition() {
        #expect(reading("open", 65).position == 65)
        #expect(reading("open", 65).text == "65% open")
        #expect(reading("closed", 0).text == "Closed")
        #expect(reading("open", 100).text == "Open")
        // Without a reported position, open and closed mean all the way.
        #expect(reading("open").position == 100)
        #expect(reading("closed").position == 0)
        #expect(reading("open", 140).position == 100)
    }

    @Test func movingAndOffline() {
        #expect(reading("closing", 62).detail == "Closing · 62% open")
        #expect(reading("opening", 10).motion == .opening)
        #expect(reading("unavailable").isAvailable == false)
        #expect(reading("unavailable").text == "Not responding")
        #expect(ShadeReading(nil).isAvailable == false)
        #expect(reading("unknown").isAvailable)
        #expect(reading("unknown").position == nil)
    }

    @Test func openMeansAnyAmountOpen() {
        #expect(reading("open", 1).isOpen)
        #expect(!reading("closed", 0).isOpen)
    }

    @Test func roomSummaries() {
        #expect(ShadeRules.roomSummary([(left, reading("open", 65)), (middle, reading("closing", 40))])
                == "Left 65% · Middle closing")
        #expect(ShadeRules.roomSummary([(left, reading("closed", 0)), (middle, reading("closed", 0))]) == "Both closed")
        #expect(ShadeRules.roomSummary([(left, reading("open")), (middle, reading("open")), (right, reading("open"))]) == "All open")
        #expect(ShadeRules.roomSummary([(left, reading("open", 30))]) == "30% open")
        #expect(ShadeRules.roomSummary([(left, reading("open", 50)), (middle, reading("open", 50))]) == "Both 50%")
        #expect(ShadeRules.roomSummary([(left, reading("closing", 50)), (middle, reading("closing", 20))]) == "Both closing")
        #expect(ShadeRules.roomSummary([(left, reading("unavailable"))]) == "Not responding")
        #expect(ShadeRules.roomSummary([(left, reading("open")), (middle, reading("unavailable"))]) == "Left open · Middle offline")
    }

    @Test func countSummaries() {
        #expect(ShadeRules.countSummary([reading("open"), reading("open", 40)]) == "All open")
        #expect(ShadeRules.countSummary([reading("closed"), reading("closed")]) == "All closed")
        #expect(ShadeRules.countSummary([reading("open"), reading("closed"), reading("closed")]) == "1 open · 2 closed")
        #expect(ShadeRules.countSummary([reading("open"), reading("closing", 50), reading("unavailable")])
                == "1 open · 1 closing · 1 not responding")
    }

    @Test func commandsSkipShadesThatAreNotResponding() {
        let targets = ShadeRules.targets([(left, reading("open")), (middle, reading("unavailable")), (right, reading("closed"))])
        #expect(targets == [left.id, right.id])
        #expect(ShadeRules.targets([(left, reading("unavailable"))]).isEmpty)
    }

    @Test func batteries() {
        #expect(ShadeBattery(level: 19, saysLow: false, isCharging: false).isLow)
        #expect(!ShadeBattery(level: 20, saysLow: false, isCharging: false).isLow)
        #expect(ShadeBattery(level: 50, saysLow: true, isCharging: false).isLow)
        #expect(!ShadeBattery(level: 9, saysLow: true, isCharging: true).isLow)
        #expect(ShadeBattery(level: 9, saysLow: false, isCharging: false).systemImage == "battery.0percent")
        #expect(ShadeBattery(level: 71, saysLow: false, isCharging: false).systemImage == "battery.75percent")
        #expect(ShadeBattery(level: 95, saysLow: false, isCharging: false).systemImage == "battery.100percent")
        #expect(ShadeBattery(level: 40, saysLow: false, isCharging: true).status == "Charging")
        #expect(ShadeBattery(level: nil, saysLow: false, isCharging: false).text == "No reading")
    }

    @Test func lastChargedFromTheLogbook() {
        let events: [[String: Any]] = [
            ["entity_id": left.chargeState, "state": "charging", "when": 1_000.0],
            ["entity_id": left.chargeState, "state": "full_charge", "when": 2_000.0],
            ["entity_id": left.chargeState, "state": "not_charging", "when": 3_000.0],
            ["entity_id": middle.chargeState, "state": "charging", "when": 9_000.0],
        ]
        #expect(ShadeRules.lastCharged(fromLogbook: events, chargeState: left.chargeState) == Date(timeIntervalSince1970: 2_000))
        #expect(ShadeRules.lastCharged(fromLogbook: events, chargeState: right.chargeState) == nil)
    }

    @Test func draggingTheWindow() {
        #expect(ShadeRules.position(atY: 20, top: 20, bottom: 220) == 100)
        #expect(ShadeRules.position(atY: 220, top: 20, bottom: 220) == 0)
        #expect(ShadeRules.position(atY: 120, top: 20, bottom: 220) == 50)
        #expect(ShadeRules.position(atY: -40, top: 20, bottom: 220) == 100)
        #expect(ShadeRules.position(atY: 400, top: 20, bottom: 220) == 0)
    }

    @Test func activityLines() {
        let now = Date()
        #expect(ActivityFeed.item(entityId: left.id, state: "closed", date: now)?.title == "Primary Bedroom Left shade closed")
        #expect(ActivityFeed.item(entityId: left.id, state: "open", date: now)?.title == "Primary Bedroom Left shade opened")
        #expect(ActivityFeed.item(entityId: left.id, state: "open", attributes: ["current_position": 40], date: now)?.title
                == "Primary Bedroom Left shade set to 40%")
        #expect(ActivityFeed.item(entityId: left.id, state: "open", date: now, previous: "closing")?.title
                == "Primary Bedroom Left shade lowered partway")
        #expect(ActivityFeed.item(entityId: left.id, state: "closing", date: now) == nil)
        #expect(ActivityFeed.item(entityId: left.batteryLow, state: "on", date: now)?.kind == .shades)
        #expect(ActivityFeed.item(entityId: left.batteryLow, state: "off", date: now) == nil)
        #expect(ActivityFeed.entityIds.contains(left.id))
    }
}

// Who's home and the front door's arrivals are worked out in Home Assistant now, and tested there
// (homeassistant/tests). The app's reading of them is in PresenceTests.swift.

@Suite("Routines")
struct RoutineTests {
    // The scripts made in Home Assistant, which the buttons have to name exactly.
    @Test func blindsRoutinesNameTheScriptsInHomeAssistant() {
        let blinds = HouseConfig.scenes.filter { $0.blinds != nil }
        #expect(blinds.map(\.id) == [
            "script.open_primary_bedroom_blinds", "script.close_primary_bedroom_blinds",
            "script.open_office_blinds", "script.close_office_blinds",
            "script.open_guest_bedroom_blinds", "script.close_guest_bedroom_blinds",
        ])
        #expect(blinds.first?.name == "Open Primary Bedroom Blinds")
        #expect(blinds.last?.name == "Close Guest Bedroom Blinds")
        // Every room with a blinds routine has shades the app knows about.
        #expect(blinds.allSatisfy { scene in HouseConfig.shades.contains { $0.room == scene.blinds?.room } })
    }

    @Test func blindsAreFloorByFloorWithOpenBeforeClose() {
        #expect(Routines.blinds.map(\.buttonTitle) == [
            "Open Guest Bedroom", "Close Guest Bedroom",
            "Open Primary Bedroom", "Close Primary Bedroom",
            "Open Office", "Close Office",
        ])
        #expect(Routines.house.map(\.buttonTitle) == ["Arrive Home", "Leave Home", "Good Night", "Movie Night"])
    }

    // The scripts made in Home Assistant, which move the TV mount.
    @Test func tvRoutinesNameTheScriptsInHomeAssistant() {
        #expect(Routines.tv.map(\.id) == ["script.living_room_tv_down", "script.living_room_tv_up"])
        #expect(Routines.tv.map(\.name) == ["Living Room TV Down", "Living Room TV Up"])
        #expect(Routines.tv.map(\.buttonTitle) == ["Living Room TV Down", "Living Room TV Up"])
        #expect(Routines.house.allSatisfy { $0.tv == nil })
    }

    @Test func homeKeepsTheRoutinesHiddenSoNewOnesShow() {
        // Nothing chosen yet: every routine shows.
        #expect(Routines.hidden(from: "").isEmpty)
        var stored = Routines.toggling("scene.movie_night", in: "")
        stored = Routines.toggling("script.open_office_blinds", in: stored)
        #expect(Routines.hidden(from: stored) == ["scene.movie_night", "script.open_office_blinds"])
        // Tapping again shows it on Home again.
        stored = Routines.toggling("scene.movie_night", in: stored)
        #expect(Routines.hidden(from: stored) == ["script.open_office_blinds"])
        #expect(Routines.toggling("script.open_office_blinds", in: stored).isEmpty)
    }
}
