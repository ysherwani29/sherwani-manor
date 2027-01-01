import Foundation
import Testing
@testable import SherwaniManor

/// The house's six units with made-up readings.
private func house(_ readings: [String: ClimateReading]) -> [ClimateState] {
    HouseConfig.climateUnits.map { ($0, readings[$0.id] ?? ClimateReading(link: .none)) }
}

private func unit(_ id: String) -> ClimateUnit { HouseConfig.climateUnits.first { $0.id == id }! }

private func on(_ mode: ClimateMode, _ current: Int, _ target: Int, running: Bool = false) -> ClimateReading {
    ClimateReading(link: .connected, mode: mode, current: current, target: target, isRunning: running)
}

private func off(_ current: Int = 66) -> ClimateReading { ClimateReading(link: .connected, mode: .off, current: current) }

struct ClimateReadingTests {
    /// The Office as Home Assistant reports it.
    @Test func readsTheOfficeController() {
        let reading = ClimateReading(EntityState(entityId: "climate.office", state: "heat", attributes: [
            "current_temperature": 66.2, "temperature": 62.6, "hvac_action": "idle", "fan_mode": "auto"]))
        #expect(reading.isConnected && reading.isOn && !reading.isRunning)
        #expect(reading.mode == .heat)
        #expect(reading.current == 66)
        #expect(reading.target == 63)
        #expect(reading.fan == "auto")
    }

    /// The unit keeps half degrees Celsius. Every target the app sends must read back as itself, or
    /// the app would say the house didn't take it.
    @Test(arguments: ClimateRules.range) func targetsSurviveCelsius(_ target: Int) {
        let celsius = ((Double(target) - 32) * 5 / 9 * 2).rounded() / 2
        let back = ((celsius * 9 / 5 + 32) * 10).rounded() / 10
        let reading = ClimateReading(EntityState(entityId: "climate.x", state: "heat", attributes: ["temperature": back]))
        #expect(reading.target == target)
    }

    @Test func noControllerIsNotALostOne() {
        #expect(ClimateReading(nil as EntityState?).link == .none)
        let when = Date(timeIntervalSince1970: 1000)
        let lost = ClimateReading(EntityState(entityId: "climate.x", state: "unavailable", lastChanged: when))
        #expect(lost.link == .lost && lost.lostAt == when && lost.current == nil)
        #expect(ClimateReading(EntityState(entityId: "climate.x", state: "unknown")).link == .lost)
    }

    @Test func modesOnlyTheWallSets() {
        #expect(ClimateMode("fan_only").title == "Fan only")
        #expect(ClimateMode("dry") == .other("Dry"))
    }
}

struct ClimateRulesTests {
    @Test func everyUnitsRoomsExistOnOneFloor() {
        #expect(HouseConfig.climateUnits.count == 6)
        for unit in HouseConfig.climateUnits {
            let floors = Set(unit.rooms.map { HouseLayout.room(id: $0)?.1.id })
            #expect(floors.count == 1 && !floors.contains(nil), "\(unit.id)")
        }
        let rooms = HouseConfig.climateUnits.flatMap(\.rooms)
        #expect(Set(rooms).count == rooms.count)
    }

    @Test func theHouseFollowsTheUnitsThatAreOn() {
        #expect(ClimateRules.houseMode([off(), off()]) == .off)
        #expect(ClimateRules.houseMode([off(), on(.cool, 75, 74)]) == .cool)
        #expect(ClimateRules.houseMode([on(.heat, 68, 70), on(.heat, 68, 70), on(.cool, 75, 74)]) == .heat)
        #expect(ClimateRules.houseMode([ClimateReading(link: .lost), ClimateReading(link: .none)]) == .off)
    }

    /// A unit whose fan runs while it neither heats nor cools.
    @Test func onlyFansIsNotOff() {
        let fan = ClimateReading(EntityState(entityId: "climate.x", state: "fan_only", attributes: [
            "current_temperature": 72.5, "temperature": 70.7, "hvac_action": "fan", "fan_mode": "auto"]))
        #expect(fan.isOn && !fan.hasTarget && !fan.isRunning)
        #expect(ClimateRules.wallMode([fan, off()]) == "Fan only")
        #expect(ClimateRules.wallMode([fan, on(.heat, 68, 70)]) == nil)
        #expect(ClimateRules.wallMode([off()]) == nil)
        #expect(ClimateRules.houseLine([(unit("office"), fan)]) == "Fan only")
        #expect(ClimateRules.line(fan, house: .off) == "Fan only")
        // Off stops the fans, and Heat takes them along.
        let states = house(["office": fan, "playroom_studio": fan])
        #expect(ClimateRules.orders(for: .off, states: states, memory: ClimateMemory()).count == 2)
        #expect(ClimateRules.orders(for: .heat, states: states, memory: ClimateMemory()).allSatisfy { $0.mode == .heat })
    }

    @Test func aRoomInOneLine() {
        #expect(ClimateRules.line(on(.heat, 68, 70, running: true), house: .heat) == "Heating to 70°")
        #expect(ClimateRules.line(on(.cool, 76, 74, running: true), house: .cool) == "Cooling to 74°")
        #expect(ClimateRules.line(on(.heat, 70, 70), house: .heat) == "Set to 70°")
        #expect(ClimateRules.line(off(), house: .heat) == "Off")
        #expect(!ClimateRules.isWrong(off(), house: .heat) && !ClimateRules.isWrong(on(.heat, 70, 70), house: .heat))
    }

    @Test func aRoomInTrouble() {
        let stuck = on(.heat, 66, 70, running: true)
        #expect(ClimateRules.line(stuck, isStuck: true, house: .heat) == "Not warming up")
        #expect(ClimateRules.line(on(.cool, 80, 74), isStuck: true, house: .cool) == "Not cooling down")
        #expect(ClimateRules.line(ClimateReading(link: .lost), house: .heat) == "Not responding")
        #expect(ClimateRules.line(on(.cool, 70, 74), house: .heat) == "Set to Cool")
        for (reading, isStuck) in [(stuck, true), (ClimateReading(link: .lost), false), (on(.cool, 70, 74), false)] {
            #expect(ClimateRules.isWrong(reading, isStuck: isStuck, house: .heat))
        }
        // Turned off since it was found to be getting nowhere.
        #expect(ClimateRules.line(off(), isStuck: true, house: .heat) == "Off")
        #expect(!ClimateRules.isWrong(off(), isStuck: true, house: .heat))
    }

    @Test func theHouseOnHome() {
        let running = on(.heat, 69, 70, running: true)
        #expect(ClimateRules.houseLine(house(["kitchen": running, "office": running, "playroom_studio": off()])) == "Heating 2 rooms")
        #expect(ClimateRules.houseLine(house(["office": running, "kitchen": on(.heat, 70, 70)])) == "Heating the Office")
        #expect(ClimateRules.houseLine(house(["office": on(.heat, 70, 70)])) == "At temperature")
        #expect(ClimateRules.houseLine(house(["office": off(), "kitchen": off()])) == "Off")
        #expect(ClimateRules.span([69, 66, 70]) == "66–70°")
        #expect(ClimateRules.span([69]) == "69°")
        #expect(ClimateRules.span([]) == nil)
    }

    // MARK: Switching the house

    @Test func switchingToCoolPutsEachCoolingTargetBack() {
        var memory = ClimateMemory()
        memory.cool = ["office": 73, "kitchen": 85]
        memory.keptOff = ["playroom_studio"]
        let states = house(["kitchen": on(.heat, 70, 70), "office": on(.heat, 69, 70), "guest_bedroom": on(.heat, 69, 69),
                            "playroom_studio": off(), "primary_bedroom": ClimateReading(link: .lost)])
        let orders = ClimateRules.orders(for: .cool, states: states, memory: memory)
        #expect(orders == [
            .init(unit: unit("kitchen"), mode: .cool, target: 78),   // held to the app's limits
            .init(unit: unit("guest_bedroom"), mode: .cool, target: ClimateRules.usualCool),
            .init(unit: unit("office"), mode: .cool, target: 73),
        ])
    }

    @Test func neverAsksForHeatAndCoolingTogether() {
        let states = house(["kitchen": on(.cool, 70, 70), "office": on(.heat, 69, 70), "playroom_studio": on(.other("Auto"), 69, 70)])
        for mode in [ClimateMode.heat, .cool] {
            let orders = ClimateRules.orders(for: mode, states: states, memory: ClimateMemory())
            #expect(orders.allSatisfy { $0.mode == mode })
            // With what already agrees, every unit that is on ends up the same way.
            let after = states.filter(\.reading.isOn).map { state in orders.first { $0.unit == state.unit }?.mode ?? state.reading.mode }
            #expect(after.allSatisfy { $0 == mode })
        }
    }

    @Test func offAndOnAgain() {
        var memory = ClimateMemory()
        let before = house(["kitchen": on(.heat, 70, 70), "office": on(.heat, 69, 71), "playroom_studio": off()])
        memory.learn(before)
        #expect(ClimateRules.orders(for: .off, states: before, memory: memory).map(\.unit.id) == ["kitchen", "office"])
        // The house off teaches nothing: the units come back as they were, and the one kept off stays off.
        let after = house(["kitchen": off(), "office": off(), "playroom_studio": off()])
        memory.learn(after)
        #expect(ClimateRules.orders(for: .heat, states: after, memory: memory) == [
            .init(unit: unit("kitchen"), mode: .heat, target: 70), .init(unit: unit("office"), mode: .heat, target: 71)])
        // With every unit kept off, asking the house to heat turns them all on rather than doing nothing.
        memory.keptOff = ["kitchen", "office", "playroom_studio"]
        #expect(ClimateRules.orders(for: .heat, states: after, memory: memory).count == 3)
    }

    /// One room turned on while the house is off is on alone, and the others still come on with the house.
    @Test func oneRoomOnFromOffKeepsNoneOff() {
        var memory = ClimateMemory()
        memory.learn(house(["kitchen": on(.cool, 74, 74), "office": on(.cool, 74, 73), "playroom_studio": off()]))
        memory.learn(house(["kitchen": off(), "office": off(), "playroom_studio": off()]))
        #expect(memory.lastMode == .cool)
        let alone = house(["kitchen": off(), "office": on(.cool, 74, 73), "playroom_studio": off()])
        memory.learn(alone)
        #expect(memory.keptOff == ["playroom_studio"])
        // Choosing Cool again brings the rest on.
        #expect(ClimateRules.orders(for: .cool, states: alone, memory: memory) == [.init(unit: unit("kitchen"), mode: .cool, target: 74)])
        // One turned off while others stay on was turned off on its own.
        memory.learn(house(["kitchen": on(.cool, 74, 74), "office": on(.cool, 74, 73), "playroom_studio": off()]))
        memory.learn(house(["kitchen": off(), "office": on(.cool, 74, 73), "playroom_studio": off()]))
        #expect(memory.keptOff == ["playroom_studio", "kitchen"])
    }

    /// What a phone stored before the app remembered the last mode still reads.
    @Test func readsAnOlderMemory() throws {
        let stored = Data(#"{"heat":{"office":71},"cool":{},"keptOff":["kitchen"]}"#.utf8)
        let memory = try JSONDecoder().decode(ClimateMemory.self, from: stored)
        #expect(memory.heat == ["office": 71] && memory.keptOff == ["kitchen"] && memory.lastMode == .heat)
    }

    @Test func memoryKeepsHeatAndCoolApart() throws {
        var memory = ClimateMemory()
        memory.learn(house(["office": on(.heat, 69, 70)]))
        memory.learn(house(["office": on(.cool, 76, 73)]))
        #expect(memory.target(for: "office", mode: .heat) == 70)
        #expect(memory.target(for: "office", mode: .cool) == 73)
        #expect(try JSONDecoder().decode(ClimateMemory.self, from: JSONEncoder().encode(memory)) == memory)
    }

    // MARK: Trouble

    private func samples(_ values: [(minutesAgo: Double, current: Double, target: Double)], mode: ClimateMode = .heat,
                         now: Date) -> [ClimateRules.Sample] {
        values.map { .init(date: now.addingTimeInterval(-$0.minutesAgo * 60), mode: mode, current: $0.current, target: $0.target) }
    }

    @Test func notWarmingUp() {
        let now = Date()
        #expect(ClimateRules.isStuck(samples([(60, 66, 70), (20, 66.2, 70)], now: now), now: now))
        // Getting warmer, close enough, asked only lately, or not known for long enough.
        #expect(!ClimateRules.isStuck(samples([(60, 65, 70), (20, 67, 70)], now: now), now: now))
        #expect(!ClimateRules.isStuck(samples([(60, 69, 70)], now: now), now: now))
        #expect(!ClimateRules.isStuck(samples([(60, 66, 66), (20, 66, 70)], now: now), now: now))
        #expect(!ClimateRules.isStuck(samples([(20, 66, 70)], now: now), now: now))
        #expect(!ClimateRules.isStuck([], now: now))
        #expect(ClimateRules.isStuck(samples([(50, 80, 74)], mode: .cool, now: now), now: now))
        // Out of reach for part of the time says nothing.
        var gap = samples([(60, 66, 70), (30, 66, 70), (10, 66, 70)], now: now)
        gap[1].isKnown = false
        #expect(!ClimateRules.isStuck(gap, now: now))
    }

    @Test func readsHistory() {
        let rows: [[String: Any]] = [["s": "heat", "lu": 100.0, "a": ["current_temperature": 66.2, "temperature": 70]],
                                     ["s": "unavailable", "lu": 200.0, "a": [:]]]
        let samples = ClimateRules.samples(fromHistory: rows)
        #expect(samples.count == 2)
        #expect(samples[0].current == 66.2 && samples[0].target == 70 && samples[0].isKnown)
        #expect(!samples[1].isKnown)
    }

    @Test func troubleInWords() {
        let states = house(["kitchen": on(.heat, 66, 70), "dining_living": on(.heat, 68, 70), "office": ClimateReading(link: .lost, lostAt: Date()),
                            "playroom_studio": on(.cool, 70, 74)])
        let troubles = ClimateRules.troubles(states, stuck: ["kitchen"], house: .heat) { _ in "at 2:14 PM" }
        #expect(troubles.map(\.title) == ["The Kitchen isn't warming up", "The Office isn't responding", "The Playroom & Studio is set to Cool"])
        #expect(troubles[0].detail.contains("another unit"))
        #expect(troubles[1].detail == "The house lost touch with this room at 2:14 PM. The thermostat on the wall still works.")
        #expect(ClimateRules.troubles(house([:]), stuck: [], house: .off) { _ in "" }.isEmpty)
    }

    @Test func anOfflineControllerIsAnAlertAndAMissingOneIsNot() {
        let office = unit("office").entityId!
        let lost = AlertRules.alerts(state: { $0 == office ? EntityState(entityId: $0, state: "unavailable") : nil })
        #expect(lost.contains { $0.title == "Office climate offline" })
        #expect(!AlertRules.alerts(state: { _ in nil }).contains { $0.title.contains("climate") })
    }
}

struct ClimateActivityTests {
    private let start = Date(timeIntervalSince1970: 1_798_600_000)
    private func item(_ id: String, _ old: ClimateReading, _ new: ClimateReading, after seconds: Double) -> ActivityItem? {
        ActivityFeed.climateItem(unit(id), from: old, to: new, date: start.addingTimeInterval(seconds))
    }

    @Test func lines() {
        #expect(item("office", on(.heat, 69, 68), on(.heat, 69, 70), after: 0)?.title == "Office set to 70°")
        #expect(item("office", off(), on(.heat, 69, 70), after: 0)?.title == "Office switched to Heat")
        #expect(item("office", on(.heat, 69, 70), off(), after: 0)?.title == "Office turned off")
        // The room warming, and a controller coming back, are not worth a line.
        #expect(item("office", on(.heat, 68, 70), on(.heat, 69, 70), after: 0) == nil)
        #expect(item("office", ClimateReading(link: .lost), on(.heat, 69, 70), after: 0) == nil)
    }

    @Test func aHouseSwitchIsOneLine() {
        let items = ["kitchen", "office", "guest_bedroom"].enumerated().compactMap { index, id in
            item(id, on(.heat, 70, 70), on(.cool, 70, 74), after: Double(index) * 2)
        } + [item("office", on(.cool, 70, 74), on(.cool, 70, 73), after: 6)].compactMap { $0 }
        let folded = ActivityFeed.foldingClimate(items)
        #expect(folded.map(\.title) == ["House switched to Cool"])
        #expect(folded.first?.detail == "Kitchen, Office, Guest Bedroom")
        // The same whether folded at once or as each arrives.
        #expect(items.reduce([]) { ActivityFeed.foldingClimate([$1] + $0) } == folded)
    }

    @Test func aRunOfTapsIsItsLast() {
        let items = [(68, 69, 0.0), (69, 70, 10), (70, 71, 20), (71, 70, 600)].compactMap { from, to, at in
            item("office", on(.heat, 66, from), on(.heat, 66, to), after: at)
        }
        #expect(ActivityFeed.foldingClimate(items).map(\.title) == ["Office set to 70°", "Office set to 71°"])
    }

    @Test func fromHistory() {
        func row(_ state: String, _ at: Double, _ target: Double?) -> [String: Any] {
            ["s": state, "lu": at, "a": target.map { ["temperature": $0] } ?? [:]]
        }
        let items = ActivityFeed.climateItems(fromHistory: ["climate.office": [
            row("heat", 0, 62.6), row("heat", 10, 63), row("heat", 11, 62.6), row("unavailable", 500, nil),
            row("heat", 900, 62.6), row("heat", 1500, 69.8), row("off", 3000, 69.8),
        ]])
        #expect(items.map(\.title) == ["Office turned off", "Office set to 70°"])
    }
}

struct ClimateVoiceTests {
    private func plan(_ said: String, mode: ClimateMode = .heat, here: String? = "office") -> DemoVoice.Plan {
        let readings = Dictionary(uniqueKeysWithValues: HouseConfig.climateUnits.map { ($0.id, mode == .off ? off() : on(mode, 67, 68)) })
        return DemoVoice.answer(said, house: DemoVoice.House(
            frontDoorLocked: true, frontDoorOpen: false, people: [("Robin", "office")], othersHome: 0,
            shades: HouseConfig.shades.map { ($0, 100) }, openings: [], alarm: "disarmed", autoBypass: false,
            here: here, weather: ("sunny", 34), climate: house(readings), climateMode: mode))
    }

    @Test func setsOneRoom() {
        let plan = plan("Set the Primary Bedroom to 66 for tonight")
        #expect(plan.reply.speech == "The Primary Bedroom is set to 66°. It's 67° there now. It stays there until it's changed.")
        #expect(plan.commands == [.climate("primary_bedroom", .init(mode: .heat, target: 66))])
        #expect(plan.reply.climateBefore == ["primary_bedroom": .init(mode: .heat, target: 68)])
        #expect(plan.reply.canUndo && plan.reply.card == .climate)
    }

    @Test func asksOneRoom() {
        #expect(plan("How warm is the living room?").reply.speech == "It's 67° in the Living Room.")
        #expect(plan("How cold is it in here?").reply.speech == "It's 67° in the Office.")
        #expect(plan("How cold is it outside?").reply.speech.hasPrefix("It's 34°"))
    }

    @Test func staysWithinTheLimits() {
        #expect(plan("Set the office to 85").commands.isEmpty)
        #expect(plan("Set the office to 70", mode: .off).commands.isEmpty)
    }

    @Test func leavesOtherWordsAlone() {
        #expect(plan("Set the office blinds to 50 percent").reply.card == .shades)
        #expect(plan("Turn the heat off").reply.notUnderstood)
        #expect(plan("Turn off the heat in the playroom").commands == [.climate("playroom_studio", .init(mode: .off, target: nil))])
    }

    @Test func readsAssistsReply() {
        let reply = VoiceReply(intentOutput: ["response": [
            "response_type": "action_done", "speech": ["plain": ["speech": "Temperature set"]],
            "data": ["success": [["name": "Controller", "type": "entity", "id": "climate.office"]]]]])
        #expect(reply?.card == .climate)
    }
}

/// The store in demo mode, which acts the units out.
@MainActor struct ClimateStoreTests {
    private func demo() -> HomeStore {
        let store = HomeStore()
        store.setDemoMode(true)
        return store
    }

    private func settled(_ done: () -> Bool) async {
        for _ in 0..<60 where !done() { try? await Task.sleep(for: .milliseconds(100)) }
    }

    @Test func tapsShowAtOnceAndArriveAsOne() async {
        let was = UserDefaults.standard.bool(forKey: Preference.demoMode)
        defer { UserDefaults.standard.set(was, forKey: Preference.demoMode) }
        let store = demo()
        let office = unit("office")
        #expect(store.climateMode == .heat && store.hasClimate)
        #expect(store.reading(office).target == 70)
        for target in 71...73 { store.setTarget(office, to: target) }
        #expect(store.reading(office).target == 73)
        #expect(ClimateReading(store.state(office.demoEntityId)).target == 70)
        await settled { ClimateReading(store.state(office.demoEntityId)).target == 73 }
        #expect(ClimateReading(store.state(office.demoEntityId)).target == 73)
        store.setTarget(office, to: 90)
        #expect(store.reading(office).target == 78)
        #expect(store.climateProblem == nil)

        // The whole house to cooling and back: the Playroom & Studio stays off, and the Office gets
        // each of its temperatures back.
        store.setClimateMode(.cool)
        await settled { ClimateReading(store.state(office.demoEntityId)).mode == .cool }
        #expect(store.climateMode == .cool)
        #expect(store.reading(office).target == 74)
        #expect(!store.reading(unit("playroom_studio")).isOn)
        store.setClimateMode(.heat)
        await settled { ClimateReading(store.state(office.demoEntityId)).mode == .heat }
        #expect(store.reading(office).target == 78)
    }
    /// With the house off, a room comes on alone in the mode the house was last in.
    @Test func oneRoomOnWhileTheHouseIsOff() async {
        let was = UserDefaults.standard.bool(forKey: Preference.demoMode)
        defer { UserDefaults.standard.set(was, forKey: Preference.demoMode) }
        let store = demo()
        let office = unit("office"), kitchen = unit("kitchen")
        store.setClimateMode(.cool)
        await settled { ClimateReading(store.state(kitchen.demoEntityId)).mode == .cool }
        store.setClimateMode(.off)
        await settled { ClimateReading(store.state(kitchen.demoEntityId)).mode == .off }
        #expect(store.climateMode == .off)
        store.setClimate(office, on: true)
        #expect(store.reading(office).mode == .cool && store.reading(office).target == 74)
        #expect(!store.reading(kitchen).isOn)
        await settled { ClimateReading(store.state(office.demoEntityId)).mode == .cool }
        // Cool again brings back the rest, but for the Playroom & Studio, which was off before.
        store.setClimateMode(.cool)
        #expect(store.reading(kitchen).mode == .cool)
        #expect(!store.reading(unit("playroom_studio")).isOn)
        #expect(store.climateProblem == nil)
    }

    /// A target lowered past the room's temperature doesn't claim to be heating to it.
    @Test func loweringTheTargetStopsTheHeat() {
        let was = UserDefaults.standard.bool(forKey: Preference.demoMode)
        defer { UserDefaults.standard.set(was, forKey: Preference.demoMode) }
        let store = demo()
        let office = unit("office")
        #expect(store.reading(office).isRunning)
        store.setTarget(office, to: 66)
        #expect(!store.reading(office).isRunning)
    }
}
