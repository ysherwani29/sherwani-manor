import SwiftUI
import WidgetKit

// The three large widgets, from "Large: your five everyday actions" in the widget designs.

/// A. Everything, camera on top: the still, the door with its button, who is where, and Shades.
struct LargeCameraView: View {
    let entry: HouseEntry

    var body: some View {
        WidgetFrame(entry: entry, design: Design.large) { house in
            VStack(spacing: 0) {
                StillTile(isWide: true)
                    .frame(height: 158)
                Spacer(minLength: 0)
                DoorRow(house: house)
                Spacer(minLength: 0)
                PeopleChips(people: house.people)
                Spacer(minLength: 0)
                LinkRow(title: "Shades", symbol: Symbol.shades, note: house.shadesNote, link: .shades)
            }
        }
    }
}

/// B. Rows, no picture: the door, who is where, a row for the camera, and each room's shades.
struct LargeRowsView: View {
    let entry: HouseEntry
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        WidgetFrame(entry: entry, design: Design.large) { house in
            let look = Look(isFullColor: mode == .fullColor, isStale: entry.isStale)
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Caption(text: "Sherwani Manor")
                    Spacer(minLength: 0)
                    ReadTime(house: house, prefix: "Updated ", size: 12)
                }
                Spacer(minLength: 0)
                DoorRow(house: house, showsTime: false)
                    .padding(10)
                    .background(look.chip, in: .rect(cornerRadius: 16))
                Spacer(minLength: 0)
                PeopleChips(people: house.people)
                Spacer(minLength: 0)
                LinkRow(title: "Front Door camera", symbol: Symbol.camera, note: cameraNote, link: .frontCamera)
                Spacer(minLength: 0)
                ShadesPanel(house: house)
                    .frame(height: 112)
            }
        }
    }

    /// When the camera's last still was taken; "Live" with none kept.
    private var cameraNote: String {
        entry.still.map { HouseSnapshot.timeText($0.date, now: entry.date) } ?? "Live"
    }
}

/// C. The whole house: every floor with each person in their room and the lock at the front door.
struct LargeHouseView: View {
    let entry: HouseEntry

    var body: some View {
        WidgetFrame(entry: entry, design: Design.large) { house in
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Caption(text: "Who's home")
                    Spacer(minLength: 0)
                    ReadTime(house: house, prefix: "\(house.peopleHome) home · ", size: 12)
                }
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(HouseLayout.floors.enumerated()), id: \.element.id) { index, floor in
                        if index > 0 { Spacer(minLength: 0) }
                        FloorColumn(floor: floor, house: house)
                    }
                }
                Spacer(minLength: 0)
                DoorRow(house: house, showsTime: false)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    LinkButton(title: "Camera", symbol: Symbol.camera, link: .frontCamera)
                    LinkButton(title: "Shades", symbol: Symbol.shades, link: .shades)
                }
            }
        }
    }
}

/// One floor's plan with its name and who is on it.
struct FloorColumn: View {
    let floor: Floor
    let house: HouseSnapshot
    @Environment(\.look) private var look

    var body: some View {
        let people = house.people(onFloor: floor.id)
        VStack(alignment: .leading, spacing: 7) {
            FloorPlan(floor: floor, house: house)
            VStack(alignment: .leading, spacing: 1) {
                Text(floor.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(people.isEmpty ? look.secondary : look.text)
                Text(Self.who(people))
                    .font(.system(size: 11))
                    .foregroundStyle(look.secondary)
                    .minimumScaleFactor(0.75)
            }
            .lineLimit(1)
            .frame(width: FloorPlan.width, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(floor.name): \(Self.who(people))")
    }

    /// "Morgan · Kitchen" for one person in a room, "Morgan" when the room is not known,
    /// "Robin & Morgan" for more than one, and "Nobody".
    static func who(_ people: [HouseSnapshot.PersonPlace]) -> String {
        switch people.count {
        case 0: return "Nobody"
        case 1:
            let person = people[0]
            guard let room = person.roomId.flatMap({ HouseLayout.room(id: $0)?.0.name }) else { return person.name }
            return "\(person.name) · \(room)"
        default: return people.map(\.name).joined(separator: " & ")
        }
    }
}

/// A floor of the house from the app's own plan, the street at the bottom: rooms as tiles, the ones
/// with someone in them lit, each person's initial where the plan puts people in that room, and the
/// lock's state at the front door.
struct FloorPlan: View {
    let floor: Floor
    let house: HouseSnapshot
    @Environment(\.look) private var look

    /// The plan's width in the design; its height follows from the house's proportions.
    static let width: CGFloat = 82
    static var scale: CGFloat { width / HouseLayout.width }
    static var height: CGFloat { HouseLayout.depth * scale }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3)
                .fill(look.isFullColor ? Ink.planGround : .clear)
                .padding(-1)
            ForEach(floor.rooms) { room in
                let outline = RoomOutline(points: room.points, scale: Self.scale)
                outline.fill(fill(room))
                if look.isFullColor {
                    outline.stroke(Ink.planGround, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                }
            }
            ForEach(floor.rooms) { room in
                let people = house.people(inRoom: room.id)
                ForEach(Array(people.enumerated()), id: \.element.id) { index, person in
                    // Two people in one room stand side by side.
                    let shift = (CGFloat(index) - CGFloat(people.count - 1) / 2) * 13
                    PersonDot(person: person, size: 18)
                        .overlay(Circle().strokeBorder(look.isFullColor ? Ink.dark : .clear, lineWidth: 2).padding(-1))
                        .position(x: room.marker.x * Self.scale + shift, y: room.marker.y * Self.scale)
                }
            }
            if let badge = floor.doors.first(where: { $0.id == "front_door" })?.badge {
                let color = look.tone(house.door.overallTone)
                Circle()
                    .fill(look.isFullColor ? Ink.dark : .white.opacity(0.3))
                    .overlay(Circle().strokeBorder(color, lineWidth: 2))
                    .overlay(Glyph(name: Symbol.door(house.door.lock), box: 10.5, color: color))
                    .frame(width: 19, height: 19)
                    .position(x: badge.x * Self.scale, y: badge.y * Self.scale)
            }
        }
        .frame(width: Self.width, height: Self.height)
        .accessibilityHidden(true)
    }

    private func fill(_ room: Room) -> AnyShapeStyle {
        let isLit = !house.people(inRoom: room.id).isEmpty
        guard look.isFullColor else {
            return AnyShapeStyle(Color.white.opacity(isLit ? 0.55 : room.kind == .room ? 0.18 : 0.1))
        }
        guard isLit else { return AnyShapeStyle(room.kind == .room ? Ink.button : Ink.planMinor) }
        // The glow runs from the top of the room to its bottom, not of the whole floor.
        let ys = room.points.map(\.y)
        let top = (ys.min() ?? 0) / HouseLayout.depth, bottom = (ys.max() ?? HouseLayout.depth) / HouseLayout.depth
        return AnyShapeStyle(LinearGradient(colors: [Ink.lit, Ink.litEnd],
                                            startPoint: UnitPoint(x: 0.5, y: top), endPoint: UnitPoint(x: 0.5, y: bottom)))
    }
}

/// A room's outline, from its corners in feet.
struct RoomOutline: Shape {
    let points: [CGPoint]
    let scale: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.x * scale, y: $0.y * scale) })
        path.closeSubpath()
        return path
    }
}
