import SwiftUI
import UIKit

// The layouts the window calls for, for the iPhone Duo above all: its cover screen (466 × 678 points),
// its inner screen open flat (951 × 669, the fold running down the middle) and half open standing on a
// table (669 × 951, the fold running across the middle). iOS gives the hinge's state
// (`UIHingeInteraction`, iOS 27.1) but not where the fold is, so the fold is taken to be the middle of
// the window, which it is whenever the app fills the inner screen.

/// How a screen lays itself out.
enum ScreenLayout: Equatable {
    /// One column, as on an ordinary iPhone.
    case compact
    /// One column on a short screen, such as the Duo's cover: the most-used things first, no big picture.
    case short
    /// Two panels side by side, either side of the fold: the Duo open flat, or an iPad.
    case wide
    /// An iPad held upright, or a window about that size: the main picture across the top and two
    /// columns under it, all in one scroll.
    case tall
    /// The Duo half open on a table: a top half above the fold and a bottom half below it.
    case table

    /// From the window's size, with the safe area, and the hinge's state.
    static func of(size: CGSize, hinge: Hinge) -> ScreenLayout {
        // Upright, even a 13-inch iPad's half is too narrow and too long for two panels of its own.
        if size.width >= tallWidth, size.height > size.width || size.width < wideWidth { return .tall }
        if size.width >= wideWidth { return .wide }
        if hinge == .partiallyOpen, size.height > size.width, size.width >= tableWidth { return .table }
        if size.width >= shortWidth, size.height < shortHeight { return .short }
        return .compact
    }

    /// From this width there is room for two panels. The Duo's inner screen is 951 points wide in landscape.
    static let wideWidth: CGFloat = 900
    /// From this width two columns are each about as wide as an iPhone. The smallest iPad is 744 points
    /// wide upright; the Duo's inner screen, 669, stays one column (or the table layout).
    static let tallWidth: CGFloat = 700
    /// The table layouts need the inner screen; the cover is 466 points wide.
    static let tableWidth: CGFloat = 600
    /// A short screen is wider than any ordinary iPhone (440 points at most) and lower than any
    /// iPhone in portrait bar the smallest. The Duo's cover is 466 × 678.
    static let shortWidth: CGFloat = 450
    static let shortHeight: CGFloat = 760
}

/// The state of the phone's hinge, from `UIHingeInteraction`. `none` on a phone or iPad without one.
enum Hinge: Equatable {
    case none, unknown, closed, partiallyOpen, fullyOpen
}

extension EnvironmentValues {
    /// The layout the window calls for, set once at the root (see `RootView`).
    @Entry var screenLayout: ScreenLayout = .compact
    /// The hinge's state, `none` without one.
    @Entry var hinge: Hinge = .none
    /// The window's size, bars and all; zero until it is measured. The fold is at its middle.
    @Entry var windowSize: CGSize = .zero
}

extension View {
    /// Works out the layout from the window's size and the hinge, and hands it down. Put on the
    /// window's root view, which fills the window.
    func readsScreenLayout() -> some View {
        modifier(ScreenLayoutReader())
    }
}

private struct ScreenLayoutReader: ViewModifier {
    @State private var size: CGSize = .zero
    @State private var hinge: Hinge = .none

    func body(content: Content) -> some View {
        content
            .environment(\.screenLayout, ScreenLayout.of(size: size, hinge: hinge))
            .environment(\.hinge, hinge)
            .environment(\.windowSize, size)
            .background {
                WindowReader(size: $size, hinge: $hinge)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

/// A blank view that reports the size of the window it is in, bars and all, and the hinge of the
/// screen that window is on (from a `UIHingeInteraction`).
private struct WindowReader: UIViewRepresentable {
    @Binding var size: CGSize
    @Binding var hinge: Hinge

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        let size = $size, hinge = $hinge
        probe.onWindowSize = { new in
            if size.wrappedValue != new { size.wrappedValue = new }
        }
        if #available(iOS 27.1, *) {
            probe.addInteraction(UIHingeInteraction { _, update in
                let new = Self.hinge(update.hinge)
                if hinge.wrappedValue != new { hinge.wrappedValue = new }
            })
        }
        return probe
    }

    func updateUIView(_ uiView: Probe, context: Context) {}

    @available(iOS 27.1, *)
    private static func hinge(_ hinge: UIHinge?) -> Hinge {
        guard let hinge else { return .none }
        switch hinge.status {
        case .closed: return .closed
        case .partiallyOpen: return .partiallyOpen
        case .fullyOpen: return .fullyOpen
        default: return .unknown
        }
    }

    /// Laid out again whenever the window's root view is, which a change of the window's size causes.
    final class Probe: UIView {
        var onWindowSize: ((CGSize) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        private func report() {
            guard let window else { return }
            onWindowSize?(window.bounds.size)
        }
    }
}

/// Two panels either side of the fold, with a gap at least as wide as the fold centred on it: side
/// by side, or (`axis: .vertical`) one above the other. The fold is the middle of the window, so the
/// panels are as wide as the window allows each side of it, and a bar rail at one edge (where iOS
/// puts the tab bar on the Duo) narrows only the panel beside it.
///
/// The fold is taken from the window's size (see `readsScreenLayout()`) and this view's place in the
/// window, so it can sit inside the safe area. Each panel lays out its own content; wrap a panel in
/// `FoldPanel` for a scrolling column.
struct FoldSplit<First: View, Second: View>: View {
    var axis: Axis = .horizontal
    @ViewBuilder var first: First
    @ViewBuilder var second: Second

    /// The gap over the fold. With each panel's own 20 point margin, nothing is drawn within 32 points
    /// of the fold, and nothing a finger presses within 44.
    static var gap: CGFloat { 24 }

    @Environment(\.windowSize) private var window

    var body: some View {
        // A GeometryReader takes all the space it is offered, so the panels' sizes never feed back
        // into the space they are given.
        GeometryReader { proxy in
            let bounds = proxy.frame(in: .global)
            let horizontal = axis == .horizontal
            let length = horizontal ? bounds.width : bounds.height
            // The middle of the window, from this view's edge; until it is measured, the middle of this view.
            let fold = window == .zero ? length / 2
                : (horizontal ? window.width / 2 - bounds.minX : window.height / 2 - bounds.minY)
            let firstLength = max(0, min(length, fold) - Self.gap / 2)
            let secondLength = max(0, length - max(0, fold) - Self.gap / 2)
            if horizontal {
                HStack(spacing: Self.gap) {
                    first.frame(width: firstLength, height: proxy.size.height, alignment: .top)
                    second.frame(width: secondLength, height: proxy.size.height, alignment: .top)
                }
            } else {
                VStack(spacing: Self.gap) {
                    first.frame(width: proxy.size.width, height: firstLength)
                    second.frame(width: proxy.size.width, height: secondLength)
                }
            }
        }
    }
}

/// A scrolling column for one panel of a `FoldSplit`, with the app's 20 point margins.
struct FoldPanel<Content: View>: View {
    var spacing: CGFloat = 14
    /// Give flexible gaps any spare height while allowing taller content to scroll.
    var minimumHeight: CGFloat? = nil
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                content
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .frame(minHeight: minimumHeight, alignment: .top)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// Two columns of cards side by side in one scroll, for an upright iPad (`ScreenLayout.tall`).
struct TwoColumns<First: View, Second: View>: View {
    @ViewBuilder var first: First
    @ViewBuilder var second: Second

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 14) { first }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 14) { second }
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

extension View {
    /// Keeps a page of rows to a comfortable width in the middle of an iPad's screen, so a row's name
    /// and its value stay near each other. An iPhone is narrower than this, and the Duo keeps its
    /// own layouts.
    func readableWidth() -> some View {
        modifier(ReadableWidth())
    }
}

private struct ReadableWidth: ViewModifier {
    @Environment(\.hinge) private var hinge

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: hinge == .none ? 720 : .infinity)
            .frame(maxWidth: .infinity)
    }
}

extension UIDevice {
    /// "iPad" or "iPhone", for sentences about the device in hand.
    static var spokenName: String { current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
}
