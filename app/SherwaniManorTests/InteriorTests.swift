import Foundation
import RealityKit
import Testing
@testable import SherwaniManor

@Suite("Furnished cutaways")
struct InteriorTests {
    @Test(arguments: HouseLayout.floors.map(\.id))
    func bundledGeometryFollowsPlan(_ id: String) throws {
        let model = try InteriorModel.load(floorID: id)
        let floor = try #require(HouseLayout.floors.first { $0.id == id })
        let rooms = Set(HouseLayout.listedRooms(on: floor).map(\.id))
        #expect(Set(model.parts.filter { $0.kind == .floor }.map(\.roomID)) == rooms)
        #expect(!model.colors.isEmpty)
        for part in model.parts {
            #expect(rooms.contains(part.roomID))
            #expect(part.vertices.count.isMultiple(of: 20))
            #expect(part.indices.count.isMultiple(of: 6))
            let maxIndex = part.indices.withUnsafeBytes { $0.bindMemory(to: UInt16.self).max() }
            #expect(Int(try #require(maxIndex)) < part.vertices.count / 20)
            #expect(simd_reduce_min(part.hi - part.lo) >= 0)
        }
    }

    @Test func parlorMatchesFacade() throws {
        let model = try InteriorModel.load(floorID: "parlor")
        let door = try #require(model.parts.first { $0.kind == .door })
        #expect(abs(door.origin.z - Float(HouseLayout.depth)) < 0.001)
        let floor = try #require(model.parts.first { $0.room == "living_room" && $0.kind == .floor })
        #expect(abs(floor.hi.x - Float(HouseLayout.width)) < 0.001)
    }

    @Test func tvUsesMostRecentCommand() {
        let early = Date(timeIntervalSince1970: 100)
        let late = early.addingTimeInterval(10)
        #expect(ParlorReadings().loweredTV == nil)
        #expect(ParlorReadings(lastLower: early, lastRaise: early).loweredTV == nil)
        #expect(ParlorReadings(lastLower: late).loweredTV == true)
        #expect(ParlorReadings(lastLower: early, lastRaise: late).loweredTV == false)
        #expect(ParlorReadings(lastLower: late, lastRaise: early).loweredTV == true)
    }

    @Test func maticIsOnItsDockOnlyWhenHomeAssistantSaysSo() {
        #expect(MaticStatus(state: "docked").isDocked == true)
        for out in ["cleaning", "returning", "paused", "idle"] { #expect(MaticStatus(state: out).isDocked == false) }
        #expect(MaticStatus(state: "cleaning").title == "Cleaning")
        // Stuck leaves it out on the floor; a full bin can happen on the dock, so that says nothing.
        let stuck = MaticStatus(state: "error", error: "stuck")
        #expect(stuck.isDocked == false)
        #expect(stuck.title == "Stuck")
        #expect(MaticStatus(state: "error", error: "dust_bin_full").isDocked == nil)
        #expect(MaticStatus(state: "error", error: "something_new").title == "Needs attention")
        #expect(MaticStatus(state: "unavailable").isDocked == nil)
        #expect(MaticStatus(state: nil).title == "Offline")
        // An old error does not outlast the state it came with.
        #expect(MaticStatus(state: "docked", error: "stuck").problem == nil)
    }

    @MainActor @Test func maticLeavesItsDockInTheKitchen() throws {
        let scene = try InteriorScene(floorID: "parlor")
        scene.show(roomID: "kitchen", options: .init())
        _ = scene.cameraView(aspect: 1.1, verticalFOV: 36)
        func above(_ x: Float, _ z: Float) -> InteriorModel.Part? { scene.hit(ray: ([x, 15, z], [0, -1, 0])) }
        // The robot stands in front of its dock, which stays when the robot is out.
        #expect(above(11.85, 23.9)?.kind == .matic)
        #expect(above(11.85, 23.9)?.roomID == "kitchen")
        scene.update(.init(maticDocked: false), animated: false)
        #expect(above(11.85, 23.9)?.kind == .floor)
        #expect(above(10.95, 23.9)?.kind == .fixed)
        scene.update(.init(maticDocked: true), animated: false)
        #expect(above(11.85, 23.9)?.kind == .matic)
        scene.update(.init(), animated: false)
        #expect(above(11.85, 23.9)?.kind == .matic)
    }

    @MainActor @Test func roomSelectionAndLayers() throws {
        let scene = try InteriorScene(floorID: "parlor")
        func show(_ room: String?, _ options: InteriorOptions = .init()) {
            scene.show(roomID: room, options: options)
            _ = scene.cameraView(aspect: 1.1, verticalFOV: 36)
        }
        func above(_ x: Float, _ z: Float) -> InteriorModel.Part? {
            scene.hit(ray: ([x, 15, z], [0, -1, 0]))
        }
        show(nil)
        #expect(above(11.0, 20.9)?.kind == .feeder)
        #expect(above(16.6, 6.5)?.kind == .pendant)
        #expect(above(12.4, 6.5)?.kind == .furniture)
        #expect(above(20.5, 33)?.roomID == "kitchen")
        show(nil, .init(furniture: false, pendants: false))
        #expect(above(12.4, 6.5)?.kind == .floor)
        #expect(above(16.6, 6.5)?.kind == .floor)
        #expect(above(15.1, 27.6)?.kind == .fixed)
        show("kitchen", .init(overhead: true))
        #expect(above(20.5, 33)?.kind == .furniture)
        #expect(above(11.0, 20.9) == nil)
        show("kitchen", .init(nook: true))
        #expect(above(20.5, 33)?.room == "nook")
        #expect(above(15.1, 27.6) == nil)
        show("vestibule")
        // Look from the inside at handle height. A downward ray strikes the transom.
        let doorway: (SIMD3<Float>, SIMD3<Float>) = ([4, 3, 33], [0, 0, 1])
        scene.update(.init(doorOpen: false), animated: false)
        #expect(scene.hit(ray: doorway)?.kind == .door)
        scene.update(.init(doorOpen: true), animated: false)
        #expect(scene.hit(ray: doorway) == nil)
        show("living_room")
        let aboveMantel: (SIMD3<Float>, SIMD3<Float>) = ([17, 6.4, 6.5], [1, 0, 0])
        let belowMantel: (SIMD3<Float>, SIMD3<Float>) = ([17, 3.5, 6.5], [1, 0, 0])
        #expect(scene.hit(ray: aboveMantel)?.kind == .tv)
        scene.update(.init(lastLower: Date(timeIntervalSince1970: 123)), animated: false)
        #expect(scene.hit(ray: aboveMantel)?.kind == .wall)
        #expect(scene.hit(ray: belowMantel)?.kind == .tv)
    }

    @MainActor @Test(arguments: ["bedroom", "top"])
    func upstairsRoomsAndFurniture(_ id: String) throws {
        let floor = try #require(HouseLayout.floors.first { $0.id == id })
        let scene = try InteriorScene(floorID: id)
        func show(_ room: String?, options: InteriorOptions = .init()) {
            scene.show(roomID: room, options: options)
            let view = scene.cameraView(aspect: 1.1, verticalFOV: 36)
            let distance = simd_distance(view.target, view.position)
            #expect(distance.isFinite && distance > 0)
        }
        func above(_ x: Float, _ y: Float) -> InteriorModel.Part? {
            scene.hit(ray: ([x, 15, y], [0, -1, 0]))
        }
        for room in HouseLayout.listedRooms(on: floor) {
            let x = Float(room.label.x), y = Float(room.label.y)
            show(nil, options: .init(overhead: true))
            #expect(above(x, y)?.roomID == room.id)
            show(room.id)
            #expect(above(x, y)?.roomID == room.id)
            // A point in another room, which is hidden while this one is shown.
            let other = try #require(HouseLayout.listedRooms(on: floor).first { $0.id != room.id })
            #expect(above(Float(other.label.x), Float(other.label.y)) == nil)
        }
        // Exercise the primary bed and office desktop with the same visibility preference.
        let (x, y): (Float, Float) = id == "bedroom" ? (3.9, 6.2) : (18.5, 26.9)
        show(nil)
        #expect(above(x, y)?.kind == .furniture)
        show(nil, options: .init(furniture: false))
        #expect(above(x, y)?.kind == .floor)
        if id == "top" {
            show("playroom")
            #expect(above(6.5, 6.4)?.kind == .ceiling)
            show("playroom", options: .init(overhead: true))
            #expect(above(6.5, 6.4)?.kind == .furniture)
            show(nil)
            #expect(above(1.7, 24.2)?.roomID == "hall_3")
        } else {
            #expect(above(5.8, 23)?.roomID == "hall_2")
        }
    }

    @MainActor @Test func guestRoomsKeepFixturesWhenFurnitureIsHidden() throws {
        let scene = try InteriorScene(floorID: "bedroom")
        func show(_ room: String, furniture: Bool = true, overhead: Bool = false) {
            scene.show(roomID: room, options: .init(furniture: furniture, overhead: overhead))
            _ = scene.cameraView(aspect: 1.1, verticalFOV: 36)
        }
        func above(_ x: Float, _ z: Float) -> InteriorModel.Kind? {
            scene.hit(ray: ([x, 15, z], [0, -1, 0]))?.kind
        }
        show("guest_bedroom")
        #expect(above(14.6, 27.4) == .ceiling)
        show("guest_bedroom", overhead: true)
        #expect(above(14.6, 27.4) == .furniture) // the rug under the hanging light
        #expect(above(20.4, 27.4) == .furniture) // bed
        #expect(above(12.1, 34.5) == .furniture) // desk
        show("guest_bedroom", furniture: false, overhead: true)
        #expect(above(20.4, 27.4) == .floor)
        #expect(above(12.1, 34.5) == .floor)

        show("bath_2", overhead: true)
        #expect(above(17.6, 17.4) == .furniture) // bath mat
        show("bath_2", furniture: false, overhead: true)
        #expect(above(17.6, 17.4) == .floor)
        #expect(above(17.5, 14.2) == .fixed)     // vanity
        #expect(above(22.3, 16) == .fixed)       // shower
        #expect(above(20.4, 27.4) == nil)
    }

    @MainActor @Test func switchingFloorsIsolatesCutawaysAndSensors() throws {
        let scene = HouseScene(model: try #require(House3DModel.shared))
        #expect(scene.interior == nil)
        var floors: [InteriorScene] = []
        for index in HouseLayout.floors.indices {
            scene.showLayers(through: index, roomID: nil, options: .init())
            let interior = try #require(scene.interior)
            #expect(interior.root.isEnabled)
            #expect(!scene.facades.isEnabled)
            #expect(floors.allSatisfy { !$0.root.isEnabled })
            for (i, sensors) in scene.sensors.children.enumerated() {
                #expect(sensors.isEnabled == (index == i))
            }
            floors.append(interior)
        }
        scene.showLayers(through: nil, roomID: nil, options: .init())
        #expect(scene.interior == nil)
        #expect(scene.facades.isEnabled)
        #expect(floors.allSatisfy { !$0.root.isEnabled })
        for (index, interior) in floors.enumerated() {
            scene.showLayers(through: index, roomID: nil, options: .init())
            #expect(scene.interior === interior)
        }
    }
}
