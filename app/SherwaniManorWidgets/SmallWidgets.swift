import SwiftUI
import WidgetKit

// The two small widgets. Small is the one size HomeView and CarPlay show, and they show it away from
// the phone, where a tap may do nothing and Face ID is out of reach. So each says everything at a
// glance, and the only button is Lock, which runs by itself (see `DoorDisplay.smallWidgetAction`).

/// The Front Door camera's last still over the lock's state, whether the door is shut, and when the bell
/// last rang. Lock appears while the door is unlocked and shut; Unlock never does.
struct SmallFrontDoorView: View {
    let entry: HouseEntry

    var body: some View {
        WidgetFrame(entry: entry, design: Design.small) { house in
            let door = house.door
            VStack(alignment: .leading, spacing: 8) {
                StillTile()
                HStack(spacing: 8) {
                    LockCircle(door: door, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        DoorWord(door: door, size: 17)
                        SmallDoorLine(house: house)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                if door.smallWidgetAction != nil {
                    DoorButton(door: door, height: 32, fontSize: 13, fills: true)
                }
            }
        }
    }
}

/// "Closed · rang 4:05 pm", or when the reading has gone stale, its time in amber.
private struct SmallDoorLine: View {
    let house: HouseSnapshot
    @Environment(\.look) private var look
    @Environment(\.houseEntry) private var entry

    var body: some View {
        if look.isStale {
            ReadTime(house: house, prefix: "As of ")
        } else {
            Text(house.doorLine(now: entry.date))
                .font(.system(size: 11))
                .foregroundStyle(look.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

/// Everyone, with where they are or "Away", and how many are home.
struct SmallWhosHomeView: View {
    let entry: HouseEntry

    var body: some View {
        WidgetFrame(entry: entry, design: Design.small) { house in
            VStack(alignment: .leading, spacing: 0) {
                SmallHeading(title: "Who's home", note: house.homeCount)
                Spacer(minLength: 6)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(house.people.prefix(3)) { SmallPersonRow(person: $0) }
                }
                Spacer(minLength: 6)
                ReadTime(house: house)
            }
        }
    }
}

/// A title with a grey note at its end: "Who's home   2 of 2".
private struct SmallHeading: View {
    let title: String
    let note: String
    @Environment(\.look) private var look

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 4)
            Text(note).font(.system(size: 12, weight: .medium)).foregroundStyle(look.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A person's initial, their name, and where they are: "Kitchen", "Third Floor" or "Away".
private struct SmallPersonRow: View {
    let person: HouseSnapshot.PersonPlace
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: 9) {
            PersonDot(person: person, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(person.name).font(.system(size: 14, weight: .semibold))
                Text(person.placeText)
                    .font(.system(size: 12))
                    .foregroundStyle(person.isHome ? look.text : look.secondary)
                    .minimumScaleFactor(0.8)
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(person.name), \(person.placeText)")
    }
}
