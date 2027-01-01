import Foundation
import Testing
@testable import SherwaniManor

// The Energy screen's sums: Home Assistant's daily statistics made into weeks, months and years.

private let calendar = EnergyHistory.calendar

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day))!
}

/// Days in a row from `start`, each with this usage and a cost of half as many dollars.
private func days(from start: Date, count: Int, kWh: Double, hasCost: Bool = true) -> [EnergyDay] {
    (0..<count).map {
        EnergyDay(day: calendar.date(byAdding: .day, value: $0, to: start)!, kWh: kWh, cost: hasCost ? kWh / 2 : nil)
    }
}

/// A row as Home Assistant sends it, with times in milliseconds.
private func row(_ start: Date, _ change: Any) -> [String: Any] {
    ["start": start.timeIntervalSince1970 * 1000, "end": start.timeIntervalSince1970 * 1000 + 86_400_000, "change": change]
}

@Suite("Reading Home Assistant's electricity statistics")
struct EnergyStatisticsTests {
    @Test func usageAndCostAreMatchedByDay() {
        let history = EnergyHistory(statistics: [
            "usage": [row(day(2026, 12, 2), 8.5), row(day(2026, 12, 1), 10)],
            "cost": [row(day(2026, 12, 1), 4.15)],
        ], usage: "usage", cost: "cost")
        #expect(history.days == [EnergyDay(day: day(2026, 12, 1), kWh: 10, cost: 4.15),
                                 EnergyDay(day: day(2026, 12, 2), kWh: 8.5, cost: nil)])
        #expect(history.hasCosts)
    }

    @Test func otherMetersAndBrokenRowsAreLeftOut() {
        let history = EnergyHistory(statistics: [
            "usage": [row(day(2026, 12, 1), 10), row(day(2026, 12, 2), NSNull()), ["change": 3]],
            "other": [row(day(2026, 12, 1), 99)],
        ], usage: "usage", cost: "cost")
        #expect(history.days == [EnergyDay(day: day(2026, 12, 1), kWh: 10, cost: nil)])
        #expect(!history.hasCosts)
    }

    @Test func anEmptyReplyIsAnEmptyHistory() {
        #expect(EnergyHistory(statistics: [:], usage: "usage", cost: "cost").days.isEmpty)
    }

    @Test func theHousesOwnMeterIsAskedFor() {
        #expect(HouseConfig.energyUsage.contains("0000000000"))
        #expect(HouseConfig.energyCost == "sherwani_energy:home_power_cost")
    }
}

@Suite("Energy by week, month and year")
struct EnergyPeriodTests {
    @Test func aMonthHasItsOwnDaysOnly() {
        // The first of the next month is where November's interval ends, and is not part of it.
        let history = EnergyHistory(days: days(from: day(2026, 10, 25), count: 45, kWh: 2))
        let november = EnergyPeriod(.month, containing: day(2026, 11, 15))
        #expect(history.bars(in: november).count == 30)
        #expect(history.total(in: november.interval) == EnergyTotal(kWh: 60, cost: 30))
    }

    @Test func aYearIsDrawnByMonth() {
        let history = EnergyHistory(days: days(from: day(2025, 12, 1), count: 31 + 31 + 28, kWh: 1))
        let bars = history.bars(in: EnergyPeriod(.year, containing: day(2026, 6, 1)))
        #expect(bars.map(\.start) == [day(2026, 1, 1), day(2026, 2, 1)])
        #expect(bars.map(\.total.kWh) == [31, 28])
    }

    @Test func aWeekHasSevenDaysAcrossTheClockChange() {
        // Clocks went back on November 1, 2026: that day has 25 hours.
        let history = EnergyHistory(days: days(from: day(2026, 10, 20), count: 30, kWh: 1))
        #expect(history.bars(in: EnergyPeriod(.week, containing: day(2026, 11, 1))).count == 7)
    }

    @Test func steppingGoesToTheNextMonthWhateverItsLength() {
        let january = EnergyPeriod(.month, containing: day(2026, 1, 31))
        #expect(january.moved(by: 1).interval.start == day(2026, 2, 1))
        #expect(january.moved(by: -1).interval.start == day(2025, 12, 1))
    }

    @Test func daysWithoutACostDoNotHideTheOthers() {
        let some = days(from: day(2026, 12, 1), count: 2, kWh: 4) + days(from: day(2026, 12, 3), count: 1, kWh: 4, hasCost: false)
        #expect(EnergyTotal(some) == EnergyTotal(kWh: 12, cost: 4))
        #expect(EnergyTotal(days(from: day(2026, 12, 3), count: 1, kWh: 4, hasCost: false)).cost == nil)
    }
}

@Suite("Comparing with the period before")
struct EnergyComparisonTests {
    @Test func anUnfinishedMonthIsComparedWithTheSameDays() throws {
        let history = EnergyHistory(days: days(from: day(2026, 11, 1), count: 30, kWh: 10)
                                        + days(from: day(2026, 12, 1), count: 23, kWh: 12))
        let december = EnergyPeriod(.month, containing: day(2026, 12, 23))
        let comparison = try #require(history.comparison(for: december))
        #expect(comparison.isPartial)
        #expect(comparison.total.kWh == 230)
        #expect(comparison.text(.usage, now: history.total(in: december.interval)) == "20% more than the same days of November")
    }

    @Test func aFinishedMonthIsComparedWithAllOfTheOneBefore() throws {
        let history = EnergyHistory(days: days(from: day(2026, 10, 1), count: 31, kWh: 10)
                                        + days(from: day(2026, 11, 1), count: 30, kWh: 10))
        let november = EnergyPeriod(.month, containing: day(2026, 11, 1))
        let comparison = try #require(history.comparison(for: november))
        #expect(!comparison.isPartial)
        #expect(comparison.text(.usage, now: history.total(in: november.interval)) == "3% less than October")
    }

    @Test func anUnfinishedMarchIsNotComparedWithDaysFebruaryDoesNotHave() throws {
        let history = EnergyHistory(days: days(from: day(2026, 2, 1), count: 28 + 30, kWh: 1))
        let comparison = try #require(history.comparison(for: EnergyPeriod(.month, containing: day(2026, 3, 30))))
        #expect(comparison.total.kWh == 28)
    }

    @Test func thereIsNoComparisonBeforeTheHistoryStarts() {
        let history = EnergyHistory(days: days(from: day(2026, 11, 10), count: 40, kWh: 1))
        #expect(history.comparison(for: EnergyPeriod(.month, containing: day(2026, 12, 5))) == nil)
    }

    @Test func aPeriodWithoutCostsHasNoCostToCompare() throws {
        let history = EnergyHistory(days: days(from: day(2026, 10, 1), count: 61, kWh: 1, hasCost: false))
        let november = EnergyPeriod(.month, containing: day(2026, 11, 1))
        let comparison = try #require(history.comparison(for: november))
        #expect(comparison.text(.cost, now: history.total(in: november.interval)) == nil)
    }
}

@Suite("Demo electricity")
struct EnergyDemoTests {
    @Test func demoReachesYesterdayWithoutGaps() {
        let now = day(2026, 12, 24).addingTimeInterval(9 * 3600)
        let history = EnergyHistory.demo(now: now)
        #expect(history.days.last?.day == day(2026, 12, 23))
        #expect(history.days.count == 760)
        #expect(history.days.allSatisfy { $0.kWh > 0 && $0.cost != nil })
        #expect(history == EnergyHistory.demo(now: now))
    }
}
