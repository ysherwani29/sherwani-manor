import RealityKit
import UIKit

struct InteriorOptions: Equatable {
    var furniture = true
    var pendants = true
    var overhead = false
    var nook = false
}

/// These are readings only. No gesture in the model operates a device.
struct ParlorReadings: Equatable {
    var doorOpen: Bool?
    var loweredTV: Bool?
    /// Whether the Matic is on its dock. Home Assistant has no reading of where it is otherwise.
    var maticDocked: Bool?

    init(doorOpen: Bool? = nil, lastLower: Date? = nil, lastRaise: Date? = nil, maticDocked: Bool? = nil) {
        self.doorOpen = doorOpen
        self.maticDocked = maticDocked
        // Home Assistant reports the last script invocation, not physical position.
        if lastLower != lastRaise { loweredTV = (lastLower ?? .distantPast) > (lastRaise ?? .distantPast) }
    }

    @MainActor
    init(store: HomeStore) {
        guard store.canSendCommands else { self.init(); return }
        self.init(doorOpen: store.isFrontDoorOpen,
                  lastLower: store.lastRun(.tv(lowering: true, room: "living_room")),
                  lastRaise: store.lastRun(.tv(lowering: false, room: "living_room")),
                  maticDocked: MaticStatus(store: store).isDocked)
    }
}

/// Prepare the floors one at a time while the exterior is on screen. Only
/// RealityKit resources need the main actor. Home and the room browser share
/// this cache because they take turns owning the same renderer.
@MainActor
final class InteriorLibrary {
    private var floors: [String: InteriorScene] = [:]

    func prepare() {
        Task { [weak self] in
            for id in HouseLayout.floors.map(\.id) {
                guard self != nil else { return }
                guard self?.floors[id] == nil else { continue }
                let data = await Task.detached(priority: .utility) {
                    try? InteriorScene.Resources(floorID: id)
                }.value
                guard let self, let data, floors[id] == nil else { continue }
                floors[id] = try? InteriorScene(resources: data)
            }
        }
    }

    func floor(_ id: String) -> InteriorScene? {
        if let floor = floors[id] { return floor }
        // Direct room links can arrive before the warm-up finishes.
        let floor = try? InteriorScene(floorID: id)
        floors[id] = floor
        return floor
    }
}

/// A floor cutaway that lives in the same coordinates as the exterior sketch.
/// Each room owns its floor and trim. The nook shares the kitchen's devices and presence.
@MainActor
final class InteriorScene {
    let root = Entity()
    private let pieces: [(part: InteriorModel.Part, entity: ModelEntity)]
    private let shaded, flat: UnlitMaterial
    private var roomID: String?
    private var stacked = false
    private var options = InteriorOptions()
    private var readings: ParlorReadings?
    private var tallSides: Set<InteriorModel.Side>?
    private var lastCamera: SIMD3<Float>?

    struct Resources {
        let parts: [InteriorModel.Part]
        let shaded, flat: CGImage

        init(floorID: String) throws {
            let model = try InteriorModel.load(floorID: floorID)
            parts = model.parts
            shaded = try model.palette(flat: false)
            flat = try model.palette(flat: true)
        }
    }

    convenience init(floorID: String) throws {
        try self.init(resources: Resources(floorID: floorID))
    }

    init(resources: Resources) throws {
        func material(_ image: CGImage) throws -> UnlitMaterial {
            let texture = try TextureResource(image: image, options: .init(semantic: .color, mipmapsMode: .none))
            var material = UnlitMaterial(applyPostProcessToneMap: false)
            material.color = .init(tint: .white, texture: .init(texture))
            material.faceCulling = .none
            return material
        }
        let paint = try material(resources.shaded)
        shaded = paint
        flat = try material(resources.flat)
        pieces = try resources.parts.map { ($0, try $0.makeEntity(material: paint)) }
        for (_, entity) in pieces { root.addChild(entity) }
    }

    func show(roomID: String?, options: InteriorOptions, stacked: Bool = false) {
        self.stacked = stacked
        self.roomID = roomID.flatMap { id in pieces.contains { $0.part.roomID == id } ? id : nil }
        if self.options.furniture != options.furniture {
            for (part, entity) in pieces where part.kind == .floor {
                entity.model?.materials = [options.furniture ? shaded : flat]
            }
        }
        self.options = options
        tallSides = nil
    }

    func update(_ new: ParlorReadings, animated: Bool) {
        guard readings != new else { return }
        for (part, entity) in pieces {
            var transform = Transform(translation: part.origin)
            let hasReading: Bool
            switch part.kind {
            case .door:
                guard readings == nil || new.doorOpen != readings?.doorOpen else { continue }
                hasReading = new.doorOpen != nil
                if new.doorOpen == true { transform.rotation = simd_quatf(angle: 1.28, axis: [0, 1, 0]) }
            case .tv:
                guard readings == nil || new.loweredTV != readings?.loweredTV else { continue }
                hasReading = new.loweredTV != nil
                if new.loweredTV == true { transform.translation += [-1.25, -2.25, 0] }
            default: continue
            }
            entity.stopAllAnimations()
            if animated && hasReading && readings != nil && entity.isEnabledInHierarchy && !UIAccessibility.isReduceMotionEnabled {
                entity.move(to: transform, relativeTo: root, duration: 0.65, timingFunction: .easeInOut)
            } else {
                entity.transform = transform
            }
        }
        let maticMoved = new.maticDocked != readings?.maticDocked
        readings = new
        // The robot is drawn on its dock unless the readings say it is out. `cutWalls` shows and hides
        // every piece, so have it decide again from where the camera last was.
        if maticMoved, let lastCamera {
            tallSides = nil
            cutWalls(toward: lastCamera)
        }
    }

    /// Drop the walls between the viewer and the room as the camera orbits.
    /// A floor seen on its own has low sills. In the stacked view the far
    /// walls stay up so each storey has a backdrop behind its furniture.
    func cutWalls(toward camera: SIMD3<Float>) {
        lastCamera = camera
        var sides = Set<InteriorModel.Side>()
        if camera.y < 0.97 {
            if camera.x < -0.08 { sides.insert(.far) }
            if camera.x > 0.08 { sides.insert(.stairs) }
            if camera.z < -0.08 { sides.insert(.street) }
            if camera.z > 0.08 { sides.insert(.rear) }
            if sides.isSuperset(of: [.rear, .far]) { sides.insert(.rearFar) }
            if sides.isSuperset(of: [.rear, .stairs]) { sides.insert(.rearStairs) }
            if sides.isSuperset(of: [.street, .stairs]) { sides.insert(.streetStairs) }
        }
        guard sides != tallSides else { return }
        tallSides = sides
        for (part, entity) in pieces {
            let belongs = options.nook ? part.room == "nook" : roomID == nil || part.roomID == roomID
            var visible = belongs
            if belongs {
                switch part.kind {
                case .wall, .cut:
                    let full = (stacked || roomID != nil) && part.side.map(sides.contains) == true
                    visible = (part.kind == .wall) == full
                case .threshold: visible = roomID == "kitchen"
                case .furniture:
                    // Tall shelves against the near wall drop to their base cabinets.
                    visible = options.furniture && (part.side == nil || part.side.map(sides.contains) == true)
                case .ceiling: visible = options.pendants && !options.overhead && roomID != nil
                case .pendant: visible = options.pendants && !options.overhead
                case .matic: visible = readings?.maticDocked != false
                default: break
                }
            }
            entity.isEnabled = visible
        }
    }

    func hit(ray: (origin: SIMD3<Float>, direction: SIMD3<Float>)) -> InteriorModel.Part? {
        var nearest = Float.infinity
        var result: InteriorModel.Part?
        for (part, entity) in pieces where entity.isEnabled {
            let start = entity.convert(position: ray.origin, from: nil)
            let direction = entity.convert(direction: ray.direction, from: nil)
            if let d = part.hitDistance(from: start, direction: direction), d < nearest {
                result = part
                nearest = d
            }
        }
        return result
    }

    private var angles: (Float, Float) {
        if options.overhead { return (-90, 89.5) }
        if options.nook { return (-141, 34) }
        switch roomID {
        case "living_room": return (-56, 32)
        case "dining_room": return (-60, 33)
        case "kitchen": return (137, 38)
        case "entry_hall": return (119, 38)
        case "powder_room": return (33, 28)
        case "vestibule": return (155, 28)
        case "primary_bedroom": return (-56, 35)
        case "primary_bath": return (-46, 32)
        case "primary_closet": return (-61, 37)
        case "guest_bedroom": return (155, 36)
        case "bath_2": return (44, 29)
        case "bath_3": return (57, 33)
        case "hall_2": return (-115, 42)
        case "hall_3": return (63, 40)
        case "office": return (-130, 34)
        case "laundry": return (-50, 30)
        case "playroom": return (32, 36)
        case "studio": return (-50, 32)
        default: return (-104, 51)
        }
    }

    /// Fit the active meshes into the perspective frustum, including their depth.
    /// Centre the projected bounds so a tall wall doesn't leave an empty foreground.
    func cameraView(aspect: Float, verticalFOV: Float) -> CameraView {
        let (azimuth, elevation) = angles
        let a = azimuth * .pi / 180, e = elevation * .pi / 180
        let eye = SIMD3(sin(a) * cos(e), sin(e), cos(a) * cos(e))
        cutWalls(toward: eye)
        let right = normalize(cross(SIMD3<Float>(0, 1, 0), eye)), up = cross(eye, right)
        let height = tan(verticalFOV * .pi / 360) * 0.91, width = height * aspect
        var left = Float.infinity, bottom = left, back = left
        var rightEdge = -left, top = -left, front = -left
        for (part, entity) in pieces where entity.isEnabled {
            for x in [part.lo.x, part.hi.x] {
                for y in [part.lo.y, part.hi.y] {
                    for z in [part.lo.z, part.hi.z] {
                        let point = entity.convert(position: [x, y, z], to: root)
                        let u = dot(point, right), v = dot(point, up), d = dot(point, eye)
                        left = min(left, u - width * d)
                        rightEdge = max(rightEdge, u + width * d)
                        bottom = min(bottom, v - height * d)
                        top = max(top, v + height * d)
                        back = min(back, d)
                        front = max(front, d)
                    }
                }
            }
        }
        let distance = max((rightEdge - left) / (2 * width), (top - bottom) / (2 * height))
        let center = root.position + right * ((left + rightEdge) / 2) + up * ((bottom + top) / 2)
        return CameraView(position: center + eye * distance, target: center + eye * ((front + back) / 2))
    }
}
