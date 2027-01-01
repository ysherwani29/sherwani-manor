import SwiftUI
import WidgetKit

// The three large widgets with the alarm, from "Large: with the alarm" in the widget designs.
//
// What their alarm buttons do is fixed (see `AlarmDisplay`): Arm Home and Arm Away arm from the
// widget while every door and window is closed, and open the app's arm sheet when something is open.
// Turn Off and Cancel always open the app, which asks for Face ID or the code.

/// A. Alarm on top: the alarm with its buttons, the door with its button, who is where, and buttons
/// for talking to the house and the Shades page.
struct LargeAlarmView: View {
    let entry: HouseEntry

    var body: some View {
        WidgetFrame(entry: entry, design: Design.large) { house in
            let alarm = house.alarmDisplay
            VStack(spacing: 0) {
                WidgetHeader(title: "Sherwani Manor", house: house)
                Spacer(minLength: 0)
                ChipCard {
                    AlarmStatusRow(alarm: alarm, subtitle: alarm.subtitle)
                    AlarmButtons(alarm: alarm, isOnChip: true)
                }
                Spacer(minLength: 0)
                ChipCard { DoorRow(house: house, showsTime: false) }
                Spacer(minLength: 0)
                PeopleChips(people: house.people)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    LinkButton(title: "Talk", symbol: Symbol.talk, kind: .talk)
                    LinkButton(title: "Shades", symbol: Symbol.shades, link: .shades)
                }
            }
        }
    }
}

/// B. Camera on top: the still, then the alarm and the door as matching rows, how many are home, and Shades.
struct LargeAlarmCameraView: View {
    let entry: HouseEntry

    var body: some View {
        WidgetFrame(entry: entry, design: Design.large) { house in
            let alarm = house.alarmDisplay
            VStack(spacing: 0) {
                StillTile(isWide: true)
                    .frame(height: 150)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    AlarmStatusRow(alarm: alarm, subtitle: alarm.shortSubtitle(now: entry.date))
                    AlarmSideButtons(alarm: alarm)
                }
                Spacer(minLength: 0)
                DoorRow(house: house, showsTime: false)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    HomeTile(house: house)
                    ShadesTile(house: house)
                }
            }
        }
    }
}

/// C. Security only: the Security tab's ring, the alarm's buttons, the smoke, CO and heat counts, and the door.
struct LargeSecurityView: View {
    let entry: HouseEntry

    var body: some View {
        WidgetFrame(entry: entry, design: Design.large) { house in
            let alarm = house.alarmDisplay
            VStack(spacing: 0) {
                WidgetHeader(title: "Security", house: house)
                Spacer(minLength: 0)
                AlarmHero(alarm: alarm)
                Spacer(minLength: 0)
                AlarmButtons(alarm: alarm, saysHow: true)
                Spacer(minLength: 0)
                DetectorTiles(detectors: house.alarm?.detectors ?? [])
                Spacer(minLength: 0)
                DoorLine(house: house)
            }
        }
    }
}

// MARK: - Pieces

/// The widget's name on the left and when the house was read on the right.
struct WidgetHeader: View {
    let title: String
    let house: HouseSnapshot

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Caption(text: title)
            Spacer(minLength: 0)
            ReadTime(house: house, prefix: "Updated ", size: 12)
        }
    }
}

/// A panel a step lighter than the widget, holding a row or two.
struct ChipCard<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.look) private var look

    var body: some View {
        VStack(spacing: 8) { content }
            .padding(10)
            .background(look.chip, in: .rect(cornerRadius: 16))
    }
}

/// The alarm's symbol in a tinted circle: green while armed, amber while arming or with something
/// open, red when it is going off.
struct AlarmCircle: View {
    let alarm: AlarmDisplay
    var size: CGFloat = 44
    @Environment(\.look) private var look

    var body: some View {
        let color = look.tone(alarm.tone)
        Circle()
            .fill(look.isFullColor ? color.opacity(0.16) : .white.opacity(0.16))
            .frame(width: size, height: size)
            .overlay(Glyph(name: alarm.symbol, box: size / 2, color: color))
            .accessibilityHidden(true)
    }
}

/// The alarm's state: its circle, "Armed Home", and a line under it.
struct AlarmStatusRow: View {
    let alarm: AlarmDisplay
    let subtitle: String
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: 10) {
            AlarmCircle(alarm: alarm)
            VStack(alignment: .leading, spacing: 3) {
                Text(alarm.title).font(.system(size: 19, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(subtitleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Alarm: \(alarm.title). \(subtitle)")
    }

    /// The line takes the state's color when it is asking for something: leave, turn it off, shut a window.
    private var subtitleColor: Color {
        switch alarm.tone {
        case .warning, .alarm: look.isFullColor ? look.tone(alarm.tone) : look.secondary
        case .off, .good, .quiet: look.secondary
        }
    }
}

/// How the Turn Off button names what the app will ask for: "Turn Off with Face ID" when the code is
/// kept on this phone, as the Security tab's own button says it, and the keypad's symbol when it is not.
struct OffLabel {
    let title: String
    let symbol: String
    let spoken: String

    init(saysHow: Bool) {
        let biometry = SharedStore.alarmCodeIsKept ? Biometry.current : .none
        if let name = biometry.name {
            title = saysHow ? "Turn Off with \(name)" : "Turn Off"
            symbol = biometry.systemImage
            spoken = "Turn the alarm off with \(name)"
        } else {
            title = "Turn Off"
            symbol = "circle.grid.3x3"
            spoken = "Turn the alarm off with your code"
        }
    }
}

/// The alarm's buttons across the full width: Arm Home and Arm Away while it is off, Cancel while it
/// arms, Turn Off while it is armed, in its entry delay or going off.
struct AlarmButtons: View {
    let alarm: AlarmDisplay
    /// True on a chip, where a grey button needs to be a step lighter to show.
    var isOnChip = false
    /// True where there is room for "Turn Off with Face ID".
    var saysHow = false
    @Environment(\.look) private var look

    var body: some View {
        switch alarm.action {
        case .arm(let inApp):
            HStack(spacing: 8) {
                ForEach(AlarmMode.allCases) { mode in
                    Tappable(kind: ArmSymbol.tap(mode, inApp: inApp)) {
                        label("Arm \(mode.title)", symbol: ArmSymbol.name(mode))
                            .background(grey, in: .rect(cornerRadius: 14))
                    }
                    .accessibilityLabel("Arm \(mode.title)")
                    .accessibilityHint(inApp ? "Opens the app, which says what is open" : "")
                }
            }
        case .cancel:
            Tappable(kind: .link(.alarmOff)) {
                label("Cancel", symbol: nil).background(grey, in: .rect(cornerRadius: 14))
            }
            .accessibilityLabel("Cancel arming")
        case .turnOff:
            let off = OffLabel(saysHow: saysHow)
            let isAlarm = alarm.status == .triggered && look.isFullColor && !look.isStale
            Tappable(kind: .link(.alarmOff)) {
                label(off.title, symbol: off.symbol)
                    .foregroundStyle(look.primaryInk)
                    .background(isAlarm ? Palette.alarm : look.primary, in: .rect(cornerRadius: 14))
            }
            .accessibilityLabel(off.spoken)
        case .none:
            Tappable(kind: .link(.frontDoor)) {
                label("Open Security", symbol: "shield").background(grey, in: .rect(cornerRadius: 14))
            }
        }
    }

    private var grey: Color { isOnChip ? look.raised : look.button }

    private func label(_ title: String, symbol: String?) -> some View {
        HStack(spacing: 7) {
            if let symbol { Glyph(name: symbol, box: 18) }
            Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
    }
}

/// The arm buttons' symbols, and what a tap on one does.
enum ArmSymbol {
    static func name(_ mode: AlarmMode) -> String {
        mode == .home ? "house" : "rectangle.portrait.and.arrow.right"
    }

    /// Arms from the widget, or with something open, opens the app's arm sheet on that mode.
    static func tap(_ mode: AlarmMode, inApp: Bool) -> Tap {
        inApp ? .link(mode == .home ? .armHome : .armAway) : .arm(mode)
    }
}

/// The same buttons, only as wide as their words, for beside the alarm's state: "Home" and "Away"
/// while it is off, as the Security tab's own Off / Home / Away control names them.
struct AlarmSideButtons: View {
    let alarm: AlarmDisplay
    @Environment(\.look) private var look

    var body: some View {
        switch alarm.action {
        case .arm(let inApp):
            HStack(spacing: 6) {
                ForEach(AlarmMode.allCases) { mode in
                    Tappable(kind: ArmSymbol.tap(mode, inApp: inApp)) {
                        label(mode.title, symbol: ArmSymbol.name(mode), size: 13, padding: 10)
                            .background(look.button, in: .rect(cornerRadius: 14))
                    }
                    .accessibilityLabel("Arm \(mode.title)")
                    .accessibilityHint(inApp ? "Opens the app, which says what is open" : "")
                }
            }
        case .cancel:
            Tappable(kind: .link(.alarmOff)) {
                label("Cancel", symbol: nil, size: 14, padding: 14).background(look.button, in: .rect(cornerRadius: 14))
            }
            .accessibilityLabel("Cancel arming")
        case .turnOff:
            let off = OffLabel(saysHow: false)
            let isAlarm = alarm.status == .triggered && look.isFullColor && !look.isStale
            Tappable(kind: .link(.alarmOff)) {
                label(off.title, symbol: off.symbol, size: 14, padding: 12)
                    .foregroundStyle(look.primaryInk)
                    .background(isAlarm ? Palette.alarm : look.primary, in: .rect(cornerRadius: 14))
            }
            .accessibilityLabel(off.spoken)
        case .none:
            EmptyView()
        }
    }

    private func label(_ title: String, symbol: String?, size: CGFloat, padding: CGFloat) -> some View {
        HStack(spacing: 6) {
            if let symbol { Glyph(name: symbol, box: size + 4) }
            Text(title).font(.system(size: size, weight: .semibold)).lineLimit(1)
        }
        .padding(.horizontal, padding)
        .frame(height: 44)
        .fixedSize()
    }
}

/// The Security tab's ring beside the alarm's state in large words; a tap opens Security.
struct AlarmHero: View {
    let alarm: AlarmDisplay
    @Environment(\.look) private var look
    @Environment(\.houseEntry) private var entry

    var body: some View {
        let color = look.tone(alarm.tone)
        Tappable(kind: .link(.frontDoor)) {
            HStack(spacing: 14) {
                Circle()
                    .fill(look.isFullColor ? color.opacity(0.1) : .white.opacity(0.1))
                    .overlay(Circle().strokeBorder(color, lineWidth: 5))
                    .overlay(Glyph(name: alarm.symbol, box: 36, color: color))
                    .frame(width: 84, height: 84)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(alarm.title).font(.system(size: 24, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(alarm.subtitle).font(.system(size: 13)).lineLimit(2).minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                    if let since = alarm.since(now: entry.date) {
                        Text(since).font(.system(size: 12)).foregroundStyle(look.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Alarm: \(alarm.title). \(alarm.subtitle)")
        .accessibilityHint("Opens Security")
    }
}

/// Smoke, CO and heat, each with how many detectors are clear; a tap opens Security.
struct DetectorTiles: View {
    let detectors: [AlarmGlance.Detectors]
    @Environment(\.look) private var look

    var body: some View {
        Tappable(kind: .link(.frontDoor)) {
            HStack(spacing: 8) {
                ForEach(detectors) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(look.secondary)
                        Text(row.summary).font(.system(size: 14, weight: .semibold)).foregroundStyle(color(row))
                            .minimumScaleFactor(0.8)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 52)
                    .background(look.chip, in: .rect(cornerRadius: 14))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func color(_ row: AlarmGlance.Detectors) -> Color {
        guard row.hasReading else { return look.secondary }
        return look.tone(row.isSounding ? AlarmDisplay.Tone.alarm : .good)
    }
}

/// The front door on one line for the Security widget: "Front door locked", whether it is shut and
/// anything else that is open, and the door's button in grey.
struct DoorLine: View {
    let house: HouseSnapshot
    @Environment(\.look) private var look

    var body: some View {
        let door = house.door
        HStack(spacing: 8) {
            HStack(spacing: 10) {
                LockCircle(door: door)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(door)).font(.system(size: 14, weight: .semibold))
                    Text(Self.note(house)).font(.system(size: 12)).foregroundStyle(look.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            DoorButton(door: door, isQuiet: true)
        }
    }

    /// "Front door locked", or "Front door: no reading".
    static func title(_ door: DoorDisplay) -> String {
        door.lock == .unknown ? "Front door: no reading" : "Front door \(door.title.lowercased())"
    }

    /// "Closed", or "Closed · 1 window open" when the alarm sees something else open.
    static func note(_ house: HouseSnapshot) -> String {
        let others = house.alarm?.openZones.filter { $0.entityId != HouseConfig.alarmFrontDoor } ?? []
        guard !others.isEmpty else { return house.door.doorTitle }
        return "\(house.door.doorTitle) · \(AlarmRules.closedSummary(open: others))"
    }
}

/// How many are home, with everyone's initials.
struct HomeTile: View {
    let house: HouseSnapshot
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: 8) {
            PeopleDots(people: house.people, size: 22)
            Text(house.peopleHome == 0 ? "Nobody home" : "\(house.peopleHome) home")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(look.chip, in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

/// Shades with how many are open, half a row wide; a tap opens the Shades page.
struct ShadesTile: View {
    let house: HouseSnapshot
    @Environment(\.look) private var look

    var body: some View {
        Tappable(kind: .link(.shades)) {
            HStack(spacing: 5) {
                Glyph(name: Symbol.shades, box: 16)
                Text("Shades").font(.system(size: 13, weight: .semibold)).fixedSize().layoutPriority(1)
                Spacer(minLength: 0)
                Text("\(house.shadesOpen) open").font(.system(size: 12)).foregroundStyle(look.secondary)
                    .minimumScaleFactor(0.8)
                Glyph(name: Symbol.chevron, box: 12, color: look.secondary)
            }
            .lineLimit(1)
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(look.button, in: .rect(cornerRadius: 14))
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the Shades page")
    }
}
