import AppIntents
import SwiftUI
import WidgetKit

// The pieces the widgets are built from, drawn to the widget designs: small at 170 × 170 points,
// medium at 364 × 170 and large at 364 × 382, scaled to whatever size the device gives a widget
// (see `WidgetFrame`).

// MARK: - Colors

/// The widget designs' own colors, beside the app's `Palette`.
enum Ink {
    static let surface = Color(hex: 0x1C1D20)
    static let button = Palette.divider
    static let chip = Color(hex: 0x26282C)
    static let dark = Palette.background
    /// An open shade, and the top of a lit room.
    static let lit = Color(hex: 0xFFCF21)
    static let litEnd = Color(hex: 0xFF8A1E)
    static let picture = Color(hex: 0x33363C)
    static let planGround = Color(hex: 0x0F1012)
    static let planMinor = Color(hex: 0x232529)
    /// A button on a chip, a step lighter than one on the widget's own surface.
    static let raised = Color(hex: 0x34373C)
    /// Each person's color, in the order of `HouseConfig.people`.
    static let people: [Color] = [Color(hex: 0x7FB2FF), Color(hex: 0xFFB3C7), Color(hex: 0xB7E3A1), Color(hex: 0xFFD27F)]

    static func person(_ id: String) -> Color {
        let index = HouseConfig.people.firstIndex { $0.id == id } ?? 0
        return people[index % people.count]
    }
}

/// The colors for the way iOS is drawing the widget. On a tinted or clear Home Screen iOS keeps only
/// each shape's opacity and colors everything one tint, so solid fills become see-through ones and
/// the state colors fall away; the words and symbols still say what the colors did.
struct Look {
    var isFullColor = true
    /// True when the reading is too old to stand for the house as it is.
    var isStale = false

    var text: Color { isFullColor ? Palette.text : .white }
    var secondary: Color { isFullColor ? Palette.secondary : .white.opacity(0.6) }
    var button: Color { isFullColor ? Ink.button : .white.opacity(0.16) }
    var chip: Color { isFullColor ? Ink.chip : .white.opacity(0.1) }
    var raised: Color { isFullColor ? Ink.raised : .white.opacity(0.2) }
    var primary: Color { isFullColor ? Palette.text : .white.opacity(0.34) }
    var primaryInk: Color { isFullColor ? Ink.dark : .white }
    var avatarInk: Color { isFullColor ? Ink.dark : .white }
    var open: Color { isFullColor ? Ink.lit : .white }
    /// The time of the reading: amber once it is stale.
    var time: Color { isFullColor && isStale ? Palette.warning : secondary }

    func avatar(_ color: Color) -> Color { isFullColor ? color : .white.opacity(0.3) }

    /// A door state's color. A stale reading is grey whatever it says.
    func tone(_ tone: DoorDisplay.Tone, quiet: Color? = nil) -> Color {
        guard isFullColor else { return .white }
        if isStale { return Palette.secondary }
        switch tone {
        case .good: return Palette.good
        case .alarm: return Palette.alarm
        case .quiet: return quiet ?? Palette.secondary
        }
    }

    /// An alarm state's color. A stale reading is grey whatever it says.
    func tone(_ tone: AlarmDisplay.Tone) -> Color {
        guard isFullColor else { return .white }
        if isStale { return Palette.secondary }
        switch tone {
        case .good: return Palette.good
        case .warning: return Palette.warning
        case .alarm: return Palette.alarm
        case .off, .quiet: return Palette.secondary
        }
    }
}

private struct LookKey: EnvironmentKey {
    static let defaultValue = Look()
}

private struct EntryKey: EnvironmentKey {
    static let defaultValue = HouseEntry.sample()
}

extension EnvironmentValues {
    var look: Look {
        get { self[LookKey.self] }
        set { self[LookKey.self] = newValue }
    }

    var houseEntry: HouseEntry {
        get { self[EntryKey.self] }
        set { self[EntryKey.self] = newValue }
    }
}

// MARK: - The frame every widget sits in

/// Lays a widget out at its design size and scales it to the size iOS gives it, so every device
/// shows the design in proportion. Shows a line of help instead when there is no house to show.
struct WidgetFrame<Content: View>: View {
    let entry: HouseEntry
    /// The size the design was drawn at.
    let design: CGSize
    @ViewBuilder var content: (HouseSnapshot) -> Content
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let look = Look(isFullColor: mode == .fullColor, isStale: entry.isStale)
        GeometryReader { proxy in
            let scale = min(proxy.size.width / design.width, proxy.size.height / design.height)
            Group {
                if let house = entry.house {
                    content(house)
                } else {
                    WidgetMessage(source: entry.source)
                }
            }
            .padding(16)
            .frame(width: proxy.size.width / max(scale, 0.01), height: proxy.size.height / max(scale, 0.01))
            .scaleEffect(scale)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        // iOS draws a widget's own background a little see-through, which on a pale wallpaper lifts
        // the surface until the grey buttons sink into it. In full color the surface is drawn again
        // here, solid, as the designs have it. On a tinted or clear Home Screen it stays iOS's.
        .background { if look.isFullColor { Ink.surface } }
        .foregroundStyle(look.text)
        .environment(\.look, look)
        .environment(\.houseEntry, entry)
        // A tap anywhere that is not a button opens the app where it was.
        .widgetURL(AppLink.home.url(key: entry.linkKey))
        .containerBackground(for: .widget) { Ink.surface }
    }

}

/// The sizes the designs were drawn at.
enum Design {
    static let small = CGSize(width: 170, height: 170)
    static let medium = CGSize(width: 364, height: 170)
    static let large = CGSize(width: 364, height: 382)
}

/// What a widget says when it has no house to show.
struct WidgetMessage: View {
    let source: HouseEntry.Source
    @Environment(\.look) private var look

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: source == .notSetUp ? "house" : "wifi.slash")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(look.secondary)
            Text(source == .notSetUp ? "Not connected yet" : "Can't reach the house")
                .font(.system(size: 15, weight: .semibold))
            Text(source == .notSetUp ? "Open Sherwani Manor to connect it to Home Assistant."
                                     : "Open Sherwani Manor to check the connection.")
                .font(.system(size: 12))
                .foregroundStyle(look.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Small pieces

/// A line icon in a square box, like the designs'. It takes the color of the words around it
/// unless it is given one.
struct Glyph: View {
    let name: String
    var box: CGFloat = 18
    var color: Color? = nil

    var body: some View {
        if let color {
            mark.foregroundStyle(color)
        } else {
            mark
        }
    }

    @ViewBuilder private var mark: some View {
        Group {
            if name == Symbol.shades {
                ShadesMark().stroke(style: StrokeStyle(lineWidth: box / 12, lineCap: .round, lineJoin: .round))
            } else {
                Image(systemName: name).font(.system(size: box * 0.78, weight: .semibold))
            }
        }
        .frame(width: box, height: box)
        .accessibilityHidden(true)
    }
}

/// The designs' shades icon, a window with its slats down. The system's blinds symbol is too
/// heavy to read at this size.
struct ShadesMark: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit)
        }
        var path = Path(roundedRect: CGRect(origin: point(4, 4), size: CGSize(width: 16 * unit, height: 16 * unit)),
                        cornerRadius: 1.5 * unit)
        for y in [8.0, 12.0, 16.0] {
            path.move(to: point(4, y))
            path.addLine(to: point(20, y))
        }
        return path
    }
}

enum Symbol {
    static let unlock = "faceid"
    static let lock = "lock"
    static let camera = "video"
    static let talk = "mic"
    /// Drawn by `ShadesMark`, not a system symbol.
    static let shades = "shades"
    static let chevron = "chevron.right"

    /// The lock's symbol in outline, as the designs draw it.
    static func door(_ lock: LockState) -> String {
        switch lock {
        case .locked, .locking: "lock"
        case .unlocked, .unlocking: "lock.open"
        case .jammed: "exclamationmark.lock"
        case .unknown: "lock.slash"
        }
    }
}

/// A small grey heading: "Front door".
struct Caption: View {
    let text: String
    @Environment(\.look) private var look

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .tracking(0.24)
            .foregroundStyle(look.secondary)
            .lineLimit(1)
    }
}

/// The lock's symbol in a tinted circle: green when the door is locked and shut, red otherwise.
struct LockCircle: View {
    let door: DoorDisplay
    var size: CGFloat = 44
    @Environment(\.look) private var look

    var body: some View {
        let color = look.tone(door.overallTone)
        Circle()
            .fill(look.isFullColor ? color.opacity(0.16) : .white.opacity(0.16))
            .frame(width: size, height: size)
            .overlay(Glyph(name: Symbol.door(door.lock), box: size / 2, color: color))
            .accessibilityHidden(true)
    }
}

/// "Closed" or "Open" with a dot in the state's color.
struct StatePill: View {
    let door: DoorDisplay
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(look.tone(door.doorTone)).frame(width: 7, height: 7)
            Text(door.doorTitle).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        }
        .padding(.horizontal, 9)
        .frame(height: 22)
        .background(look.button, in: .capsule)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Door \(door.doorTitle.lowercased())")
    }
}

/// When the house was read: "6:45 pm".
struct ReadTime: View {
    let house: HouseSnapshot
    var prefix = ""
    var size: CGFloat = 11
    @Environment(\.look) private var look
    @Environment(\.houseEntry) private var entry

    var body: some View {
        Text(prefix + HouseSnapshot.timeText(house.readAt, now: entry.date))
            .font(.system(size: size))
            .foregroundStyle(look.time)
            .lineLimit(1)
            .fixedSize()
    }
}

/// A person's initial on their color; grey when they are away.
struct PersonDot: View {
    let person: HouseSnapshot.PersonPlace
    var size: CGFloat = 22
    @Environment(\.look) private var look

    var body: some View {
        Text(String(person.name.prefix(1)))
            .font(.system(size: (size * 0.46).rounded(), weight: .bold))
            .foregroundStyle(person.isHome ? look.avatarInk : look.secondary)
            .frame(width: size, height: size)
            .background(person.isHome ? look.avatar(Ink.person(person.id)) : look.button, in: .circle)
            .accessibilityHidden(true)
    }
}

/// Everyone's initials in a row.
struct PeopleDots: View {
    let people: [HouseSnapshot.PersonPlace]
    var size: CGFloat = 20

    var body: some View {
        HStack(spacing: 4) {
            ForEach(people) { PersonDot(person: $0, size: size) }
        }
        .accessibilityElement()
        .accessibilityLabel(people.map { "\($0.name), \($0.placeText)" }.joined(separator: "; "))
    }
}

/// A person's initial and where they are: "Office".
struct WhoRow: View {
    let person: HouseSnapshot.PersonPlace
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: 7) {
            PersonDot(person: person, size: 22)
            Text(person.placeText)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(person.isHome ? look.text : look.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(person.name), \(person.placeText)")
    }
}

/// A person's name over where they are, on a chip.
struct PersonChip: View {
    let person: HouseSnapshot.PersonPlace
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: 9) {
            PersonDot(person: person, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(person.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(person.placeText).font(.system(size: 11)).foregroundStyle(look.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .frame(maxWidth: .infinity)
        .background(look.chip, in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

/// Everyone as chips, two to a row.
struct PeopleChips: View {
    let people: [HouseSnapshot.PersonPlace]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(people.prefix(2)) { PersonChip(person: $0) }
        }
    }
}

// MARK: - Buttons

/// What a tap does: opens a screen of the app, opens the app listening (`TalkToHouseIntent`), or
/// one of the two things a widget does by itself, locking the door and arming the alarm.
enum Tap {
    case link(AppLink)
    case talk
    case lock(isEnabled: Bool)
    case arm(AlarmMode)
}

/// Something to tap.
struct Tappable<Label: View>: View {
    let kind: Tap
    @ViewBuilder var label: Label
    @Environment(\.houseEntry) private var entry

    var body: some View {
        switch kind {
        case .link(let link):
            Link(destination: link.url(key: entry.linkKey)) { label }
        case .talk:
            // An intent, not a link: any app or web page can open a link, and none should be able
            // to start the microphone.
            Button(intent: TalkToHouseIntent()) { label }
                .buttonStyle(.plain)
        case .lock(let isEnabled):
            Button(intent: LockFrontDoorIntent()) { label }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .opacity(isEnabled ? 1 : 0.4)
        case .arm(let mode):
            Button(intent: ArmAlarmIntent(mode: mode)) { label }
                .buttonStyle(.plain)
        }
    }
}

/// The front door's one button, in the app's main-action white: "Unlock" while it is locked, which
/// opens the app for Face ID, and "Lock" otherwise, which locks from the widget.
struct DoorButton: View {
    let door: DoorDisplay
    var height: CGFloat = 44
    var fontSize: CGFloat = 14
    /// Space either side of the label when the button is only as wide as its label.
    var padding: CGFloat = 12
    /// True when the button takes all the width it is given, not only its label's.
    var fills = false
    /// True for the tall button with the symbol over the word.
    var isStacked = false
    /// True where another button is the widget's main one, so this one is grey.
    var isQuiet = false
    @Environment(\.look) private var look

    var body: some View {
        let isUnlock = door.action == .unlock
        Tappable(kind: kind) {
            Group {
                if isStacked {
                    VStack(spacing: 7) {
                        Glyph(name: isUnlock ? Symbol.unlock : Symbol.lock, box: 20)
                        Text(isUnlock ? "Unlock" : "Lock").font(.system(size: 11.5, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: 7) {
                        Glyph(name: isUnlock ? Symbol.unlock : Symbol.lock, box: 18)
                        Text(isUnlock ? "Unlock" : "Lock").font(.system(size: fontSize, weight: .semibold))
                    }
                    .padding(.horizontal, padding)
                    .frame(maxWidth: fills ? .infinity : nil)
                }
            }
            .lineLimit(1)
            .foregroundStyle(isQuiet ? look.text : look.primaryInk)
            .frame(height: height)
            .background(isQuiet ? look.raised : look.primary, in: .rect(cornerRadius: 14))
        }
        .accessibilityLabel(isUnlock ? "Unlock the front door with \(Biometry.current.name ?? "the passcode")" : "Lock the front door")
    }

    private var kind: Tap {
        switch door.action {
        case .unlock: .link(.unlockFrontDoor)
        case .lock(let isEnabled): .lock(isEnabled: isEnabled)
        }
    }
}

/// A grey button that opens a screen of the app: a symbol and a word side by side.
struct LinkButton: View {
    let title: String
    let symbol: String
    let kind: Tap
    var fontSize: CGFloat = 13
    @Environment(\.look) private var look

    init(title: String, symbol: String, link: AppLink, fontSize: CGFloat = 13) {
        self.init(title: title, symbol: symbol, kind: .link(link), fontSize: fontSize)
    }

    init(title: String, symbol: String, kind: Tap, fontSize: CGFloat = 13) {
        self.title = title
        self.symbol = symbol
        self.kind = kind
        self.fontSize = fontSize
    }

    var body: some View {
        Tappable(kind: kind) {
            HStack(spacing: 7) {
                Glyph(name: symbol, box: 18)
                Text(title).font(.system(size: fontSize, weight: .semibold)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(look.button, in: .rect(cornerRadius: 14))
        }
    }
}

/// The tall grey button of the first medium widget: a symbol over a word, and a note under it.
struct TallLinkButton: View {
    let title: String
    let symbol: String
    let link: AppLink
    var note: String? = nil
    @Environment(\.look) private var look

    var body: some View {
        Tappable(kind: .link(link)) {
            VStack(spacing: note == nil ? 7 : 4) {
                Glyph(name: symbol, box: 20)
                Text(title).font(.system(size: 11.5, weight: .semibold))
                if let note {
                    Text(note).font(.system(size: 10.5, weight: .medium)).foregroundStyle(look.secondary)
                        .minimumScaleFactor(0.8)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background(look.button, in: .rect(cornerRadius: 14))
        }
        .accessibilityElement(children: .combine)
    }
}

/// A square grey button with only a symbol.
struct IconLinkButton: View {
    let symbol: String
    let link: AppLink
    let label: String
    @Environment(\.look) private var look

    var body: some View {
        Tappable(kind: .link(link)) {
            Glyph(name: symbol, box: 20)
                .frame(width: 44, height: 44)
                .background(look.button, in: .rect(cornerRadius: 14))
        }
        .accessibilityLabel(label)
    }
}

/// A row that goes to a screen of the app: its name, a short reading, and a chevron.
struct LinkRow: View {
    let title: String
    let symbol: String
    let note: String
    let link: AppLink
    @Environment(\.look) private var look

    var body: some View {
        Tappable(kind: .link(link)) {
            HStack(spacing: 9) {
                Glyph(name: symbol, box: 19)
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(note).font(.system(size: 12)).foregroundStyle(look.secondary).lineLimit(1)
                Glyph(name: Symbol.chevron, box: 16, color: look.secondary)
            }
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .frame(height: 48)
            .background(look.button, in: .rect(cornerRadius: 14))
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The front door

/// The door on one row: the lock, its state, whether the door is shut, and the door's button.
struct DoorRow: View {
    let house: HouseSnapshot
    /// False where the widget says when it was read somewhere else.
    var showsTime = true

    var body: some View {
        let door = house.door
        HStack(spacing: 8) {
            HStack(spacing: 10) {
                LockCircle(door: door)
                VStack(alignment: .leading, spacing: 3) {
                    Text(door.title).font(.system(size: 19, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                    HStack(spacing: 7) {
                        StatePill(door: door)
                        if showsTime { ReadTime(house: house) }
                    }
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            DoorButton(door: door)
        }
    }
}

/// The lock's state as one large word in its color, for the widgets that lead with a picture or a panel.
struct DoorWord: View {
    let door: DoorDisplay
    var size: CGFloat = 22
    @Environment(\.look) private var look

    var body: some View {
        Text(door.title)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(look.tone(door.tone, quiet: look.text))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

// MARK: - The camera

/// The Front Door camera's last still with a line over its corner; a tap opens the live view.
/// The widget cannot take a picture itself: this is the one the app last kept from the live view.
struct StillTile: View {
    /// Says "tap for live" when there is room.
    var isWide = false
    @Environment(\.houseEntry) private var entry
    @Environment(\.look) private var look

    var body: some View {
        Tappable(kind: .link(.frontCamera)) {
            ZStack(alignment: .bottomLeading) {
                picture
                HStack(spacing: 5) {
                    Glyph(name: Symbol.camera, box: 13)
                    Text(line).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(look.isFullColor ? Ink.dark.opacity(0.86) : .white.opacity(0.2), in: .rect(cornerRadius: 8))
                .padding(8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(.rect(cornerRadius: 14))
        }
        .accessibilityLabel("Front Door camera, \(line). Opens the live view.")
    }

    private var line: String {
        let time: String? = if let still = entry.still {
            HouseSnapshot.timeText(still.date, now: entry.date)
        } else if entry.house?.isDemo == true {
            "Demo picture"
        } else {
            nil
        }
        guard isWide else { return time ?? "Tap for live" }
        return (["Front Door"] + (time.map { [$0] } ?? []) + ["tap for live"]).joined(separator: " · ")
    }

    @ViewBuilder private var picture: some View {
        if let still = entry.still {
            Color.clear.overlay(
                Image(uiImage: still.image).resizable()
                    // On a tinted Home Screen a photo would otherwise become one flat block.
                    .widgetAccentedRenderingMode(.desaturated)
                    .scaledToFill()
            )
            .clipped()
        } else if entry.house?.isDemo == true {
            // Demo mode's stand-in, like the app's demo camera: a sky, and no real picture.
            LinearGradient(colors: [Color(red: 0.16, green: 0.22, blue: 0.36), Color(red: 0.46, green: 0.52, blue: 0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity(look.isFullColor ? 1 : 0.25)
                .overlay(Image(systemName: "video.fill").font(.system(size: 30)).foregroundStyle(.white.opacity(0.35)))
        } else {
            (look.isFullColor ? Ink.picture : Color.white.opacity(0.12))
                .overlay(
                    Text("No picture yet")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(look.isFullColor ? Palette.control : .white)
                )
        }
    }
}

// MARK: - The shades

/// Each room's shades to read, not to move: the whole panel is one button that opens the Shades page.
struct ShadesPanel: View {
    let house: HouseSnapshot
    /// "Primary" for "Primary Bedroom", where the panel is narrow.
    var usesShortNames = false
    var fontSize: CGFloat = 13
    var spacing: CGFloat = 6
    @Environment(\.look) private var look

    var body: some View {
        Tappable(kind: .link(.shades)) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Glyph(name: Symbol.shades, box: 16)
                    Text("Shades").font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                    Glyph(name: Symbol.chevron, box: 16, color: look.secondary)
                }
                Spacer(minLength: 4)
                VStack(spacing: spacing) {
                    // The top of the house first, as in the design.
                    ForEach(house.shades.reversed()) { room in
                        HStack(spacing: 8) {
                            Text(usesShortNames ? Self.shortName(room.room) : room.room)
                                .font(.system(size: fontSize, weight: .semibold))
                                .layoutPriority(1)
                            Spacer(minLength: 0)
                            Text(room.summary)
                                .font(.system(size: fontSize))
                                .foregroundStyle(room.anyOpen ? look.open : look.secondary)
                                .minimumScaleFactor(0.75)
                        }
                        .lineLimit(1)
                    }
                }
            }
            .padding(.vertical, 10)
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(look.chip, in: .rect(cornerRadius: 14))
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the Shades page")
    }

    /// "Primary Bedroom" → "Primary"; "Guest Bedroom" → "Guest".
    static func shortName(_ room: String) -> String {
        room.hasSuffix(" Bedroom") ? String(room.dropLast(" Bedroom".count)) : room
    }
}
