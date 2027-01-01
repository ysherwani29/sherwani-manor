import SwiftUI
import WidgetKit

// The three medium widgets, from "Medium: your five everyday actions" in the widget designs.

/// A. All five, evenly: the door and who is where on top, then Unlock, Camera and Shades.
struct MediumEverydayView: View {
    let entry: HouseEntry

    var body: some View {
        WidgetFrame(entry: entry, design: Design.medium) { house in
            let door = house.door
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    HStack(spacing: 10) {
                        LockCircle(door: door)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(door.title).font(.system(size: 19, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                            HStack(spacing: 7) {
                                StatePill(door: door)
                                ReadTime(house: house)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(house.people.prefix(2)) { WhoRow(person: $0) }
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    DoorButton(door: door, height: 64, isStacked: true)
                    TallLinkButton(title: "Camera", symbol: Symbol.camera, link: .frontCamera)
                    TallLinkButton(title: "Shades", symbol: Symbol.shades, link: .shades, note: house.shadesNote)
                }
            }
        }
    }
}

/// B. Camera first: the Front Door camera's last still, then the door, Unlock and Shades.
struct MediumCameraView: View {
    let entry: HouseEntry

    var body: some View {
        WidgetFrame(entry: entry, design: Design.medium) { house in
            let door = house.door
            HStack(spacing: 14) {
                StillTile()
                    .frame(width: 138, height: 138)
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Caption(text: "Front door")
                        Spacer(minLength: 0)
                        PeopleDots(people: house.people, size: 20)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 5) {
                        DoorWord(door: door)
                        HStack(spacing: 7) {
                            StatePill(door: door)
                            ReadTime(house: house)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        DoorButton(door: door, fontSize: 13, padding: 4, fills: true)
                        LinkButton(title: "Shades", symbol: Symbol.shades, link: .shades)
                    }
                }
            }
        }
    }
}

/// C. Shades at a glance: the door on the left; on the right each room's shades, to read.
struct MediumShadesView: View {
    let entry: HouseEntry

    var body: some View {
        WidgetFrame(entry: entry, design: Design.medium) { house in
            let door = house.door
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Caption(text: "Front door")
                            Spacer(minLength: 0)
                            PeopleDots(people: house.people, size: 18)
                        }
                        DoorWord(door: door)
                        StatePill(door: door)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        DoorButton(door: door, padding: 4, fills: true)
                        IconLinkButton(symbol: Symbol.camera, link: .frontCamera, label: "Front Door camera")
                    }
                }
                .frame(width: 134)
                ShadesPanel(house: house, usesShortNames: true, fontSize: 12.5, spacing: 7)
            }
        }
    }
}
