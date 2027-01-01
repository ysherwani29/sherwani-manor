import Combine
import RealityKit
import SwiftUI
import UIKit

/// What the 3D view is showing. Each floor opens as a furnished cutaway.
struct HouseFocus: Hashable {
    var floorId: String?
    var roomId: String?

    static let wholeHouse = HouseFocus(floorId: nil, roomId: nil)
}

/// Who the house shows where: a soft wash on each occupied room, an avatar for each person placed in
/// the house, and a "?" in each room where someone unknown is.
struct HousePresence: Equatable {
    struct Marker: Equatable, Identifiable {
        let id: String
        /// A person's initial, or "?" for someone unknown.
        let label: String
        let floorId: String
        /// Nil for someone known only by floor, who stands by that floor's stairs.
        let roomId: String?
        /// For VoiceOver: "Robin in the Office", "Someone in the Playroom".
        let description: String

        var isUnknown: Bool { label == "?" }
        var focus: HouseFocus { HouseFocus(floorId: floorId, roomId: roomId) }
    }

    var occupied: Set<String> = []
    var markers: [Marker] = []

    static let empty = HousePresence()

    func locationSummary(for focus: HouseFocus) -> String {
        markers.filter { marker in
            (focus.floorId == nil || focus.floorId == marker.floorId) &&
            (focus.roomId == nil || focus.roomId == marker.roomId)
        }.map(\.description).joined(separator: ". ")
    }
}

extension HousePresence {
    /// Home and the room browser use the same live placements, including floor-only readings.
    @MainActor
    init(store: HomeStore) {
        for person in HouseConfig.people {
            guard let placement = store.placement(of: person), let floor = placement.floor else { continue }
            let place = placement.room.map { "in the \($0.name)" } ?? "on the \(floor.name)"
            markers.append(.init(id: person.id, label: Avatar.initials(person.name), floorId: floor.id,
                                 roomId: placement.roomId, description: "\(person.name) \(place)"))
        }
        for room in store.unidentifiedRooms() {
            guard let floorId = HouseLayout.room(id: room.id)?.1.id else { continue }
            markers.append(.init(id: "someone:" + room.id, label: "?", floorId: floorId, roomId: room.id,
                                 description: "Someone in the \(room.name)"))
        }
        let rooms = HouseLayout.floors.flatMap(\.rooms).map(\.id)
        occupied = Set(rooms.filter(store.isOccupied))
    }
}

/// Keep one renderer for the Home navigation stack. SwiftUI can keep both
/// screens mounted during a push or pop. Each owns its own container and
/// camera, but only the current screen can draw or receive gestures.
@MainActor
final class HouseCanvas {
    private weak var owner: HouseSceneView.Coordinator?
    fileprivate lazy var interiors: InteriorLibrary = {
        let library = InteriorLibrary()
        library.prepare()
        return library
    }()
    fileprivate lazy var view: ARView = {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(UIColor(Palette.background))
        view.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disableGroundingShadows,
                              .disableCameraGrain, .disableHDR, .disableAREnvironmentLighting]
        view.isAccessibilityElement = true
        view.accessibilityLabel = "3D model of the house"
        view.accessibilityHint = "Drag to rotate, pan with two fingers, or pinch to zoom."
        return view
    }()

    fileprivate func mount(in container: UIView, coordinator: HouseSceneView.Coordinator) {
        owner?.detach()
        owner = coordinator
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(view)
    }
}

/// The house in 3D, drawn natively with RealityKit from the house sketch and furnished floors.
/// Drag to rotate, pan with two fingers and pinch to zoom. Selecting a floor
/// shows its rooms. Tap a room to isolate it and see its devices.
struct HouseSceneView: UIViewRepresentable {
    let canvas: HouseCanvas
    var focus: HouseFocus = .wholeHouse
    /// Changes to fly back to the chosen view after the user has moved the camera.
    var resetCount = 0
    var showsSensors = false
    let presence: HousePresence
    var interiorOptions = InteriorOptions()
    var parlorReadings = ParlorReadings()
    var onTapNook: () -> Void = {}
    var onTapFeeder: () -> Void = {}
    var onTapRoom: (String) -> Void = { _ in }
    /// Called when the avatar of someone known only by floor is tapped.
    var onTapFloor: (String) -> Void = { _ in }
    /// Called the first time the user moves the camera, to hide the gesture hint.
    var onInteract: () -> Void = {}
    /// On Home, a marker opens its location and any other tap opens the whole house.
    var onOpenHouse: ((HouseFocus) -> Void)?
    @Environment(\.screenLayout) private var layout
    @Environment(\.hinge) private var hinge
    private var fadesGrid: Bool { layout == .wide || layout == .table || hinge == .fullyOpen }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        canvas.mount(in: container, coordinator: context.coordinator)
        context.coordinator.parent = self
        context.coordinator.resetCount = resetCount
        context.coordinator.fadesGrid = fadesGrid
        context.coordinator.attach(to: canvas.view)
        context.coordinator.apply(focus: focus, animated: false)
        context.coordinator.setSensorsVisible(showsSensors)
        context.coordinator.setPresence(presence)
        return container
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard canvas.view.superview === view else { return }
        let coordinator = context.coordinator
        let previous = coordinator.parent?.interiorOptions
        coordinator.parent = self
        if coordinator.fadesGrid != fadesGrid {
            coordinator.fadesGrid = fadesGrid
            coordinator.updateGrid()
        }
        if coordinator.focus != focus || coordinator.resetCount != resetCount ||
            previous?.overhead != interiorOptions.overhead || previous?.nook != interiorOptions.nook {
            coordinator.apply(focus: focus, animated: true)
        } else if previous != interiorOptions {
            coordinator.updateFurnishings()
        }
        coordinator.updateReadings()
        coordinator.resetCount = resetCount
        coordinator.setSensorsVisible(showsSensors)
        coordinator.setPresence(presence)
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.detach()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HouseSceneView?
        var focus: HouseFocus = .wholeHouse
        var resetCount = 0
        var fadesGrid = false
        private var presence = HousePresence.empty

        private weak var view: ARView?
        private var gestures: [UIGestureRecognizer] = []
        private var scene: HouseScene?
        private let camera = PerspectiveCamera()
        private var orbit = Orbit()
        private var flight: Flight?
        private var viewport: CGSize = .zero
        private var updates: Cancellable?
        private var hasInteracted = false
        private var isHero: Bool { parent?.onOpenHouse != nil }

        func attach(to view: ARView) {
            self.view = view
            guard let model = House3DModel.shared else { return }
            let scene = HouseScene(model: model, forHome: isHero, library: parent?.canvas.interiors)
            self.scene = scene
            let anchor = AnchorEntity(world: .zero)
            anchor.addChild(scene.root)
            camera.camera.fieldOfViewInDegrees = 36
            camera.camera.near = 1
            camera.camera.far = 1000
            anchor.addChild(camera)
            view.scene.addAnchor(anchor)

            updates = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
                MainActor.assumeIsolated { self?.step() }
            }

            let rotate = UIPanGestureRecognizer(target: self, action: #selector(rotate(_:)))
            rotate.maximumNumberOfTouches = 1
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            pan.minimumNumberOfTouches = 2
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
            let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
            gestures = [rotate, pan, pinch, tap]
            for recognizer in gestures {
                recognizer.delegate = self
                view.addGestureRecognizer(recognizer)
            }
        }

        func detach() {
            updates?.cancel()
            updates = nil
            guard let view else { return }
            for gesture in gestures { view.removeGestureRecognizer(gesture) }
            gestures = []
            view.scene.anchors.removeAll()
            view.removeFromSuperview()
            self.view = nil
            scene = nil
            parent = nil
        }

        // MARK: Choosing what to show

        func apply(focus: HouseFocus, animated: Bool) {
            self.focus = focus
            hasInteracted = false
            guard let scene else { return }
            let floorIndex = focus.floorId.flatMap { id in HouseLayout.floors.firstIndex { $0.id == id } }
            scene.showLayers(through: floorIndex, roomID: focus.roomId, options: parent?.interiorOptions ?? .init())
            scene.updateReadings(parent?.parlorReadings ?? .init(), animated: false)
            viewport = view?.bounds.size ?? .zero
            let room = focus.roomId.flatMap(HouseLayout.room(id:))
            scene.highlight(room: room?.0, on: room?.1)
            let target: CameraView
            if let interior = scene.interior {
                let aspect = viewport.height > 0 && viewport.width > 0 ? Float(viewport.width / viewport.height) : 1
                target = interior.cameraView(aspect: aspect, verticalFOV: camera.camera.fieldOfViewInDegrees)
            } else if let (room, floor) = room {
                target = scene.roomView(room, on: floor)
            } else if let floorId = focus.floorId, let floor = HouseLayout.floors.first(where: { $0.id == floorId }) {
                target = scene.floorView(floor)
            } else {
                target = isHero ? scene.heroView : scene.homeView
            }
            if animated && !UIAccessibility.isReduceMotionEnabled {
                flight = Flight(from: orbit.view, to: target, start: CACurrentMediaTime())
            } else {
                flight = nil
                orbit.set(target)
                placeCamera()
            }
        }

        func updateFurnishings() {
            guard let scene, let parent else { return }
            scene.updateFurnishings(options: parent.interiorOptions)
            placeCamera()
        }

        func updateReadings() {
            guard let parent else { return }
            scene?.updateReadings(parent.parlorReadings, animated: true)
        }

        func setSensorsVisible(_ visible: Bool) {
            scene?.sensors.isEnabled = visible
        }

        func setPresence(_ presence: HousePresence) {
            if presence != self.presence {
                self.presence = presence
                scene?.showPresence(presence)
            }
            let summary = presence.locationSummary(for: scene?.interior == nil ? .wholeHouse : focus)
            view?.accessibilityValue = summary.isEmpty ? nil : summary
        }

        // MARK: Each frame

        private func step() {
            guard let scene else { return }
            if let size = view?.bounds.size, size != viewport, size.width > 0, size.height > 0 {
                viewport = size
                if scene.interior != nil { apply(focus: focus, animated: false) }
                else { updateGrid() }
            }
            if let flight {
                let t = min((CACurrentMediaTime() - flight.start) / 0.8, 1)
                let k = Float(t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2)
                let position = simd_mix(flight.from.position, flight.to.position, SIMD3(repeating: k))
                let target = simd_mix(flight.from.target, flight.to.target, SIMD3(repeating: k))
                orbit.set(CameraView(position: position, target: target))
                if t >= 1 { self.flight = nil }
                placeCamera()
            }
            scene.stepMarkers(camera: camera, height: viewport.height)
        }

        private func placeCamera() {
            let view = orbit.view
            scene?.placeCamera(orbit)
            camera.look(at: view.target, from: view.position, relativeTo: nil)
            updateGrid()
        }

        func updateGrid() {
            guard scene?.interior == nil else { return }
            scene?.grid?.update(camera: orbit.view, size: viewport,
                                fieldOfView: camera.camera.fieldOfViewInDegrees, faded: fadesGrid)
        }

        // MARK: Gestures

        private func userMoved() {
            flight = nil
            if !hasInteracted {
                hasInteracted = true
                parent?.onInteract()
            }
        }

        @objc private func rotate(_ recognizer: UIPanGestureRecognizer) {
            guard let view else { return }
            userMoved()
            let delta = recognizer.translation(in: view)
            recognizer.setTranslation(.zero, in: view)
            orbit.rotate(by: delta, height: view.bounds.height)
            placeCamera()
        }

        @objc private func pan(_ recognizer: UIPanGestureRecognizer) {
            guard let view else { return }
            userMoved()
            let delta = recognizer.translation(in: view)
            recognizer.setTranslation(.zero, in: view)
            orbit.pan(by: delta, height: view.bounds.height, fieldOfView: camera.camera.fieldOfViewInDegrees)
            placeCamera()
        }

        @objc private func pinch(_ recognizer: UIPinchGestureRecognizer) {
            userMoved()
            orbit.zoom(by: recognizer.scale)
            recognizer.scale = 1
            placeCamera()
        }

        @objc private func tap(_ recognizer: UITapGestureRecognizer) {
            // An avatar opens its room, or its floor for someone known only by floor.
            if let view, let marker = scene?.marker(at: recognizer.location(in: view), in: view) {
                if let open = parent?.onOpenHouse {
                    open(marker.focus)
                } else if let roomId = marker.roomId {
                    if roomId != focus.roomId { parent?.onTapRoom(roomId) }
                } else if marker.floorId != focus.floorId || focus.roomId != nil {
                    parent?.onTapFloor(marker.floorId)
                }
                return
            }
            if let open = parent?.onOpenHouse { open(.wholeHouse); return }
            guard let view, let scene, let floorId = focus.floorId,
                  let floor = HouseLayout.floors.first(where: { $0.id == floorId }),
                  let ray = view.ray(through: recognizer.location(in: view)) else { return }
            if let interior = scene.interior {
                guard let hit = interior.hit(ray: ray) else { return }
                if hit.kind == .feeder { parent?.onTapFeeder() }
                else if hit.roomID != focus.roomId { parent?.onTapRoom(hit.roomID) }
                else if hit.room == "nook" { parent?.onTapNook() }
            } else if let room = scene.room(hitBy: ray, on: floor), room.id != focus.roomId {
                parent?.onTapRoom(room.id)
            }
        }

        // Home lives in a scroll view. A vertical swipe scrolls the page. Start
        // sideways to orbit, then continue in any direction to adjust the tilt.
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard isHero, let pan = gesture as? UIPanGestureRecognizer, pan.maximumNumberOfTouches == 1 else {
                return true
            }
            let velocity = pan.velocity(in: view)
            return abs(velocity.x) >= abs(velocity.y)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard isHero, let scroll = other.view as? UIScrollView, other === scroll.panGestureRecognizer else {
                return false
            }
            return gesture is UIPanGestureRecognizer || gesture is UIPinchGestureRecognizer
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // Combine pinch with two-finger pan on this renderer only.
            g.view === other.view && ((g is UIPinchGestureRecognizer && other is UIPanGestureRecognizer)
                || (g is UIPanGestureRecognizer && other is UIPinchGestureRecognizer))
        }
    }
}

/// Where the camera is and what it looks at, in the scene's coordinates (feet, y up, sidewalk at 0).
struct CameraView {
    var position: SIMD3<Float>
    var target: SIMD3<Float>
}

private struct Flight {
    let from: CameraView
    let to: CameraView
    let start: CFTimeInterval
}

/// The camera on a sphere round its target, with the prototype's limits.
struct Orbit {
    var target: SIMD3<Float> = .zero
    var radius: Float = 100
    /// Round the vertical axis, from +z.
    var theta: Float = 0
    /// Down from straight overhead.
    var phi: Float = 1

    static let minDistance: Float = 4
    static let maxDistance: Float = 260
    static let maxPolar: Float = .pi * 0.495

    mutating func set(_ view: CameraView) {
        target = view.target
        let offset = view.position - view.target
        radius = max(simd_length(offset), 0.001)
        theta = atan2(offset.x, offset.z)
        phi = acos(min(max(offset.y / radius, -1), 1))
    }

    mutating func rotate(by delta: CGPoint, height: CGFloat) {
        let scale = 2 * Float.pi / Float(max(height, 1))
        theta -= scale * Float(delta.x)
        phi -= scale * Float(delta.y)
        clamp()
    }

    mutating func pan(by delta: CGPoint, height: CGFloat, fieldOfView: Float) {
        let scale = 2 * radius * tan(fieldOfView * .pi / 360) / Float(max(height, 1))
        let right = SIMD3<Float>(cos(theta), 0, -sin(theta))
        let up = cross(normalize(view.position - target), right)
        target += (-Float(delta.x) * right + Float(delta.y) * up) * scale
    }

    mutating func zoom(by scale: CGFloat) {
        radius /= Float(max(scale, 0.01))
        clamp()
    }

    private mutating func clamp() {
        radius = min(max(radius, Self.minDistance), Self.maxDistance)
        phi = min(max(phi, 0.01), Self.maxPolar)
    }

    var view: CameraView {
        let offset = SIMD3<Float>(radius * sin(phi) * sin(theta), radius * cos(phi), radius * sin(phi) * cos(theta))
        return CameraView(position: target + offset, target: target)
    }
}

// MARK: - The scene

/// The model turned into RealityKit entities: one group per layer (so floors can be lifted off), the
/// party walls, the street and rear walls, the highlighted room, and the presence sensors.
@MainActor
final class HouseScene {
    let root = Entity()
    private let sketch = Entity()
    private let unfurnished = Entity()
    private let foundation = Entity()
    let partyWalls = Entity()
    /// The street and rear walls, on every floor, with their glass, sills, cornice and door surround.
    let facades = Entity()
    let sensors = Entity()
    private let highlightGroup = Entity()
    private let ground = Entity()
    private(set) var grid: HouseGrid?
    private let library: InteriorLibrary
    private weak var parlor: InteriorScene?
    private(set) var interior: InteriorScene?
    private(set) var stackedFloors: [InteriorScene] = []
    private var options = InteriorOptions()
    private var readings = ParlorReadings()
    private var wholeHouse = true
    private var reveal: Float = 0
    private var canReveal = true
    private var isolatedRoom: String?
    private var layers: [Entity] = []
    private var sensorLayers: [Entity] = []
    /// The washes on occupied rooms, one group per floor so they lift off with it.
    private var occupancyLayers: [Entity] = []
    private var shownOccupied: Set<String> = []
    /// The avatars and "?" markers, by marker id, with where each is gliding to.
    private let people = Entity()
    private var markerEntities: [String: ModelEntity] = [:]
    private var markers: [String: HousePresence.Marker] = [:]
    private var markerTargets: [String: (center: SIMD3<Float>, slot: Float)] = [:]
    /// Furnished floors are isolated. The sketch includes the levels below.
    private var visibleFloors = 0...Int.max
    private let model: House3DModel
    private let cx: Float, cy: Float
    private var seed: UInt32 = 20261129   // a fixed seed, so the sketch looks the same every time

    let homeView: CameraView
    /// Start closer on Home so the house fills the short, wide frame.
    let heroView: CameraView
    private let openingDistance: Float

    init(model: House3DModel, forHome: Bool = false, library: InteriorLibrary? = nil) {
        self.model = model
        self.library = library ?? InteriorLibrary()
        let f = model.footprint
        cx = (f[0] + f[2]) / 2
        cy = (f[1] + f[3]) / 2
        let height = model.top - model.sidewalk
        homeView = CameraView(position: [71, 60, 116], target: [0, height * 0.45, 0])
        let heroTarget = SIMD3<Float>(0, height * 0.4, 0)
        heroView = CameraView(position: heroTarget + (homeView.position - homeView.target) * 0.8, target: heroTarget)
        let start = forHome ? heroView : homeView
        openingDistance = simd_distance(start.position, start.target)
        build(forHome: forHome)
    }

    /// Plan feet (x across, y to the street, z up from the basement floor) to the scene (y up).
    func world(_ p: SIMD3<Float>) -> SIMD3<Float> { [p.x - cx, p.z - model.sidewalk, p.y - cy] }

    /// Load a floor on first use. The exterior sketch remains available
    /// if a cutaway is missing or cannot be rendered on this device.
    private func cutaway(for index: Int) -> InteriorScene? {
        let id = HouseLayout.floors[index].id
        guard let level = model.level(of: id), let scene = library.floor(id) else { return nil }
        if scene.root.parent !== root {
            scene.root.isEnabled = false
            scene.root.position = world([0, 0, level.level])
            root.addChild(scene.root)
            if id == HouseLayout.parlor.id { parlor = scene }
        }
        return scene
    }

    func showLayers(through floorIndex: Int?, roomID: String?, options: InteriorOptions) {
        wholeHouse = floorIndex == nil
        if !wholeHouse { setReveal(0) }
        interior?.root.isEnabled = false
        interior = floorIndex.flatMap { cutaway(for: $0) }
        interior?.root.isEnabled = true
        isolatedRoom = interior == nil ? nil : roomID
        updateFurnishings(options: options)
        facades.isEnabled = wholeHouse
        partyWalls.isEnabled = wholeHouse
        ground.isEnabled = interior == nil
        let keep = floorIndex ?? layers.count - 1
        for (index, layer) in layers.enumerated() { layer.isEnabled = interior == nil && index <= keep }
        visibleFloors = (interior == nil ? 0 : keep)...keep
        for (index, layer) in sensorLayers.enumerated() {
            layer.isEnabled = visibleFloors.contains(index) && !options.nook
            for child in layer.children { child.isEnabled = isolatedRoom == nil || child.name == isolatedRoom }
        }
        // Keep badges on the overview and use the room's occupancy text in close-ups.
        // The sketch's white wash would obscure the colored finishes.
        for (index, layer) in occupancyLayers.enumerated() { layer.isEnabled = interior == nil && index <= keep }
        showMarkersOnShownFloors()
    }

    func updateFurnishings(options: InteriorOptions) {
        self.options = options
        interior?.show(roomID: isolatedRoom, options: options)
        for floor in stackedFloors { floor.show(roomID: nil, options: options, stacked: true) }
    }

    func updateReadings(_ readings: ParlorReadings, animated: Bool) {
        self.readings = readings
        if let parlor, parlor.root.isEnabled {
            parlor.update(readings, animated: animated)
        }
    }

    /// Relative zoom keeps the same gesture on Home and in the wider All view.
    /// Orbiting or panning alone never changes the rendering style.
    func placeCamera(_ orbit: Orbit) {
        let direction = normalize(orbit.view.position - orbit.target)
        if wholeHouse {
            let zoom = openingDistance / orbit.radius
            let t = min(max((zoom - 1.02) / 0.18, 0), 1)
            setReveal(t * t * (3 - 2 * t))
            for floor in stackedFloors { floor.cutWalls(toward: direction) }
        } else {
            interior?.cutWalls(toward: direction)
        }
    }

    /// Keep the furnished meshes opaque and fade the outer shell over them.
    /// The rooms share the sketch's world coordinates and the current camera.
    private func setReveal(_ amount: Float) {
        guard canReveal, amount != reveal else { return }
        if amount > 0 && reveal == 0 {
            let floors = HouseLayout.floors.indices.compactMap { cutaway(for: $0) }
            // A missing asset must never leave a hole in the middle of the house.
            guard floors.count == HouseLayout.floors.count else {
                canReveal = false
                return
            }
            stackedFloors = floors
            for floor in floors {
                floor.show(roomID: nil, options: options, stacked: true)
                floor.root.isEnabled = true
            }
            updateReadings(readings, animated: false)
            foundation.isEnabled = true
            unfurnished.isEnabled = false
        } else if amount == 0 {
            for floor in stackedFloors { floor.root.isEnabled = false }
            stackedFloors = []
            foundation.isEnabled = false
            unfurnished.isEnabled = true
        }
        reveal = amount
        sketch.isEnabled = amount < 1
        if amount > 0 && amount < 1 {
            sketch.components.set(OpacityComponent(opacity: 1 - amount))
        } else {
            sketch.components.remove(OpacityComponent.self)
        }
    }

    // MARK: People

    /// Washes the occupied rooms and moves the avatars and "?" markers to where they now are.
    func showPresence(_ presence: HousePresence) {
        if presence.occupied != shownOccupied {
            shownOccupied = presence.occupied
            for (index, floor) in HouseLayout.floors.enumerated() where index < occupancyLayers.count {
                let layer = occupancyLayers[index]
                layer.children.removeAll()
                guard let level = model.level(of: floor.id)?.level else { continue }
                for room in floor.rooms where presence.occupied.contains(room.id) {
                    if let wash = washEntity(room, y: level - model.sidewalk + 0.05, opacity: 0.2) { layer.addChild(wash) }
                }
            }
        }
        // Center a group over the same location, in household order.
        let groups = Dictionary(grouping: presence.markers, by: \.focus)
        var current = Set<String>()
        for (focus, group) in groups {
            guard let floor = HouseLayout.floors.first(where: { $0.id == focus.floorId }),
                  let level = model.level(of: floor.id)?.level else { continue }
            let base = Self.spot(for: focus, on: floor)
            let at = world([Float(base.x), Float(base.y), level + 4.5])
            for (index, marker) in group.enumerated() {
                let slot = Float(index) - Float(group.count - 1) / 2
                current.insert(marker.id)
                if let entity = markerEntities[marker.id] {
                    if markers[marker.id]?.label != marker.label, let material = Self.badgeMaterial(marker) {
                        entity.model?.materials = [material]
                    }
                } else if let entity = Self.markerEntity(marker) {
                    entity.position = at
                    people.addChild(entity)
                    markerEntities[marker.id] = entity
                }
                markers[marker.id] = marker
                markerTargets[marker.id] = (at, slot)
            }
        }
        for id in Array(markerEntities.keys) where !current.contains(id) {
            markerEntities[id]?.removeFromParent()
            markerEntities[id] = nil
            markers[id] = nil
            markerTargets[id] = nil
        }
        showMarkersOnShownFloors()
    }

    /// Size each badge at its own depth so a person in a back room is as legible
    /// as one at the front. Separate people sharing a room along the screen's x-axis.
    func stepMarkers(camera: PerspectiveCamera, height: CGFloat) {
        guard !markerEntities.isEmpty, height > 0 else { return }
        let orientation = camera.orientation
        let eye = camera.position
        let back = orientation.act([0, 0, 1])
        let right = orientation.act([1, 0, 0])
        let diameter = min(max(Float(height) / 15, 25), 32)
        let unit = 2 * tan(camera.camera.fieldOfViewInDegrees * .pi / 360) / Float(height)
        for (id, entity) in markerEntities {
            guard let spot = markerTargets[id] else { continue }
            let depth = max(1, dot(eye - entity.position, back))
            let width = diameter * unit * depth
            let scale = SIMD3<Float>(repeating: width)
            let target = spot.center + right * (spot.slot * width)
            if simd_distance(entity.position, target) > 0.01 {
                entity.position += (target - entity.position) * 0.12
            }
            if entity.scale != scale { entity.scale = scale }
            // A world-up billboard rolls as the camera crosses the zenith.
            // Align the badge with the screen so initials stay upright from above.
            if entity.orientation.vector != orientation.vector { entity.orientation = orientation }
        }
    }

    /// Badges show through walls. Hit-test their visible centers too, with a
    /// 44-point touch target and the closest center winning when targets overlap.
    func marker(at point: CGPoint, in view: ARView) -> HousePresence.Marker? {
        var closest: HousePresence.Marker?
        var distance: CGFloat = 22
        for (id, entity) in markerEntities where entity.isEnabledInHierarchy {
            guard let center = view.project(entity.position(relativeTo: nil)),
                  view.bounds.contains(center) else { continue }
            let delta = hypot(center.x - point.x, center.y - point.y)
            if delta < distance {
                distance = delta
                closest = markers[id]
            }
        }
        return closest
    }

    private func showMarkersOnShownFloors() {
        for (id, entity) in markerEntities {
            let floor = markers[id].flatMap { marker in HouseLayout.floors.firstIndex { $0.id == marker.floorId } } ?? 0
            entity.isEnabled = visibleFloors.contains(floor) && isolatedRoom == nil
        }
    }

    /// A room's marker spot, or on the stairs for someone known only by floor, so they aren't taken
    /// to be in the hallway beside them.
    private static func spot(for focus: HouseFocus, on floor: Floor) -> CGPoint {
        if let roomId = focus.roomId, let room = floor.rooms.first(where: { $0.id == roomId }) { return room.marker }
        if let stair = floor.stairs.first(where: { !$0.isCut }) ?? floor.stairs.first {
            return CGPoint(x: stair.rect.midX, y: stair.rect.midY)
        }
        return CGPoint(x: HouseLayout.width / 2, y: HouseLayout.depth / 2)
    }

    /// A round badge that always faces the camera and shows through the walls.
    private static func markerEntity(_ marker: HousePresence.Marker) -> ModelEntity? {
        guard let material = badgeMaterial(marker) else { return nil }
        let entity = ModelEntity(mesh: .generatePlane(width: 1, height: 1), materials: [material])
        entity.name = "marker:" + marker.id
        entity.components.set(ModelSortGroupComponent(group: markerSortGroup, order: 0))
        return entity
    }

    private static let markerSortGroup = ModelSortGroup(depthPass: nil)

    /// Like the app's avatars: an initial in a light ring on the dark ground; "?" is dimmer.
    private static func badgeMaterial(_ marker: HousePresence.Marker) -> UnlitMaterial? {
        let size = CGSize(width: 128, height: 128)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let ink = UIColor(marker.isUnknown ? Palette.secondary : Palette.text)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let ring = UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6))
            UIColor(Palette.background).withAlphaComponent(0.92).setFill()
            ring.fill()
            ring.lineWidth = 7
            if marker.isUnknown { ring.setLineDash([14, 9], count: 2, phase: 0) }
            ink.setStroke()
            ring.stroke()
            let text = NSAttributedString(string: marker.label, attributes: [
                .font: UIFont.systemFont(ofSize: 58, weight: .bold), .foregroundColor: ink,
            ])
            let box = text.size()
            text.draw(at: CGPoint(x: (size.width - box.width) / 2, y: (size.height - box.height) / 2))
        }
        guard let cgImage = image.cgImage,
              let texture = try? TextureResource(image: cgImage, options: .init(semantic: .color)) else { return nil }
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        material.readsDepth = false
        material.writesDepth = false
        material.faceCulling = .none
        return material
    }

    // MARK: Views

    func floorView(_ floor: Floor) -> CameraView {
        let level = model.level(of: floor.id)?.level ?? 0
        let target = SIMD3<Float>(0, level - model.sidewalk + 2, 0)
        return CameraView(position: target + simd_normalize(SIMD3<Float>(0.7, 1.0, 0.45)) * 126, target: target)
    }

    func roomView(_ room: Room, on floor: Floor) -> CameraView {
        let xs = room.points.map { Float($0.x) }, ys = room.points.map { Float($0.y) }
        let (x0, x1, y0, y1) = (xs.min() ?? 0, xs.max() ?? 0, ys.min() ?? 0, ys.max() ?? 0)
        let level = model.level(of: floor.id)?.level ?? 0
        let target = SIMD3<Float>((x0 + x1) / 2 - cx, level - model.sidewalk + 1.5, (y0 + y1) / 2 - cy)
        let distance = max(36, hypot(x1 - x0, y1 - y0) * 2.7)
        return CameraView(position: target + simd_normalize(SIMD3<Float>(0.6, 1.0, 0.35)) * distance, target: target)
    }

    /// The listed room under a ray on the open floor, if any.
    func room(hitBy ray: (origin: SIMD3<Float>, direction: SIMD3<Float>), on floor: Floor) -> Room? {
        guard let level = model.level(of: floor.id)?.level, abs(ray.direction.y) > 1e-4 else { return nil }
        let planeY = level - model.sidewalk
        let t = (planeY - ray.origin.y) / ray.direction.y
        guard t > 0 else { return nil }
        let point = ray.origin + ray.direction * t
        let plan = SIMD2<Float>(point.x + cx, point.z + cy)
        return HouseLayout.listedRooms(on: floor).first { room in
            PlanGeometry.contains(plan, in: room.points.map { SIMD2(Float($0.x), Float($0.y)) })
        }
    }

    /// A light wash on the chosen room's floor and a firm line round it.
    func highlight(room: Room?, on floor: Floor?) {
        highlightGroup.children.removeAll()
        guard interior == nil, let room, let floor, let level = model.level(of: floor.id)?.level else { return }
        let y = level - model.sidewalk + 0.08
        let points = room.points.map { SIMD3<Float>(Float($0.x) - cx, y, Float($0.y) - cy) }
        if let wash = washEntity(room, y: y, opacity: 0.3) { highlightGroup.addChild(wash) }
        var ring: [SIMD3<Float>] = []
        for i in points.indices { ring += [points[i], points[(i + 1) % points.count]] }
        if let line = Self.lineEntity(ring, opacity: 1) { highlightGroup.addChild(line) }
    }

    /// A flat white wash over a room's floor at height `y` (in the scene).
    private func washEntity(_ room: Room, y: Float, opacity: Float) -> ModelEntity? {
        let flat = room.points.map { SIMD2(Float($0.x), Float($0.y)) }
        var descriptor = MeshDescriptor(name: "wash")
        descriptor.positions = MeshBuffer(flat.map { SIMD3<Float>($0.x - cx, y, $0.y - cy) })
        descriptor.primitives = .triangles(PlanGeometry.triangulate(flat))
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        return ModelEntity(mesh: mesh, materials: [Self.unlit(.white, opacity: opacity, depth: false)])
    }

    // MARK: Building

    private func rnd(_ a: Float = 0, _ b: Float = 1) -> Float {
        seed = seed &* 1664525 &+ 1013904223
        return a + (b - a) * Float(seed) / 4294967296
    }

    private func build(forHome: Bool) {
        root.addChild(sketch)
        sketch.addChild(unfurnished)
        root.addChild(foundation)
        foundation.isEnabled = false
        for _ in HouseLayout.floors {
            let layer = Entity()
            occupancyLayers.append(layer)
            unfurnished.addChild(layer)
        }
        root.addChild(ground)
        root.addChild(highlightGroup)
        root.addChild(sensors)
        root.addChild(people)
        sketch.addChild(partyWalls)
        sketch.addChild(facades)
        for index in 0..<model.layerCount {
            let layer = Entity()
            layers.append(layer)
            (index == model.layerCount - 1 ? sketch : unfurnished).addChild(layer)
        }
        let brick = brickTexture()

        // Solids, merged into one mesh per layer, material and face direction (each direction gets its
        // own shade of the material, as the prototype's sun and sky give it).
        var solids: [SolidKey: MeshParts] = [:]
        var edges: [[(SIMD3<Float>, SIMD3<Float>, Bool)]] = Array(repeating: [], count: model.layerCount)
        var partyEdges: [(SIMD3<Float>, SIMD3<Float>, Bool)] = []
        var facadeEdges: [(SIMD3<Float>, SIMD3<Float>, Bool)] = []

        for box in model.boxes {
            let a = world(box.a), c = world(box.b)
            let lo = simd_min(a, c), hi = simd_max(a, c)
            let rearTop = box.rearTop.map { $0 - model.sidewalk } ?? hi.y
            let layer = model.layer(ofHeight: min(box.a.z, box.b.z))
            for face in Face.allCases {
                let group = box.isPartyWall ? SolidKey.partyWalls : box.isFacade ? SolidKey.facades : layer
                let key = SolidKey(layer: group, kind: box.kind, face: face)
                solids[key, default: MeshParts()].add(face: face, lo: lo, hi: hi, rearTop: rearTop,
                                                      brick: box.kind == "brick")
            }
            guard box.edges else { continue }
            let X = [lo.x, hi.x], Z = [lo.z, hi.z]
            func Y(_ i: Int, _ k: Int) -> Float { i == 0 ? lo.y : (k == 0 ? rearTop : hi.y) }
            var list: [(SIMD3<Float>, SIMD3<Float>, Bool)] = []
            for i in 0..<2 {
                for j in 0..<2 {
                    list.append(([X[0], Y(i, j), Z[j]], [X[1], Y(i, j), Z[j]], false))
                    list.append(([X[i], Y(0, j), Z[j]], [X[i], Y(1, j), Z[j]], false))
                    list.append(([X[i], Y(j, 0), Z[0]], [X[i], Y(j, 1), Z[1]], false))
                }
            }
            if box.isPartyWall { partyEdges += list } else if box.isFacade { facadeEdges += list } else { edges[layer] += list }
        }
        // A drawn line belongs to the layer its top end is in, so nothing is left standing above a cut.
        for line in model.lines {
            let item = (world(line.a), world(line.b), line.isLong)
            if line.isPartyWall {
                partyEdges.append(item)
            } else if line.isFacade {
                facadeEdges.append(item)
            } else {
                edges[model.layer(ofHeight: max(line.a.z, line.b.z) - 0.3)].append(item)
            }
        }

        for (key, parts) in solids where !parts.positions.isEmpty {
            guard let material = material(for: key, brick: brick), let mesh = parts.mesh() else { continue }
            let entity = ModelEntity(mesh: mesh, materials: [material])
            let parent = key.layer == SolidKey.partyWalls ? partyWalls : key.layer == SolidKey.facades ? facades : layers[key.layer]
            parent.addChild(entity)
        }
        for (index, list) in edges.enumerated() { addSketch(list, to: layers[index]) }
        addSketch(partyEdges, to: partyWalls)
        addSketch(facadeEdges, to: facades)
        buildFoundation()
        addGround()
        if !forHome { addSensors() }
    }

    /// The furnished meshes start at the parlor. Retain the stone base, stoop
    /// and garden deck from the plan, with the party walls cut at that level.
    private func buildFoundation() {
        guard let parlor = model.level(of: HouseLayout.parlor.id)?.level else { return }
        let depth = Float(HouseLayout.depth)
        let colors: [String: UInt32] = ["wall": 0xAC9582, "stone": 0xD6C0A5, "deck": 0x966849,
                                        "glass": 0x466279, "door": 0x453B35, "floor": 0xEAD7BD]
        var solids: [SolidKey: MeshParts] = [:]
        for box in model.boxes {
            var a = simd_min(box.a, box.b), b = simd_max(box.a, box.b)
            if box.kind == "floor" {
                // Complete each slab beneath the finished flooring, preserving stairwells.
                guard model.floors.contains(where: { $0.level == b.z }) else { continue }
                b.z -= 0.54
            } else {
                guard a.z < parlor, box.isPartyWall || box.isFacade || b.y <= 0 || a.y >= depth else { continue }
                b.z = min(b.z, parlor)
            }
            a = world(a)
            b = world(b)
            for face in Face.allCases {
                let key = SolidKey(layer: 0, kind: box.kind, face: face)
                solids[key, default: MeshParts()].add(face: face, lo: a, hi: b, rearTop: b.y, brick: false)
            }
        }
        for (key, parts) in solids {
            guard let mesh = parts.mesh(), let color = colors[key.kind] else { continue }
            let paint = Self.unlit(Self.shaded(color, key.face.shade), opacity: 1, depth: true)
            foundation.addChild(ModelEntity(mesh: mesh, materials: [paint]))
        }
        var rails: [SIMD3<Float>] = []
        for line in model.lines where !line.isLong && !line.isPartyWall {
            guard min(line.a.y, line.b.y) >= depth || max(line.a.y, line.b.y) <= 0,
                  max(line.a.z, line.b.z) <= parlor + (line.isFacade ? 0 : 3) else { continue }
            rails += [world(line.a), world(line.b)]
        }
        if let iron = Self.lineEntity(rails, opacity: 1, color: Self.shaded(0x584C42, 1)) {
            foundation.addChild(iron)
        }
    }

    /// Each edge drawn two or three times, a little off true and running past its ends.
    private func addSketch(_ list: [(SIMD3<Float>, SIMD3<Float>, Bool)], to parent: Entity) {
        for (passes, wobble, opacity) in [(1, Float(0.03), Float(0.95)), (2, Float(0.09), Float(0.4))] {
            var points: [SIMD3<Float>] = []
            for (a, b, long) in list {
                let length = simd_distance(a, b)
                guard length > 0.01 else { continue }
                let dir = (b - a) / length
                for _ in 0..<(passes + (long ? 1 : 0)) {
                    let over: (Float, Float) = long ? (rnd(2, 7), rnd(2, 7))
                        : length < 1.5 ? (rnd(0, 0.12), rnd(0, 0.12)) : (rnd(0.1, 0.7), rnd(0.1, 0.7))
                    let jitter = { SIMD3<Float>(self.rnd(-wobble, wobble), self.rnd(-wobble, wobble), self.rnd(-wobble, wobble)) }
                    points.append(a - dir * over.0 + jitter())
                    points.append(b + dir * over.1 + jitter())
                }
            }
            if let entity = Self.lineEntity(points, opacity: opacity) { parent.addChild(entity) }
        }
    }

    /// A faint grid every 10 ft, stepping down to the garden behind the house.
    private func addGround() {
        let f = model.footprint
        let hz = (f[3] - f[1]) / 2
        let gardenY = model.garden - model.sidewalk
        var points: [SIMD3<Float>] = []
        let reach = GridFade.reach
        for g in stride(from: -reach, through: reach, by: 10) {
            points += [[g, 0, -hz], [g, 0, reach]]
            points += [[g, gardenY, -reach], [g, gardenY, -hz]]
            let y = g < -hz ? gardenY : 0
            points += [[-reach, y, g], [reach, y, g]]
        }
        if let grid = try? HouseGrid(lines: points) {
            self.grid = grid
            ground.addChild(grid.entity)
        } else if let entity = Self.lineEntity(points, opacity: 0.05) {
            ground.addChild(entity)
        }
    }

    /// Each presence sensor as a small dot on its wall with a line the way it faces. Each floor's
    /// sensors are a group of their own, so they lift off with the floor.
    private func addSensors() {
        let dot = MeshResource.generateSphere(radius: 0.35)
        let color = UIColor(Palette.warning)
        let material = Self.unlit(color, opacity: 1, depth: true)
        for floor in HouseLayout.floors {
            let group = Entity()
            sensorLayers.append(group)
            sensors.addChild(group)
            guard let level = model.level(of: floor.id)?.level else { continue }
            for sensor in floor.sensors {
                let at = world([Float(sensor.at.x), Float(sensor.at.y), level + 6.5])
                let marker = ModelEntity(mesh: dot, materials: [material])
                marker.position = at
                let mount = Entity()
                mount.name = HouseLayout.room(matching: sensor.name)?.0.id ?? ""
                group.addChild(mount)
                mount.addChild(marker)
                // Facing is measured in the plan: 0 toward the far wall (+x), 90 toward the street (+y).
                let angle = Float(sensor.facing) * .pi / 180
                let facing = simd_normalize(SIMD3<Float>(cos(angle), -0.35, sin(angle)))
                if let ray = Self.lineEntity([at, at + facing * 3.5], opacity: 1, color: color) { mount.addChild(ray) }
            }
        }
        sensors.isEnabled = false
    }

    // MARK: Materials and meshes

    private struct SolidKey: Hashable {
        /// In place of a layer, for the walls that are shown and hidden on their own.
        static let partyWalls = -1, facades = -2
        let layer: Int
        let kind: String
        let face: Face
    }

    private static let baseColors: [String: UInt32] = [
        "wall": 0x6F7175, "partition": 0xB9BBBF, "chimney": 0xB9BBBF, "floor": 0x3D3F43, "stone": 0x8D8F93,
        "deck": 0x5B5D61, "door": 0x24262A, "glass": 0x0B1322, "brick": 0xFFFFFF,
    ]

    private func material(for key: SolidKey, brick: TextureResource?) -> RealityKit.Material? {
        let shade = key.face.shade
        switch key.kind {
        case "partition": return Self.unlit(Self.shaded(0xB9BBBF, shade), opacity: 0.22, depth: false)
        case "chimney": return Self.unlit(Self.shaded(0xB9BBBF, shade), opacity: 0.3, depth: false)
        case "glass":
            // The prototype's glass is dark with a blue glint where the sun catches it.
            let glint = UIColor(red: 0.2, green: 0.33, blue: 0.66, alpha: 1)
            return Self.unlit(Self.shaded(0x0B1322, 1).blended(with: glint, amount: CGFloat(max(0, shade - 0.6))),
                              opacity: 1, depth: true)
        case "brick":
            var material = UnlitMaterial(applyPostProcessToneMap: false)
            if let brick {
                var sampler = MaterialParameters.Texture.Sampler()
                sampler.modify { $0.sAddressMode = .repeat; $0.tAddressMode = .repeat; $0.mipFilter = .linear;
                                 $0.minFilter = .linear; $0.magFilter = .linear }
                material.color = .init(tint: Self.shaded(0xFFFFFF, shade), texture: .init(brick, sampler: sampler))
            }
            material.faceCulling = .none
            return material
        default:
            return Self.unlit(Self.shaded(Self.baseColors[key.kind] ?? 0x8D8F93, shade), opacity: 1, depth: true)
        }
    }

    /// The color a Lambert surface of `hex` shows at `shade` (computed in linear light, as three.js does).
    static func shaded(_ hex: UInt32, _ shade: Float) -> UIColor {
        func channel(_ v: UInt32) -> CGFloat {
            let s = Float(v & 0xFF) / 255
            let linear = s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
            let lit = min(linear * shade, 1)
            let out = lit <= 0.0031308 ? lit * 12.92 : 1.055 * pow(lit, 1 / 2.4) - 0.055
            return CGFloat(out)
        }
        return UIColor(red: channel(hex >> 16), green: channel(hex >> 8), blue: channel(hex), alpha: 1)
    }

    static func unlit(_ color: UIColor, opacity: Float, depth: Bool) -> UnlitMaterial {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: color)
        if opacity < 1 { material.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
        material.writesDepth = depth
        material.faceCulling = .none
        return material
    }

    /// Line segments (pairs of points) as one mesh of real lines, a hairline at any distance.
    static func lineEntity(_ points: [SIMD3<Float>], opacity: Float, color: UIColor = .white) -> ModelEntity? {
        guard points.count >= 2 else { return nil }
        var descriptor = LowLevelMesh.Descriptor()
        descriptor.vertexAttributes = [.init(semantic: .position, format: .float3, offset: 0)]
        descriptor.vertexLayouts = [.init(bufferIndex: 0, bufferStride: MemoryLayout<SIMD3<Float>>.stride)]
        descriptor.vertexCapacity = points.count
        descriptor.indexCapacity = points.count
        descriptor.indexType = .uint32
        guard let mesh = try? LowLevelMesh(descriptor: descriptor) else { return nil }
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { raw in
            let buffer = raw.bindMemory(to: SIMD3<Float>.self)
            for (i, p) in points.enumerated() { buffer[i] = p }
        }
        mesh.withUnsafeMutableIndices { raw in
            let buffer = raw.bindMemory(to: UInt32.self)
            for i in points.indices { buffer[i] = UInt32(i) }
        }
        var lo = points[0], hi = points[0]
        for p in points { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        mesh.parts.replaceAll([LowLevelMesh.Part(indexCount: points.count, topology: .line,
                                                 bounds: BoundingBox(min: lo, max: hi))])
        guard let resource = try? MeshResource(from: mesh) else { return nil }
        return ModelEntity(mesh: resource, materials: [unlit(color, opacity: opacity, depth: opacity >= 0.9)])
    }

    /// Brick for the street facade, to scale: bricks 8" long in courses 2 2/3" high, running bond.
    private func brickTexture() -> TextureResource? {
        let size = 512, cols = 4, rows = 8
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f
        }())
        let image = renderer.image { context in
            let g = context.cgContext
            let bw = CGFloat(size) / CGFloat(cols), bh = CGFloat(size) / CGFloat(rows)
            for r in 0..<rows {
                for i in -1..<cols {
                    let tone = CGFloat(111 + Int(rnd(-7, 7).rounded())) / 255
                    g.setFillColor(UIColor(red: tone, green: tone + 2 / 255, blue: tone + 6 / 255, alpha: 1).cgColor)
                    g.fill(CGRect(x: (CGFloat(i) + CGFloat(r % 2) / 2) * bw, y: CGFloat(r) * bh, width: bw, height: bh))
                    if i == cols - 1 && r % 2 == 1 { g.fill(CGRect(x: -bw / 2, y: CGFloat(r) * bh, width: bw, height: bh)) }
                }
            }
            g.setStrokeColor(UIColor(white: 1, alpha: 0.2).cgColor)
            g.setLineWidth(3)
            for r in 0..<rows {
                g.move(to: CGPoint(x: 0, y: CGFloat(r) * bh)); g.addLine(to: CGPoint(x: CGFloat(size), y: CGFloat(r) * bh))
                for i in 0...cols {
                    let x = (CGFloat(i) + CGFloat(r % 2) / 2) * bw
                    g.move(to: CGPoint(x: x, y: CGFloat(r) * bh)); g.addLine(to: CGPoint(x: x, y: CGFloat(r + 1) * bh))
                }
            }
            g.strokePath()
        }
        guard let cgImage = image.cgImage else { return nil }
        return try? TextureResource(image: cgImage, options: .init(semantic: .color))
    }
}

/// The six faces of a box, each with the shade the prototype's lights give it.
enum Face: CaseIterable {
    case right, left, top, bottom, front, back

    var normal: SIMD3<Float> {
        switch self {
        case .right: [1, 0, 0]
        case .left: [-1, 0, 0]
        case .top: [0, 1, 0]
        case .bottom: [0, -1, 0]
        case .front: [0, 0, 1]
        case .back: [0, 0, -1]
        }
    }

    /// Ambient 1.5 plus a sun of 2.0 from (-40, 70, 120), over pi, as three.js lights a Lambert surface.
    var shade: Float {
        let sun = simd_normalize(SIMD3<Float>(-40, 70, 120))
        return (1.5 + 2.0 * max(0, simd_dot(normal, sun))) / .pi
    }
}

/// Vertices and triangles collected for one merged mesh.
private struct MeshParts {
    var positions: [SIMD3<Float>] = []
    var uvs: [SIMD2<Float>] = []
    var indices: [UInt32] = []

    /// Adds one face of a box. The top of a box with a sloping top drops to `rearTop` at the rear.
    mutating func add(face: Face, lo: SIMD3<Float>, hi: SIMD3<Float>, rearTop: Float, brick: Bool) {
        func top(_ z: Float) -> Float { z == lo.z ? rearTop : hi.y }
        let corners: [SIMD3<Float>]
        switch face {
        case .right: corners = [[hi.x, lo.y, lo.z], [hi.x, lo.y, hi.z], [hi.x, top(hi.z), hi.z], [hi.x, top(lo.z), lo.z]]
        case .left: corners = [[lo.x, lo.y, hi.z], [lo.x, lo.y, lo.z], [lo.x, top(lo.z), lo.z], [lo.x, top(hi.z), hi.z]]
        case .top: corners = [[lo.x, top(hi.z), hi.z], [hi.x, top(hi.z), hi.z], [hi.x, top(lo.z), lo.z], [lo.x, top(lo.z), lo.z]]
        case .bottom: corners = [[lo.x, lo.y, lo.z], [hi.x, lo.y, lo.z], [hi.x, lo.y, hi.z], [lo.x, lo.y, hi.z]]
        case .front: corners = [[lo.x, lo.y, hi.z], [hi.x, lo.y, hi.z], [hi.x, top(hi.z), hi.z], [lo.x, top(hi.z), hi.z]]
        case .back: corners = [[hi.x, lo.y, lo.z], [lo.x, lo.y, lo.z], [lo.x, top(lo.z), lo.z], [hi.x, top(lo.z), lo.z]]
        }
        let base = UInt32(positions.count)
        positions += corners
        if brick {
            // Bricks run along the facade: u along the wall, v up it, both in brick-texture repeats.
            let tw: Float = 8.0 / 12 * 4, th: Float = 8.0 / 36 * 8
            let side = face == .left || face == .right, flat = face == .top || face == .bottom
            uvs += corners.map { SIMD2((side ? $0.z : $0.x) / tw, (flat ? $0.z : $0.y) / th) }
        }
        indices += [base, base + 1, base + 2, base, base + 2, base + 3]
    }

    func mesh() -> MeshResource? {
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffer(positions)
        if !uvs.isEmpty { descriptor.textureCoordinates = MeshBuffer(uvs) }
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}

private extension UIColor {
    func blended(with other: UIColor, amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = min(max(amount, 0), 1)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: 1)
    }
}
