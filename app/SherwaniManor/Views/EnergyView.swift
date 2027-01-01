import Charts
import SwiftUI

/// The house's electricity over time: what it cost and how much was used, by week, month or year.
/// Opened from Settings.
struct EnergyView: View {
    @Environment(HomeStore.self) private var store
    @Environment(\.screenLayout) private var layout

    @State private var history: EnergyHistory?
    @State private var problem: String?
    @State private var span: EnergySpan = .month
    /// A day in the period on screen. Nil shows the newest period with data, which is not always the
    /// one today is in: the utility runs a day or two behind.
    @State private var date: Date?
    /// Where a finger is on either chart.
    @State private var touched: Date?

    /// Everything that decides whether to load again.
    private struct LoadKey: Hashable {
        let isConnected: Bool
        let isDemo: Bool
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let history, let first = history.days.first?.day, let last = history.days.last?.day {
                    let period = EnergyPeriod(span, containing: date ?? last)
                    let bars = history.bars(in: period)
                    let total = history.total(in: period.interval)
                    let comparison = history.comparison(for: period)
                    let selected = touched.flatMap { touch in
                        bars.last { $0.start <= touch && EnergyBarLabel.end(of: $0, in: span) > touch }
                    }

                    EnergySpanPicker(span: $span)
                    EnergyPeriodStepper(title: period.title,
                                        canGoBack: period.interval.start > first,
                                        canGoOn: period.interval.end <= last) { step in
                        // Back at the newest period, another span starts at its newest too.
                        let next = period.moved(by: step).interval
                        date = next.end > last ? nil : next.start
                    }
                    // Side by side on a wide screen, either side of the Duo's fold.
                    let arrangement = switch layout {
                    case .wide: AnyLayout(HStackLayout(alignment: .top, spacing: 40))
                    case .tall: AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                    default: AnyLayout(VStackLayout(spacing: 14))
                    }
                    arrangement {
                        ForEach(history.hasCosts ? [EnergyMeasure.cost, .usage] : [.usage], id: \.self) { measure in
                            EnergyChartCard(measure: measure, period: period, bars: bars, total: total,
                                            comparison: comparison?.text(measure, now: total),
                                            selected: selected, touched: $touched)
                        }
                    }
                    SectionHeading(title: span == .year ? "By Month" : "By Day", small: true)
                    EnergyList(bars: bars, span: span)
                    EnergyNotes(last: last, hasCosts: history.hasCosts)
                } else if let problem {
                    footnote(problem)
                } else if history != nil {
                    footnote("Home Assistant has no electricity data for the main house yet.")
                } else if [.notSetUp, .unreachable].contains(store.connection) {
                    footnote("Not connected to Home Assistant, which keeps the electricity data.")
                } else {
                    ProgressView().tint(Palette.secondary).frame(maxWidth: .infinity, minHeight: 240)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
        }
        .screenBackground()
        .navigationTitle("Energy")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .refreshable { await load() }
        .task(id: LoadKey(isConnected: store.status == .connected, isDemo: store.isDemo)) { await load() }
    }

    /// Loads every day at once, so changing the dates needs no waiting. What is on screen stays while
    /// it loads again, and if that fails.
    private func load() async {
        guard store.canSendCommands else { return }
        do {
            history = try await store.energyHistory()
            problem = nil
        } catch is CancellationError {
        } catch {
            problem = "Could not load the electricity data: \(error.localizedDescription)"
        }
    }
}

/// Week, Month or Year.
private struct EnergySpanPicker: View {
    @Binding var span: EnergySpan

    var body: some View {
        HStack(spacing: 8) {
            ForEach(EnergySpan.allCases) { choice in
                ChipButton(title: choice.title, isOn: span == choice) { span = choice }
            }
        }
    }
}

/// The dates on screen, with an arrow either side to go back and forward.
private struct EnergyPeriodStepper: View {
    let title: String
    let canGoBack: Bool
    let canGoOn: Bool
    let move: (Int) -> Void

    var body: some View {
        HStack {
            arrow("chevron.left", "Earlier", by: -1, isEnabled: canGoBack)
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            arrow("chevron.right", "Later", by: 1, isEnabled: canGoOn)
        }
    }

    private func arrow(_ image: String, _ label: String, by step: Int, isEnabled: Bool) -> some View {
        Button { move(step) } label: { Image(systemName: image) }
            .buttonStyle(RoundButtonStyle())
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.35)
            .accessibilityLabel(label)
    }
}

/// How a bar's dates are written.
private enum EnergyBarLabel {
    static func end(of bar: EnergyBar, in span: EnergySpan) -> Date {
        EnergyHistory.calendar.date(byAdding: span.barUnit, value: 1, to: bar.start) ?? bar.start
    }

    /// "Mon, Dec 14", or "December" in a year.
    static func full(_ start: Date, in span: EnergySpan) -> String {
        start.formatted(span == .year ? EnergyPeriod.style.month(.wide)
                                      : EnergyPeriod.style.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// Under the chart: "Mon", "14" or "D".
    static func axis(_ start: Date, in span: EnergySpan) -> String {
        switch span {
        case .week: start.formatted(EnergyPeriod.style.weekday(.abbreviated))
        case .month: start.formatted(EnergyPeriod.style.day())
        case .year: start.formatted(EnergyPeriod.style.month(.narrow))
        }
    }
}

/// One measure's chart: its total for the period, how that compares, and a bar for each day or month.
/// While a finger is on it, the total gives way to that bar's amount.
private struct EnergyChartCard: View {
    let measure: EnergyMeasure
    let period: EnergyPeriod
    let bars: [EnergyBar]
    let total: EnergyTotal
    let comparison: String?
    let selected: EnergyBar?
    @Binding var touched: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(measure.title).font(Typeface.caption).foregroundStyle(Palette.secondary)
                Text(amount)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Palette.text)
                Text(detail).font(Typeface.detail).foregroundStyle(Palette.secondary)
            }
            .accessibilityElement(children: .combine)
            EnergyChart(measure: measure, period: period, bars: bars, selected: selected?.start, touched: $touched)
        }
        .card(padding: EdgeInsets(top: 14, leading: 14, bottom: 12, trailing: 14))
    }

    private var amount: String {
        measure.value(selected?.total ?? total).map(measure.text) ?? "No cost yet"
    }

    private var detail: String {
        // A space keeps the line's height when there is nothing to compare with.
        selected.map { EnergyBarLabel.full($0.start, in: period.span) } ?? comparison ?? " "
    }
}

private struct EnergyChart: View {
    let measure: EnergyMeasure
    let period: EnergyPeriod
    let bars: [EnergyBar]
    let selected: Date?
    @Binding var touched: Date?

    @State private var width: CGFloat = 0

    var body: some View {
        Chart(bars) { bar in
            if let value = measure.value(bar.total) {
                BarMark(x: .value("Date", bar.start, unit: period.span.barUnit, calendar: EnergyHistory.calendar),
                        y: .value(measure.title, value), width: .fixed(barWidth))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: corner, topTrailingRadius: corner))
                    .foregroundStyle(selected == nil || selected == bar.start ? Palette.text : Palette.dimBorder)
                    .accessibilityLabel(EnergyBarLabel.full(bar.start, in: period.span))
                    .accessibilityValue(measure.text(value))
            }
        }
        .chartXScale(domain: period.interval.start...period.interval.end)
        .chartXAxis(.hidden)
        .chartYScale(domain: 0...top)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { mark in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Palette.divider)
                if let value = mark.as(Double.self) {
                    AxisValueLabel {
                        Text(measure.axisText(value))
                            .font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondary)
                            // As wide in both charts, so their bars line up.
                            .frame(width: Self.axisWidth - 8, alignment: .leading)
                    }
                }
            }
        }
        .chartXSelection(value: $touched)
        .chartOverlay { proxy in
            // An axis label starts at its date, which puts it beside a thin bar rather than under it.
            GeometryReader { geometry in
                if let plot = proxy.plotFrame.map({ geometry[$0] }) {
                    ForEach(ticks, id: \.self) { tick in
                        if let x = proxy.position(forX: middle(of: tick)) {
                            Text(EnergyBarLabel.axis(tick, in: period.span))
                                .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                                .fixedSize()
                                .position(x: plot.minX + x, y: plot.maxY + 12)
                        }
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .frame(height: 130)
        .padding(.bottom, 20)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .sensoryFeedback(.selection, trigger: selected) { _, new in new != nil }
    }

    private static let axisWidth: CGFloat = 38

    /// A little above the tallest bar.
    private var top: Double {
        max(bars.compactMap { measure.value($0.total) }.max() ?? 0, 1) * 1.08
    }

    /// Every day or month of the period, whether it has data or not.
    private var slots: [Date] {
        var found: [Date] = []
        var next = period.interval.start
        while next < period.interval.end {
            found.append(next)
            guard let after = EnergyHistory.calendar.date(byAdding: period.span.barUnit, value: 1, to: next) else { break }
            next = after
        }
        return found
    }

    /// The slots with a label: all of them, or one a week in a month.
    private var ticks: [Date] {
        let slots = slots
        guard period.span == .month else { return slots }
        return stride(from: 0, to: slots.count, by: 7).map { slots[$0] }
    }

    /// Halfway through a slot, where its bar stands.
    private func middle(of start: Date) -> Date {
        let end = EnergyHistory.calendar.date(byAdding: period.span.barUnit, value: 1, to: start) ?? start
        return start.addingTimeInterval(end.timeIntervalSince(start) / 2)
    }

    /// Two thirds of a slot, but never a thick block.
    private var barWidth: CGFloat {
        min(24, max(2, (width - Self.axisWidth) / CGFloat(max(slots.count, 1)) * 0.66))
    }

    private var corner: CGFloat { min(4, barWidth / 3) }
}

/// The same numbers as the charts, newest first.
private struct EnergyList: View {
    let bars: [EnergyBar]
    let span: EnergySpan

    var body: some View {
        CardRows {
            ForEach(bars.reversed()) { bar in
                EnergyListRow(title: EnergyBarLabel.full(bar.start, in: span), total: bar.total)
            }
        }
    }
}

private struct EnergyListRow: View {
    let title: String
    let total: EnergyTotal

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(Typeface.key).foregroundStyle(Palette.secondary)
            Spacer(minLength: 8)
            Text(EnergyMeasure.usage.text(total.kWh)).font(Typeface.detail).foregroundStyle(Palette.secondary)
            if let cost = total.cost {
                Text(EnergyMeasure.cost.text(cost)).font(Typeface.value).foregroundStyle(Palette.text)
                    .frame(minWidth: 64, alignment: .trailing)
            }
        }
        .monospacedDigit()
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

/// What the numbers are and are not.
private struct EnergyNotes: View {
    let last: Date
    let hasCosts: Bool

    var body: some View {
        VStack(spacing: 8) {
            footnote("The utility's data runs a day or two behind; the newest is from \(last.formatted(EnergyPeriod.style.month(.abbreviated).day())).")
            if hasCosts {
                footnote("Costs are estimates from the rates on your electricity bill, with taxes and the daily fixed charge. Older dates use the earliest rate Home Assistant has.")
            } else {
                footnote("Home Assistant has not worked out any costs yet.")
            }
        }
    }
}
