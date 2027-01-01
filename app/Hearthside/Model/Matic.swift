import Foundation

/// What the Matic robot vacuum is doing, from the two readings Home Assistant has for it over Matter:
/// the vacuum's state and its error. Matter reports no location, not even the room it is in, so the
/// app only knows whether the robot is on its dock in the Kitchen.
struct MaticStatus: Equatable {
    enum Activity: Equatable { case docked, cleaning, returning, paused, stopped, problem, offline }

    let activity: Activity
    /// The error in a few words, when there is one.
    let problem: String?

    /// `state` is the vacuum entity's; `error` is `sensor.matic_operational_error`'s.
    init(state: String?, error: String? = nil) {
        switch state {
        case "docked": activity = .docked
        case "cleaning": activity = .cleaning
        case "returning": activity = .returning
        case "paused": activity = .paused
        case "idle": activity = .stopped
        case "error": activity = .problem
        default: activity = .offline
        }
        problem = activity == .problem ? Self.problems[error ?? ""] ?? "Needs attention" : nil
        // These leave the robot out on the floor. The rest (a full bin, a missing tank) can as well
        // happen on the dock, so they say nothing about where it is.
        let stranded = ["stuck", "failed_to_find_charging_dock", "cannot_reach_target_area", "wheels_jammed", "brush_jammed"]
        switch activity {
        case .docked: isDocked = true
        case .cleaning, .returning, .paused, .stopped: isDocked = false
        case .problem: isDocked = stranded.contains(error ?? "") ? false : nil
        case .offline: isDocked = nil
        }
    }

    /// Whether the robot is sitting on its dock; nil when Home Assistant's readings don't say.
    let isDocked: Bool?

    var title: String {
        switch activity {
        case .docked: "Docked"
        case .cleaning: "Cleaning"
        case .returning: "Returning"
        case .paused: "Paused"
        case .stopped: "Stopped"
        case .problem: problem ?? "Needs attention"
        case .offline: "Offline"
        }
    }

    /// Matter's error names for a robot vacuum, as the Matic reports them, in the app's words.
    private static let problems = [
        "stuck": "Stuck",
        "failed_to_find_charging_dock": "Can't find its dock",
        "cannot_reach_target_area": "Can't reach the room",
        "wheels_jammed": "Wheels jammed",
        "brush_jammed": "Brush jammed",
        "navigation_sensor_obscured": "Sensor blocked",
        "dust_bin_full": "Dust bin full",
        "dust_bin_missing": "Dust bin missing",
        "water_tank_empty": "Water tank empty",
        "water_tank_missing": "Water tank missing",
        "water_tank_lid_open": "Water tank lid open",
        "dirty_water_tank_full": "Dirty water tank full",
        "dirty_water_tank_missing": "Dirty water tank missing",
        "mop_cleaning_pad_missing": "Mop pad missing",
        "low_battery": "Battery low",
        "unable_to_start_or_resume": "Can't start",
        "unable_to_complete_operation": "Couldn't finish",
    ]
}
