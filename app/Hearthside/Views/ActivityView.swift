import SwiftUI

/// What has happened in the house, opened from Settings: from Home Assistant's logbook, with filters for the type of
/// activity and the dates. New events are added at the top as they happen.
struct ActivityView: View {
    @Environment(HomeStore.self) private var store

    /// The types to show. Empty means every type.
    @State private var kinds: Set<ActivityKind> = []
    @State private var dates: DateChoice = .today
    /// The day shown when `dates` is `.oneDay`.
    @State private var day = Date()

    private enum DateChoice: Hashable {
        case today, yesterday, week, oneDay
    }

    /// Everything that decides what to load. Loading starts again when any of it changes.
    private struct LoadKey: Hashable {
        let range: ActivityRange
        let isConnected: Bool
        let isDemo: Bool
    }

    private var range: ActivityRange {
        switch dates {
        case .today: .today
        case .yesterday: .yesterday
        case .week: .lastSevenDays
        case .oneDay: .day(Calendar.current.startOfDay(for: day))
        }
    }

    private var shown: [ActivityItem] {
        kinds.isEmpty ? store.activity : store.activity.filter { kinds.contains($0.kind) }
    }

    /// The shown items split by day, newest day first.
    private var days: [(day: Date, items: [ActivityItem])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: shown) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0] ?? []) }
    }

    /// Home Assistant keeps about ten days of history by default.
    private var earliestDay: Date {
        Calendar.current.date(byAdding: .day, value: -10, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                filters
                if let error = store.activityError {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.warning)
                        Text(error).font(Typeface.detail).foregroundStyle(Palette.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(14)
                    .card(border: Palette.warningBorder, padding: EdgeInsets())
                }
                ForEach(days, id: \.day) { group in
                    SectionHeading(title: title(for: group.day),
                                   note: group.items.count == 1 ? "1 event" : "\(group.items.count) events", small: true)
                    CardRows {
                        ForEach(group.items) { item in
                            ActivityRow(item: item)
                        }
                    }
                }
                if shown.isEmpty, store.activityError == nil {
                    Group {
                        if store.activityIsLoading {
                            ProgressView("Loading activity…").tint(Palette.secondary)
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "clock").font(.system(size: 32, weight: .light))
                                Text("No Activity").font(Typeface.title).foregroundStyle(Palette.text)
                                Text(kinds.isEmpty ? "Nothing was recorded on these dates."
                                                   : "Nothing of these types was recorded on these dates.")
                                    .font(Typeface.detail)
                            }
                        }
                    }
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .refreshable { await store.loadActivity(range) }
        .task(id: LoadKey(range: range, isConnected: store.status == .connected, isDemo: store.isDemo)) {
            await store.loadActivity(range)
        }
    }

    /// Types of activity, then dates.
    private var filters: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ChipButton(title: "All", isOn: kinds.isEmpty) { kinds = [] }
                    ForEach(ActivityKind.allCases) { kind in
                        ChipButton(title: kind.title, systemImage: kind.systemImage, isOn: kinds.contains(kind)) {
                            if kinds.contains(kind) { kinds.remove(kind) } else { kinds.insert(kind) }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)

            SegmentedChoice(options: [("Today", DateChoice.today), ("Yesterday", .yesterday),
                                      ("7 Days", .week), ("Pick Day", .oneDay)],
                            selection: $dates)

            if dates == .oneDay {
                DatePicker("Day", selection: $day, in: earliestDay...Date(), displayedComponents: .date)
                    .font(Typeface.title)
                    .foregroundStyle(Palette.text)
            }
        }
        .animation(.smooth, value: dates)
    }

    private func title(for day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month().day())
    }
}

/// One line of activity: its icon, what happened, and when. Also used on the pet screens.
struct ActivityRow: View {
    let item: ActivityItem

    var body: some View {
        InfoRow(systemImage: item.systemImage, title: item.title, subtitle: item.detail, minHeight: 56) {
            Text(item.date, format: .dateTime.hour().minute())
                .font(Typeface.detail)
                .foregroundStyle(Palette.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
