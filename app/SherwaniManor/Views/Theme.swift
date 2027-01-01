import SwiftUI

// The app's dark look, from the screen designs (`project/dark.css` in the design canvas): one ground
// color, outlined cards and controls, and white for whatever is on or chosen. The app is dark only.
// The colors themselves are in `Palette.swift`, which the widgets share.

/// Type sizes from the designs.
enum Typeface {
    /// A section heading ("Who's home").
    static let section = Font.system(size: 22, weight: .semibold)
    /// A small grey heading over a card ("Parlor Floor").
    static let caption = Font.system(size: 13, weight: .semibold)
    /// A row's name.
    static let title = Font.system(size: 15, weight: .semibold)
    /// A row's second line, or a reading in grey.
    static let detail = Font.system(size: 13)
    /// A label on the left of a row ("Waste drawer").
    static let key = Font.system(size: 15, weight: .medium)
    /// A value on the right of a row.
    static let value = Font.system(size: 15, weight: .semibold)
    static let footnote = Font.system(size: 12)
}

// MARK: - Cards and rows

extension View {
    /// The outlined card every list sits in.
    func card(border: Color = Palette.border, padding: EdgeInsets = EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(border, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 12))
    }

    /// The screen's ground, behind scroll views and lists too.
    func screenBackground() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(Palette.background.ignoresSafeArea())
    }
}

/// Rows in a card, with a hairline between each.
struct CardRows<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    row
                    if index < rows.count - 1 {
                        Rectangle().fill(Palette.divider).frame(height: 1)
                    }
                }
            }
        }
        .card()
    }
}

/// A section heading with an optional note on the right ("Who's home · 2 of 3").
struct SectionHeading: View {
    let title: String
    var note: String? = nil
    /// The small grey heading used over lists, instead of the large one.
    var small = false
    /// An arrow after the note, for a heading that opens a screen.
    var chevron = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(small ? Typeface.caption : Typeface.section)
                .foregroundStyle(small ? Palette.secondary : Palette.text)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let note {
                Text(note)
                    .font(small ? Typeface.caption : Typeface.detail)
                    .foregroundStyle(Palette.secondary)
            }
            if chevron { Chevron() }
        }
        .padding(.top, small ? 8 : 10)
    }
}

/// A round outlined icon at the start of a row: a symbol, or a drawn icon such as `BlindsIcon`.
struct IconBadge<Icon: View>: View {
    var tint: Color = Palette.control
    @ViewBuilder var icon: Icon

    var body: some View {
        icon
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .overlay(Circle().strokeBorder(Palette.border, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

extension IconBadge where Icon == Image {
    init(systemImage: String, tint: Color = Palette.control) {
        // The designs draw outlines, so filled symbols are shown in their outline form.
        self.init(tint: tint) { Image(systemName: systemImage.replacingOccurrences(of: ".fill", with: "")) }
    }
}

/// A row: optional icon, a name with an optional second line, and something on the right.
struct InfoRow<Trailing: View>: View {
    var systemImage: String? = nil
    let title: String
    var subtitle: String? = nil
    var titleColor: Color = Palette.text
    var minHeight: CGFloat = 52
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let systemImage { IconBadge(systemImage: systemImage) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Typeface.title).foregroundStyle(titleColor)
                if let subtitle {
                    Text(subtitle).font(Typeface.detail).foregroundStyle(Palette.secondary)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: minHeight)
        .contentShape(Rectangle())
    }
}

extension InfoRow where Trailing == EmptyView {
    init(systemImage: String? = nil, title: String, subtitle: String? = nil, titleColor: Color = Palette.text,
         minHeight: CGFloat = 52) {
        self.init(systemImage: systemImage, title: title, subtitle: subtitle, titleColor: titleColor,
                  minHeight: minHeight) { EmptyView() }
    }
}

/// A label on the left and a value on the right ("Lock battery · 82%").
struct ValueRow: View {
    let key: String
    let value: String
    var valueColor: Color = Palette.text
    var minHeight: CGFloat = 52

    var body: some View {
        HStack {
            Text(key).font(Typeface.key).foregroundStyle(Palette.secondary)
            Spacer(minLength: 8)
            Text(value).font(Typeface.value).foregroundStyle(valueColor).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: minHeight)
        .accessibilityElement(children: .combine)
    }
}

/// The chevron at the end of a row that opens another screen.
struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Palette.secondary)
            .accessibilityHidden(true)
    }
}

// MARK: - Pills, chips, avatars, bars

/// A small outlined capsule with a state: a colored dot or icon, then words.
struct Pill: View {
    let title: String
    var dot: Color? = nil
    var systemImage: String? = nil
    var iconTint: Color = Palette.text
    var filled = false

    var body: some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 12, weight: .semibold)).foregroundStyle(iconTint)
            }
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(filled ? Palette.background : .clear, in: .capsule)
        .overlay(Capsule().strokeBorder(Palette.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// A filter or choice that is on (white) or off (outlined).
struct ChipButton: View {
    let title: String
    var systemImage: String? = nil
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 12, weight: .semibold)) }
                Text(title)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isOn ? Palette.background : Palette.control)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(isOn ? Palette.text : .clear, in: .capsule)
            .overlay(Capsule().strokeBorder(isOn ? Palette.text : Palette.border, lineWidth: 1))
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A person's initials in a ring; grey when they are away.
struct Avatar: View {
    let name: String
    var isAway = false

    var body: some View {
        Text(Self.initials(name))
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(isAway ? Palette.secondary : Palette.text)
            .frame(width: 34, height: 34)
            .overlay(Circle().strokeBorder(isAway ? Palette.dimBorder : Palette.text, lineWidth: 1.5))
            .accessibilityHidden(true)
    }

    /// "Robin" → "R"; "Person 2" → "P2"; "Morgan Hale" → "M".
    static func initials(_ name: String) -> String {
        let words = name.split(separator: " ")
        guard let first = words.first?.first else { return "?" }
        if let last = words.last, words.count > 1, last.allSatisfy(\.isNumber) { return String(first) + last }
        return String(first)
    }
}

/// A thin bar filled to a percentage.
struct LevelBar: View {
    let fraction: Double
    var tint: Color = Palette.text

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.divider)
                Capsule().fill(tint).frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 4)
        .animation(.smooth, value: fraction)
    }
}

// MARK: - Buttons and toggles

/// The white button for the screen's main action ("Unlock with Face ID", "Connect").
struct PrimaryButtonStyle: ButtonStyle {
    var minHeight: CGFloat = 52
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Palette.background)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .padding(.horizontal, 14)
            .background(Palette.text, in: .rect(cornerRadius: 12))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}

/// An outlined button ("Arrive Home", "Sound Off", "Disconnect").
struct OutlineButtonStyle: ButtonStyle {
    var tint: Color = Palette.control
    var border: Color = Palette.border
    var minHeight: CGFloat = 56
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .padding(.horizontal, 10)
            .background(configuration.isPressed ? Palette.divider : .clear, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(border, lineWidth: 1))
            .contentShape(.rect(cornerRadius: 12))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A 44 pt round outlined button for an icon (play, pause). Filled white when `isOn`.
struct RoundButtonStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(isOn ? Palette.background : Palette.text)
            .frame(width: 44, height: 44)
            .background(isOn ? Palette.text : .clear, in: .circle)
            .overlay(Circle().strokeBorder(isOn ? Palette.text : Palette.border, lineWidth: 1))
            .contentShape(.circle)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The designs' switch: outlined when off, white with a dark knob when on.
struct OutlineToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(.snappy) { configuration.isOn.toggle() }
        } label: {
            HStack {
                configuration.label
                Spacer(minLength: 8)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? Palette.text : .clear)
                    Capsule().strokeBorder(configuration.isOn ? Palette.text : Palette.dimBorder, lineWidth: 1)
                    Circle()
                        .fill(configuration.isOn ? Palette.background : Palette.secondary)
                        .frame(width: 22, height: 22)
                        .padding(3)
                }
                .frame(width: 50, height: 30)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// A two-to-four way choice in an outlined frame (the Activity dates).
struct SegmentedChoice<Value: Hashable>: View {
    let options: [(title: String, value: Value)]
    @Binding var selection: Value
    var height: CGFloat = 36

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let isOn = option.value == selection
                Button {
                    withAnimation(.snappy) { selection = option.value }
                } label: {
                    Text(option.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isOn ? Color.white : Palette.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(isOn ? Palette.border : .clear, in: .rect(cornerRadius: 7))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .frame(height: height)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.border, lineWidth: 1))
    }
}

// MARK: - Windows

/// A window with its shade down to a height, as the designs draw it: the frame, the glass and its
/// bars, the fabric from the top down to the shade's height, the headrail, and the white bar along
/// the fabric's bottom edge. The mini size is only the outline and the fabric, for summary rows.
/// The blinds routines' icon, drawn like the shade pictures elsewhere in the app: a window with its
/// head rail, the shade half down with its bottom bar, and under the bar an arrow, up to open or
/// down to close. Drawn in the foreground color, the size of a symbol in 14 pt text.
struct BlindsIcon: View {
    let opens: Bool
    var height: CGFloat = 17

    var body: some View {
        Canvas { context, size in
            // Drawn on a 16 × 18 grid.
            context.scaleBy(x: size.width / 16, y: size.height / 18)
            let line = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
            context.stroke(Path(roundedRect: CGRect(x: 0.75, y: 0.75, width: 14.5, height: 16.5), cornerRadius: 2.5),
                           with: .foreground, style: line)
            // The head rail.
            var rail = Path()
            rail.move(to: CGPoint(x: 0.75, y: 4))
            rail.addLine(to: CGPoint(x: 15.25, y: 4))
            context.stroke(rail, with: .foreground, style: line)
            // The fabric, half down, and its bottom bar.
            var fabric = context
            fabric.opacity = 0.45
            fabric.fill(Path(CGRect(x: 3, y: 4, width: 10, height: 4.5)), with: .foreground)
            var bar = Path()
            bar.move(to: CGPoint(x: 2.75, y: 9))
            bar.addLine(to: CGPoint(x: 13.25, y: 9))
            context.stroke(bar, with: .foreground, style: line)
            // The arrow under it.
            var arrow = Path()
            let (tip, tail): (CGFloat, CGFloat) = opens ? (11.5, 14.5) : (14.5, 11.5)
            arrow.move(to: CGPoint(x: 5, y: tail))
            arrow.addLine(to: CGPoint(x: 8, y: tip))
            arrow.addLine(to: CGPoint(x: 11, y: tail))
            context.stroke(arrow, with: .foreground, style: line)
        }
        .frame(width: height * 16 / 18, height: height)
        .accessibilityHidden(true)
    }
}

/// The TV mount routines' icon, drawn like the blinds icon: a TV on its stand, and under it an
/// arrow, down to bring the TV down or up to put it away.
struct TVMountIcon: View {
    let lowers: Bool
    var height: CGFloat = 17

    var body: some View {
        Canvas { context, size in
            // Drawn on a 16 × 18 grid, like `BlindsIcon`.
            context.scaleBy(x: size.width / 16, y: size.height / 18)
            let line = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
            // The screen, and the stand under it.
            context.stroke(Path(roundedRect: CGRect(x: 0.75, y: 0.75, width: 14.5, height: 9.5), cornerRadius: 2),
                           with: .foreground, style: line)
            var stand = Path()
            stand.move(to: CGPoint(x: 5.5, y: 12.25))
            stand.addLine(to: CGPoint(x: 10.5, y: 12.25))
            context.stroke(stand, with: .foreground, style: line)
            // The arrow under it.
            var arrow = Path()
            let (tip, tail): (CGFloat, CGFloat) = lowers ? (17.25, 14.5) : (14.5, 17.25)
            arrow.move(to: CGPoint(x: 5, y: tail))
            arrow.addLine(to: CGPoint(x: 8, y: tip))
            arrow.addLine(to: CGPoint(x: 11, y: tail))
            context.stroke(arrow, with: .foreground, style: line)
        }
        .frame(width: height * 16 / 18, height: height)
        .accessibilityHidden(true)
    }
}

/// A routine's icon: the blinds icon for a blinds routine, the TV icon for a TV mount routine,
/// otherwise its symbol.
struct RoutineIcon: View {
    let scene: HomeScene
    var height: CGFloat = 17

    var body: some View {
        if let blinds = scene.blinds {
            BlindsIcon(opens: blinds.opens, height: height)
        } else if let tv = scene.tv {
            TVMountIcon(lowers: tv.lowers, height: height)
        } else {
            // Decoration beside the routine's name. Hidden from VoiceOver, which would otherwise
            // read Arm Home's checkmark as "selected".
            Image(systemName: scene.systemImage)
                .accessibilityHidden(true)
        }
    }
}

struct WindowGlyph: View {
    enum Size { case mini, card, large }

    /// How far open, from 0 (closed) to 100 (open).
    let position: Double
    var size: Size = .card
    /// Colors the frame, to flag the shade (amber for a low battery).
    var frame: Color? = nil
    /// A shade that is not responding: a dashed frame and no fabric.
    var isOffline = false

    private var dimensions: CGSize {
        switch size {
        case .mini: CGSize(width: 12, height: 16)
        case .card: CGSize(width: 56, height: 76)
        case .large: CGSize(width: 160, height: 232)
        }
    }

    /// How much of the window the fabric covers, from 0 to 1.
    private var closed: CGFloat { CGFloat(1 - min(max(position, 0), 100) / 100) }

    var body: some View {
        Canvas { context, _ in
            switch size {
            case .mini: drawMini(in: &context)
            case .card:
                drawWindow(in: &context, frameRadius: 3, glass: CGRect(x: 5, y: 9, width: 46, height: 62), mullion: 1.5,
                           rail: CGRect(x: 3, y: 3, width: 50, height: 6), railRadius: 1.5, barOverhang: 1, barHeight: 3)
            case .large:
                drawWindow(in: &context, frameRadius: 6, glass: CGRect(x: 12, y: 20, width: 136, height: 200), mullion: 2,
                           rail: CGRect(x: 6, y: 6, width: 148, height: 14), railRadius: 3, barOverhang: 2, barHeight: 6,
                           weave: true)
            }
        }
        .frame(width: dimensions.width, height: dimensions.height)
        .accessibilityHidden(true)
    }

    private func outline(_ context: inout GraphicsContext, radius: CGFloat, color: Color) {
        let rect = CGRect(origin: .zero, size: dimensions).insetBy(dx: 0.75, dy: 0.75)
        let style = isOffline ? StrokeStyle(lineWidth: 1.5, dash: [2, 2]) : StrokeStyle(lineWidth: 1.5)
        context.stroke(Path(roundedRect: rect, cornerRadius: radius), with: .color(isOffline ? Palette.dimBorder : color), style: style)
    }

    private func drawMini(in context: inout GraphicsContext) {
        outline(&context, radius: 1.5, color: frame ?? Palette.placeholder)
        guard !isOffline else { return }
        // Always a sliver of fabric, as a rolled-up shade still shows at the top.
        context.fill(Path(CGRect(x: 2.5, y: 2.5, width: 7, height: max(1.5, 11 * closed))), with: .color(Palette.control))
    }

    private func drawWindow(in context: inout GraphicsContext, frameRadius: CGFloat, glass: CGRect, mullion: CGFloat,
                            rail: CGRect, railRadius: CGFloat, barOverhang: CGFloat, barHeight: CGFloat, weave: Bool = false) {
        outline(&context, radius: frameRadius, color: frame ?? Palette.dimBorder)
        context.fill(Path(glass), with: .color(Palette.tile))
        var bars = Path()
        bars.move(to: CGPoint(x: glass.minX, y: glass.midY))
        bars.addLine(to: CGPoint(x: glass.maxX, y: glass.midY))
        bars.move(to: CGPoint(x: glass.midX, y: glass.minY))
        bars.addLine(to: CGPoint(x: glass.midX, y: glass.maxY))
        context.stroke(bars, with: .color(Palette.border), lineWidth: mullion)
        if !isOffline {
            let fabric = CGRect(x: glass.minX, y: glass.minY, width: glass.width, height: glass.height * closed)
            context.fill(Path(fabric), with: .color(Palette.fabric))
            if weave {
                var lines = Path()
                var y = fabric.minY + 5.5
                while y < fabric.maxY {
                    lines.move(to: CGPoint(x: fabric.minX, y: y))
                    lines.addLine(to: CGPoint(x: fabric.maxX, y: y))
                    y += 6
                }
                context.stroke(lines, with: .color(Palette.weave), lineWidth: 1)
            }
        }
        context.fill(Path(roundedRect: rail, cornerRadius: railRadius), with: .color(Palette.border))
        if !isOffline {
            let y = min(glass.minY + glass.height * closed - barHeight / 2, glass.maxY - barHeight)
            let bar = CGRect(x: glass.minX - barOverhang, y: y, width: glass.width + 2 * barOverhang, height: barHeight)
            context.fill(Path(roundedRect: bar, cornerRadius: barHeight / 2), with: .color(Palette.text))
        }
    }
}
