import Foundation
import RealityKit
import Testing
@testable import SherwaniManor

@Suite("Home house camera")
struct HouseCameraTests {
    private let street = CameraView(position: [0, 60, 80], target: .zero)

    @Test func pinchIsReversibleAndLimited() {
        var camera = Orbit()
        camera.set(street)
        camera.zoom(by: 2)
        #expect(abs(camera.radius - 50) < 0.001)
        camera.zoom(by: 0.5)
        #expect(simd_distance(camera.view.position, street.position) < 0.001)
        camera.zoom(by: 100)
        #expect(camera.radius == Orbit.minDistance)
        camera.zoom(by: 0)
        #expect(camera.radius == Orbit.maxDistance)
    }

    @Test func panFollowsRotatedCameraAndResetRestoresStreet() {
        var camera = Orbit()
        camera.set(street)
        camera.rotate(by: CGPoint(x: -100, y: 0), height: 400)
        let rotated = camera.view
        #expect(abs(rotated.position.x - 80) < 0.001)
        camera.pan(by: CGPoint(x: 40, y: 20), height: 400, fieldOfView: 90)
        let translation = camera.view.target - rotated.target
        #expect(simd_distance(translation, [-6, 8, 20]) < 0.001)
        #expect(simd_distance(camera.view.position - rotated.position, translation) < 0.001)
        camera.set(street)
        #expect(camera.view.target == street.target)
        #expect(simd_distance(camera.view.position, street.position) < 0.001)
    }

    @Test func duoWeatherAndGridShareTheEdgeFade() {
        let size = CGSize(width: 463, height: 380)
        let width = HouseEdgeFade.width(in: size)
        #expect(abs(width - 72.2) < 0.01)
        #expect(width == HouseEdgeFade.width(in: CGSize(width: size.height, height: size.width)))
        #expect(HouseEdgeFade.opacity(0) == 0)
        #expect(HouseEdgeFade.opacity(0.5) == 0.5)
        #expect(HouseEdgeFade.opacity(1) == 1)
        let level = CameraView(position: [0, 0, 190], target: .zero)
        let grid = GridFade(camera: level, size: size, fieldOfView: 90)
        let y = Float((size.height - width) / 2)
        #expect(abs(grid.opacity(at: [0, y, 0]) - HouseEdgeFade.opacity(0.5)) < 0.001)
    }

    @Test func gridSoftensAtPanelEdgesAndAtDistance() {
        let level = CameraView(position: [0, 0, 100], target: .zero)
        let fade = GridFade(camera: level, size: CGSize(width: 400, height: 400), fieldOfView: 90)
        #expect(fade.opacity(at: .zero) == 1)
        let midway = fade.opacity(at: [80, 0, 0])
        #expect(midway > 0 && midway < 1)
        #expect(fade.opacity(at: [100, 0, 0]) < 0.001)
        #expect(fade.opacity(at: [0, -100, 0]) < 0.001)
        #expect(fade.opacity(at: [0, 0, -160]) == 0)
        #expect(fade.opacity(at: [0, 0, 101]) == 0)
        let wide = GridFade(camera: level, size: CGSize(width: 800, height: 400), fieldOfView: 90)
        #expect(wide.opacity(at: [80, 0, 0]) == 1)
        #expect(wide.opacity(at: [160, 0, 0]) == 0)
    }

    @MainActor @Test(arguments: [true, false])
    func zoomRevealsTheFurnishedHouseAndRestoresTheSketch(home: Bool) throws {
        let model = try #require(House3DModel.shared)
        let scene = HouseScene(model: model, forHome: home)
        var orbit = Orbit()
        let start = home ? scene.heroView : scene.homeView
        orbit.set(start)
        scene.showLayers(through: nil, roomID: nil, options: .init())
        orbit.rotate(by: CGPoint(x: 30, y: 10), height: 320)
        orbit.pan(by: CGPoint(x: 10, y: 20), height: 320, fieldOfView: 36)
        scene.placeCamera(orbit)
        #expect(scene.stackedFloors.isEmpty)
        #expect(scene.facades.isEnabledInHierarchy)
        orbit.zoom(by: 1.1)
        scene.placeCamera(orbit)
        let floors = scene.stackedFloors
        try #require(floors.count == HouseLayout.floors.count)
        #expect(scene.facades.isEnabledInHierarchy)
        for (floor, plan) in zip(floors, HouseLayout.floors) {
            let level = try #require(model.level(of: plan.id))
            #expect(floor.root.position == scene.world([0, 0, level.level]))
            #expect(floor.root.isEnabledInHierarchy)
        }
        orbit.zoom(by: 1.5)
        scene.placeCamera(orbit)
        #expect(!scene.facades.isEnabledInHierarchy)
        #expect(scene.grid?.entity.isEnabledInHierarchy == true)
        #expect(scene.interior == nil)
        orbit.zoom(by: 0.5)
        scene.placeCamera(orbit)
        #expect(floors.allSatisfy { !$0.root.isEnabledInHierarchy })
        #expect(scene.facades.isEnabledInHierarchy)

        orbit.zoom(by: 2)
        scene.placeCamera(orbit)
        #expect(floors.count == scene.stackedFloors.count)
        #expect(zip(floors, scene.stackedFloors).allSatisfy { $0 === $1 })
        scene.showLayers(through: 1, roomID: nil, options: .init())
        scene.placeCamera(orbit)
        #expect(scene.stackedFloors.isEmpty)
        #expect(scene.interior === floors[1])
        #expect(floors.map { $0.root.isEnabledInHierarchy } == [false, true, false])
        scene.showLayers(through: nil, roomID: nil, options: .init())
        orbit.set(start)
        scene.placeCamera(orbit)
        #expect(scene.facades.isEnabledInHierarchy)
        #expect(floors.allSatisfy { !$0.root.isEnabledInHierarchy })
    }

    @MainActor @Test func sharedParlorRestoresFurnitureAndDoorWhenZoomingFromHome() throws {
        let model = try #require(House3DModel.shared)
        let library = InteriorLibrary()
        let viewer = HouseScene(model: model, library: library)
        viewer.showLayers(through: 0, roomID: "kitchen", options: .init(furniture: false, nook: true))
        let parlor = try #require(viewer.interior)
        let home = HouseScene(model: model, forHome: true, library: library)
        var orbit = Orbit()
        orbit.set(home.heroView)
        orbit.zoom(by: 1.5)
        home.showLayers(through: nil, roomID: nil, options: .init())
        home.updateReadings(.init(doorOpen: false), animated: false)
        home.placeCamera(orbit)
        #expect(home.stackedFloors.first === parlor)
        let seat = parlor.root.position + SIMD3<Float>(12.4, 9, 6.5)
        let inside = parlor.root.position + SIMD3<Float>(4, 3, 33)
        #expect(parlor.hit(ray: (seat, [0, -1, 0]))?.kind == .furniture)
        #expect(parlor.hit(ray: (inside, [0, 0, 1]))?.kind == .door)
        home.updateReadings(.init(doorOpen: true), animated: false)
        home.updateFurnishings(options: .init(furniture: false))
        home.placeCamera(orbit)
        #expect(parlor.hit(ray: (seat, [0, -1, 0]))?.kind == .floor)
        #expect(parlor.hit(ray: (inside, [0, 0, 1])) == nil)
    }

    @MainActor @Test func homeMarkersFollowPeopleAcrossFloorsAndDisappearWhenAway() throws {
        let model = try #require(House3DModel.shared)
        let scene = HouseScene(model: model, forHome: true)
        scene.showLayers(through: nil, roomID: nil, options: .init())
        let kitchen = HousePresence.Marker(id: "r", label: "R", floorId: "parlor", roomId: "kitchen",
                                           description: "Robin in the Kitchen")
        let upstairs = HousePresence.Marker(id: "r", label: "R", floorId: "top", roomId: nil,
                                            description: "Robin on the Third Floor")
        let unknown = HousePresence.Marker(id: "someone:playroom", label: "?", floorId: "top",
                                           roomId: "playroom", description: "Someone in the Playroom")
        scene.showPresence(.init(markers: [kitchen, unknown]))
        let person = try #require(scene.root.findEntity(named: "marker:r"))
        let origin = person.position
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 36
        camera.look(at: scene.heroView.target, from: scene.heroView.position, relativeTo: nil)
        let moved = HousePresence(markers: [upstairs, unknown])
        scene.showPresence(moved)
        #expect(moved.locationSummary(for: .wholeHouse) == "Robin on the Third Floor. Someone in the Playroom")
        #expect(moved.locationSummary(for: kitchen.focus).isEmpty)
        #expect(moved.locationSummary(for: unknown.focus) == "Someone in the Playroom")
        for _ in 0..<80 { scene.stepMarkers(camera: camera, height: 380) }
        let level = try #require(model.level(of: "top"))
        #expect(person.position.y > origin.y)
        #expect(abs(person.position.y - (level.level - model.sidewalk + 4.5)) < 0.02)
        #expect(person.isEnabledInHierarchy)
        scene.showPresence(.init(markers: [unknown]))
        #expect(person.parent == nil)
        #expect(scene.root.findEntity(named: "marker:someone:playroom")?.isEnabledInHierarchy == true)
        scene.showPresence(.empty)
        #expect(scene.root.findEntity(named: "marker:someone:playroom") == nil)
    }

    @MainActor @Test func sharedRoomBadgesStaySideBySideAfterRotatingAndZooming() throws {
        let scene = HouseScene(model: try #require(House3DModel.shared), forHome: true)
        scene.showLayers(through: nil, roomID: nil, options: .init())
        let markers = ["R", "M"].map {
            HousePresence.Marker(id: $0, label: $0, floorId: "parlor", roomId: "entry_hall", description: $0)
        }
        scene.showPresence(.init(markers: markers))
        let left = try #require(scene.root.findEntity(named: "marker:R"))
        let right = try #require(scene.root.findEntity(named: "marker:M"))
        var orbit = Orbit()
        orbit.set(scene.heroView)
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 36
        for height: CGFloat in [303, 380] {
            scene.placeCamera(orbit)
            camera.look(at: orbit.target, from: orbit.view.position, relativeTo: nil)
            for _ in 0..<80 { scene.stepMarkers(camera: camera, height: height) }
            let space = camera.orientation.inverse.act(right.position - left.position)
            let depth = camera.orientation.inverse.act(camera.position - left.position).z
            let separation = space.x * Float(height) / (2 * depth * tan(Float.pi / 10))
            #expect(separation > 24 && separation < 27)
            #expect(abs(space.y) < 0.03 && abs(space.z) < 0.03)
            #expect(left.isEnabledInHierarchy && right.isEnabledInHierarchy)
            orbit.rotate(by: CGPoint(x: 125, y: -15), height: height)
            orbit.zoom(by: 1.45)
        }
        #expect(!scene.stackedFloors.isEmpty)
    }

    @MainActor @Test func homeGridRendersWithoutSensors() throws {
        let model = try #require(House3DModel.shared)
        let scene = HouseScene(model: model, forHome: true)
        let grid = try #require(scene.grid)
        #expect(grid.entity.isEnabledInHierarchy)
        #expect(scene.sensors.children.isEmpty)
        grid.update(camera: scene.heroView, size: .zero, fieldOfView: 36, faded: true)
        grid.update(camera: scene.heroView, size: CGSize(width: 463, height: 380), fieldOfView: 36, faded: true)
        grid.update(camera: scene.heroView, size: CGSize(width: 402, height: 303), fieldOfView: 36, faded: false)
    }
}
