import WidgetKit
import UIKit

/// What a widget draws at one moment.
struct HouseEntry: TimelineEntry {
    enum Source: Equatable {
        /// The house, read from Home Assistant or shared by the app.
        case live
        /// The app's demo data.
        case demo
        /// Made-up data for the widget gallery.
        case sample
        /// No Home Assistant address and token saved yet.
        case notSetUp
        /// Home Assistant did not answer, and there is no earlier reading to show.
        case unreachable
    }

    var date: Date
    var house: HouseSnapshot?
    /// The Front Door camera's last still, as the app kept it.
    var still: CameraStill?
    var source: Source
    /// True when the reading is too old to stand for the house as it is now (see `WidgetSchedule`).
    var isStale = false
    /// Marks the unlock link as coming from one of the app's own widgets (see `AppLink`).
    var linkKey = ""

    static func sample(now: Date = .now) -> HouseEntry {
        HouseEntry(date: now, house: .sample(now: now), source: .sample)
    }
}

/// Reads the house for the widgets.
enum HouseReader {
    static func entry(now: Date = .now) async -> HouseEntry {
        let key = SharedStore.linkKey
        if SharedStore.isDemo {
            // The app's made-up house, as it last shared it.
            let shared = SharedStore.loadSnapshot().flatMap { $0.isDemo ? $0 : nil }
            return HouseEntry(date: now, house: shared ?? .sample(now: now), source: .demo, linkKey: key)
        }
        guard let api = HouseAPI.saved() else { return HouseEntry(date: now, source: .notSetUp, linkKey: key) }
        let shared = SharedStore.loadSnapshot().flatMap { $0.isDemo ? nil : $0 }
        let still = SharedStore.loadStill()
        // The app shares a reading whenever the house changes while it is open, and a widget's Lock
        // button leaves one as it finishes. One that fresh is the house as it is.
        if let shared, abs(now.timeIntervalSince(shared.readAt)) < WidgetSchedule.sharedIsFresh {
            return HouseEntry(date: now, house: shared, still: still, source: .live, linkKey: key)
        }
        if let states = await api.states() {
            var house = HouseSnapshot.make(state: { states[$0] }, now: Date())
            house.keepArmingMode(from: shared)
            SharedStore.save(house)
            return HouseEntry(date: now, house: house, still: still, source: .live, linkKey: key)
        }
        // Home Assistant did not answer: show the last reading, with its time.
        guard let shared else { return HouseEntry(date: now, source: .unreachable, linkKey: key) }
        return HouseEntry(date: now, house: shared, still: still, source: .live,
                          isStale: WidgetSchedule.isStale(readAt: shared.readAt, now: now), linkKey: key)
    }
}

struct HouseProvider: TimelineProvider {
    func placeholder(in context: Context) -> HouseEntry { .sample() }

    func getSnapshot(in context: Context, completion: @escaping (HouseEntry) -> Void) {
        // The widget gallery shows made-up data, so nothing of the house appears before a widget is added.
        if context.isPreview {
            completion(.sample())
            return
        }
        Task { completion(await HouseReader.entry()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HouseEntry>) -> Void) {
        Task {
            let now = Date()
            let entry = await HouseReader.entry(now: now)
            var entries = [entry]
            // If iOS does not let the widget look again in time, the reading turns grey by itself.
            if entry.source == .live, !entry.isStale, let house = entry.house,
               let date = WidgetSchedule.turnsStale(readAt: house.readAt, now: now) {
                var later = entry
                later.date = date
                later.isStale = true
                entries.append(later)
            }
            let live = entry.source == .live ? entry.house : nil
            let next = WidgetSchedule.nextRefresh(after: now, door: live?.door, alarm: live?.alarmDisplay)
            completion(Timeline(entries: entries, policy: .after(next)))
        }
    }
}
