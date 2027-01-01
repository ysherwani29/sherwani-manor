import SwiftUI

/// A device's status in a few words, with a color: blue when all is well (as in the Whisker app),
/// orange when it needs attention soon, red for a fault, gray when it is off or out of reach.
struct DeviceStatus: Equatable {
    let title: String
    let tint: Color

    static let offline = DeviceStatus(title: "Offline", tint: .gray)
}

enum PetStatus {
    /// What the Litter-Robot 4 is doing, from its status code. The codes and their meanings come
    /// from Whisker; the titles are shortened to fit the Home screen.
    static func litterRobot(code: String?) -> DeviceStatus {
        guard let code, !["unavailable", "unknown", ""].contains(code) else { return .offline }
        switch code {
        case "rdy", "ccc": return DeviceStatus(title: "Ready", tint: .blue)
        case "cd": return DeviceStatus(title: "Cat Detected", tint: .blue)
        case "cst": return DeviceStatus(title: "Waiting to Clean", tint: .blue)
        case "ccp": return DeviceStatus(title: "Cleaning", tint: .blue)
        case "ec": return DeviceStatus(title: "Emptying", tint: .blue)
        case "csi": return DeviceStatus(title: "Cycle Interrupted", tint: .orange)
        case "df1", "df2": return DeviceStatus(title: "Drawer Almost Full", tint: .orange)
        case "p": return DeviceStatus(title: "Paused", tint: .orange)
        case "dfs", "sdf": return DeviceStatus(title: "Drawer Full", tint: .red)
        case "br": return DeviceStatus(title: "Bonnet Removed", tint: .red)
        case "csf", "scf": return DeviceStatus(title: "Cat Sensor Fault", tint: .red)
        case "dhf", "dpf", "hpf": return DeviceStatus(title: "Position Fault", tint: .red)
        case "otf": return DeviceStatus(title: "Motor Fault", tint: .red)
        case "pd", "spf": return DeviceStatus(title: "Pinch Detected", tint: .red)
        case "pwru": return DeviceStatus(title: "Starting Up", tint: .gray)
        case "pwrd": return DeviceStatus(title: "Powering Down", tint: .gray)
        case "off": return DeviceStatus(title: "Off", tint: .gray)
        case "offline": return .offline
        default: return DeviceStatus(title: "Status \(code.uppercased())", tint: .gray)
        }
    }

    /// Home Assistant has no status reading for the feeder, so it is Ready whenever it can be reached.
    static func feeder(isAvailable: Bool) -> DeviceStatus {
        isAvailable ? DeviceStatus(title: "Ready", tint: .blue) : .offline
    }

    /// The litter in the globe, in words. Home Assistant gives only a percentage, and Whisker does
    /// not publish where its own "Optimal" ends, so these cutoffs are our own.
    static func litterLevel(_ percent: Double) -> (title: String, tint: Color) {
        switch percent {
        case 70...: ("Optimal", .green)
        case 40..<70: ("Low", .orange)
        default: ("Refill", .red)
        }
    }
}

/// What the Litter-Robot did in a day, counted from its lines in the activity feed.
struct LitterDay: Equatable {
    let visits: Int
    let cleanCycles: Int
    let lastVisit: Date?

    init(events: [ActivityItem]) {
        let visitDates = events.filter { $0.title == ActivityFeed.catVisitTitle }.map(\.date)
        visits = visitDates.count
        cleanCycles = events.filter { $0.title == ActivityFeed.cleanCycleTitle }.count
        lastVisit = visitDates.max()
    }
}

/// Words for the readings and settings on the pet screens.
enum PetFormat {
    private static let eighths = ["", "⅛", "¼", "⅜", "½", "⅝", "¾", "⅞"]

    /// "¼ cup", "1½ cups", "None". Whisker measures food in eighths of a cup.
    static func cups(_ value: Double) -> String {
        guard value > 0.001 else { return "None" }
        let count = (value * 8).rounded()
        guard abs(value * 8 - count) < 0.01 else { return String(format: "%.2f cups", value) }
        let whole = Int(count) / 8, part = eighths[Int(count) % 8]
        return "\(whole == 0 ? part : "\(whole)\(part)") \(count > 8 ? "cups" : "cup")"
    }

    /// "14.7 lb".
    static func weight(_ value: Double, unit: String?) -> String {
        String(format: "%.1f", value) + " " + (unit ?? "lb")
    }

    /// One choice of a setting, in words: "7 min", "¼ cup", "Auto".
    static func option(_ raw: String, for entityId: String) -> String {
        if ["unknown", "unavailable", ""].contains(raw) { return "Not set" }
        switch entityId {
        case HouseConfig.litterRobotWaitTime: return Int(raw).map { "\($0) min" } ?? raw
        case HouseConfig.feederMealSize: return Double(raw).map(cups) ?? raw
        default: return words(raw)
        }
    }

    /// "Off" when there are no times, otherwise "11:00 PM – 7:00 AM".
    static func sleepMode(start: Date?, end: Date?, timeZone: TimeZone = .current) -> String {
        guard let start, let end else { return "Off" }
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = timeZone
        return "\(start.formatted(style)) – \(end.formatted(style))"
    }

    /// The litter hopper's state in words, and whether it needs someone.
    static func hopper(_ state: String) -> (title: String, needsAttention: Bool) {
        switch state {
        case "enabled", "ready": ("Ready", false)
        case "disabled": ("Off", false)
        case "empty": ("Empty", true)
        case "litter_low": ("Litter low", true)
        case "jammed": ("Jammed", true)
        case "motor_fault_short", "motor_ot_amps", "motor_disconnected": ("Motor fault", true)
        case "offline": ("Offline", true)
        default: (words(state), false)
        }
    }

    /// A time today as "4:00 PM"; on another day with the day in front: "Tomorrow, 4:00 AM", "Nov 28, 10:03 PM".
    static func time(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = calendar.timeZone
        let time = date.formatted(style)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow, \(time)"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday, \(time)"
        }
        var day = Date.FormatStyle().month(.abbreviated).day()
        day.timeZone = calendar.timeZone
        return "\(date.formatted(day)), \(time)"
    }

    /// "litter_low" → "Litter low".
    private static func words(_ raw: String) -> String {
        let text = raw.replacingOccurrences(of: "_", with: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
