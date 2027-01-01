import Foundation

// The house's electricity, for the Energy screen: what was used, from the utility, and what it
// cost, which Home Assistant's `hearthside_energy` integration works out from the rates on the bill.
// Home Assistant keeps both as statistics and adds them up by day; weeks, months and years are made
// from those days here.

/// One day's electricity.
struct EnergyDay: Equatable {
    /// The day's start, at the house.
    let day: Date
    let kWh: Double
    /// Nil until Home Assistant has worked the day's cost out.
    let cost: Double?
}

/// Every day Home Assistant has, oldest first.
struct EnergyHistory: Equatable {
    /// The house's own calendar: a day there is a day here, wherever the phone is.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        calendar.locale = .current
        calendar.firstWeekday = Calendar.current.firstWeekday
        return calendar
    }()

    let days: [EnergyDay]

    init(days: [EnergyDay]) { self.days = days.sorted { $0.day < $1.day } }

    /// Reads the reply to `recorder/statistics_during_period` with a period of "day". Home Assistant
    /// gives times in milliseconds.
    init(statistics reply: [String: Any], usage: String, cost: String) {
        func byDay(_ id: String) -> [Date: Double] {
            let rows = reply[id] as? [[String: Any]] ?? []
            return rows.reduce(into: [:]) { days, row in
                guard let start = (row["start"] as? NSNumber)?.doubleValue,
                      let change = (row["change"] as? NSNumber)?.doubleValue else { return }
                let day = Self.calendar.startOfDay(for: Date(timeIntervalSince1970: start / 1000))
                days[day, default: 0] += change
            }
        }
        let costs = byDay(cost)
        self.init(days: byDay(usage).map { EnergyDay(day: $0.key, kWh: $0.value, cost: costs[$0.key]) })
    }

    var hasCosts: Bool { days.contains { $0.cost != nil } }

    func days(in interval: DateInterval) -> [EnergyDay] {
        // A `DateInterval` contains its end, which is the next period's first day.
        days.filter { $0.day >= interval.start && $0.day < interval.end }
    }

    /// The bars to draw for a period: its days, or a year's months. Only those with data.
    func bars(in period: EnergyPeriod) -> [EnergyBar] {
        let unit = period.span.barUnit
        let groups = Dictionary(grouping: days(in: period.interval)) {
            Self.calendar.dateInterval(of: unit, for: $0.day)?.start ?? $0.day
        }
        return groups.map { EnergyBar(start: $0.key, total: EnergyTotal($0.value)) }.sorted { $0.start < $1.start }
    }

    func total(in interval: DateInterval) -> EnergyTotal { EnergyTotal(days(in: interval)) }

    /// The period before, cut to as many days as this one has so far, for a fair comparison. Nil when
    /// the history does not reach back over all of it.
    func comparison(for period: EnergyPeriod) -> EnergyComparison? {
        guard let first = days.first?.day, let last = days(in: period.interval).last?.day else { return nil }
        let before = period.moved(by: -1)
        guard first <= before.interval.start,
              let end = Self.calendar.date(byAdding: .day, value: 1, to: last) else { return nil }
        guard end < period.interval.end else {
            return EnergyComparison(total: total(in: before.interval), period: before, isPartial: false)
        }
        let count = Self.calendar.dateComponents([.day], from: period.interval.start, to: end).day ?? 0
        let cut = Self.calendar.date(byAdding: .day, value: count, to: before.interval.start) ?? before.interval.end
        let interval = DateInterval(start: before.interval.start, end: min(cut, before.interval.end))
        return EnergyComparison(total: total(in: interval), period: before, isPartial: true)
    }
}

/// Usage and cost added up over some days.
struct EnergyTotal: Equatable {
    let kWh: Double
    /// Nil when none of the days has a cost.
    let cost: Double?

    init(kWh: Double, cost: Double?) {
        self.kWh = kWh
        self.cost = cost
    }

    init(_ days: [EnergyDay]) {
        kWh = days.reduce(0) { $0 + $1.kWh }
        let costs = days.compactMap(\.cost)
        cost = costs.isEmpty ? nil : costs.reduce(0, +)
    }
}

/// One bar of a chart, and one row of the list under it: a day, or a month of a year.
struct EnergyBar: Equatable, Identifiable {
    let start: Date
    let total: EnergyTotal

    var id: Date { start }
}

/// The period before the one on screen, for "less than November".
struct EnergyComparison: Equatable {
    let total: EnergyTotal
    let period: EnergyPeriod
    /// True while the period on screen is still going: only the same first days were added up.
    let isPartial: Bool

    /// "12% less than November", or nil when there is nothing to compare with.
    func text(_ measure: EnergyMeasure, now: EnergyTotal) -> String? {
        guard let old = measure.value(total), let new = measure.value(now), old > 0 else { return nil }
        let name = isPartial ? "the same days of \(period.shortTitle)" : period.shortTitle
        let percent = Int((abs(new - old) / old * 100).rounded())
        if percent == 0 { return "About even with \(name)" }
        return "\(percent)% \(new > old ? "more" : "less") than \(name)"
    }
}

/// What a chart shows.
enum EnergyMeasure: Hashable {
    case cost, usage

    var title: String { self == .cost ? "Cost" : "Usage" }

    func value(_ total: EnergyTotal) -> Double? { self == .cost ? total.cost : total.kWh }

    /// "$81.51" or "188 kWh"; a tenth of a kWh is shown for small amounts, such as a day's.
    func text(_ value: Double) -> String {
        switch self {
        case .cost: value.formatted(.currency(code: "USD"))
        case .usage: "\(value.formatted(.number.precision(.fractionLength(value < 100 ? 1 : 0)))) kWh"
        }
    }

    /// A round number beside a grid line: "$5" or "10".
    func axisText(_ value: Double) -> String {
        let number = value.formatted(.number.precision(.fractionLength(0...1)))
        return self == .cost ? "$\(number)" : number
    }
}

/// How much time the screen shows at once.
enum EnergySpan: String, CaseIterable, Identifiable {
    case week, month, year

    var id: Self { self }
    var title: String { rawValue.capitalized }
    var component: Calendar.Component { self == .week ? .weekOfYear : self == .month ? .month : .year }
    var barUnit: Calendar.Component { self == .year ? .month : .day }
}

/// A week, month or year at the house.
struct EnergyPeriod: Equatable {
    let span: EnergySpan
    let interval: DateInterval

    init(_ span: EnergySpan, containing date: Date) {
        self.span = span
        interval = EnergyHistory.calendar.dateInterval(of: span.component, for: date)
            ?? DateInterval(start: date, duration: 0)
    }

    func moved(by count: Int) -> EnergyPeriod {
        let date = EnergyHistory.calendar.date(byAdding: span.component, value: count, to: interval.start)
        return EnergyPeriod(span, containing: date ?? interval.start)
    }

    /// "Dec 20 – 26, 2026", "December 2026" or "2026".
    var title: String {
        switch span {
        case .week:
            // The last day itself, not the midnight that ends it.
            let last = interval.end.addingTimeInterval(-1)
            var style = Date.IntervalFormatStyle.interval.month(.abbreviated).day().year()
            style.timeZone = EnergyHistory.calendar.timeZone
            return (interval.start..<last).formatted(style)
        case .month: return interval.start.formatted(Self.style.month(.wide).year())
        case .year: return interval.start.formatted(Self.style.year())
        }
    }

    /// The title without what goes without saying, for a sentence: "November", "2025", "the week before".
    var shortTitle: String {
        switch span {
        case .week: "the week before"
        case .month: interval.start.formatted(Self.style.month(.wide))
        case .year: title
        }
    }

    /// Dates written for the house's time zone.
    static var style: Date.FormatStyle {
        Date.FormatStyle(calendar: EnergyHistory.calendar, timeZone: EnergyHistory.calendar.timeZone)
    }
}

extension EnergyHistory {
    /// Two years of made-up days up to yesterday, for demo mode: busiest in summer and midwinter, with
    /// some days busier than others. The same every time for the same day.
    static func demo(now: Date = Date()) -> EnergyHistory {
        let today = calendar.startOfDay(for: now)
        return EnergyHistory(days: (1...760).compactMap { ago in
            guard let day = calendar.date(byAdding: .day, value: -ago, to: today) else { return nil }
            let dayOfYear = Double(calendar.ordinality(of: .day, in: .year, for: day) ?? 1)
            let season = 1.6 * cos(dayOfYear / 365 * 4 * .pi)
            let number = Double(calendar.dateComponents([.day], from: .distantPast, to: day).day ?? 0)
            let mood = 1.8 * sin(number * 1.7) + 1.2 * sin(number * 0.61)
            let weekend = calendar.isDateInWeekend(day) ? 1.5 : 0
            let kWh = max(1.5, 7.5 + season + mood + weekend)
            return EnergyDay(day: day, kWh: kWh, cost: kWh * 0.336 + 0.79)
        })
    }
}
