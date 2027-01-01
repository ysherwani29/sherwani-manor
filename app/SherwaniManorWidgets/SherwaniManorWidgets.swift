import SwiftUI
import WidgetKit

/// The app's widgets: two small, three medium and six large, built round the five things the app
/// is used for most (the front door's state, unlocking it, the Front Door camera, the shades, and
/// who is home). Three of the large ones add the alarm (see `AlarmWidgets`).
///
/// What they may do is fixed:
/// - Unlock is a link that opens the app, which asks for Face ID before it unlocks. Nothing in a
///   widget unlocks the door, and the small widgets don't offer Unlock at all: small widgets also
///   show on Apple's HomeView and in CarPlay, away from the phone and its Face ID.
/// - Lock runs from the widget.
/// - Camera opens the camera's live view, and Shades opens the Shades page. A widget never moves a shade.
/// - Talk opens the app listening, as the Action button's "Talk to the House" does. What you say then
///   goes through Home Assistant, which never unlocks the door or turns the alarm off.
@main
struct SherwaniManorWidgets: WidgetBundle {
    var body: some Widget {
        SmallFrontDoorWidget()
        SmallWhosHomeWidget()
        MediumEverydayWidget()
        MediumCameraWidget()
        MediumShadesWidget()
        LargeCameraWidget()
        LargeRowsWidget()
        LargeHouseWidget()
        // A bundle's list holds ten widgets, so the alarm's three come as a bundle of their own.
        AlarmWidgets().body
        // Control Center, the Lock Screen and the Action button.
        TalkToHouseControl()
    }
}

/// The three large widgets with the alarm.
///
/// What their alarm buttons may do is fixed too:
/// - Arm Home and Arm Away run from the widget, and only while every door and window is closed. With
///   something open they open the app's arm sheet, which says what the panel will skip.
/// - Turn Off and Cancel are links that open the app, which asks for Face ID or the code (Cancel asks
///   for neither when the code is kept on the phone, as in the app). Nothing in a widget turns the
///   alarm off, and the widget extension never reads the alarm's code.
struct AlarmWidgets: WidgetBundle {
    var body: some Widget {
        LargeAlarmWidget()
        LargeAlarmCameraWidget()
        LargeSecurityWidget()
    }
}

// The small widgets have no `disfavoredLocations`, so HomeView and CarPlay offer them.

struct SmallFrontDoorWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SmallFrontDoor", provider: HouseProvider()) { SmallFrontDoorView(entry: $0) }
            .configurationDisplayName("Front Door")
            .description("The Front Door camera's last picture, the lock, and when the bell last rang.")
            .supportedFamilies([.systemSmall])
            .contentMarginsDisabled()
    }
}

struct SmallWhosHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SmallWhosHome", provider: HouseProvider()) { SmallWhosHomeView(entry: $0) }
            .configurationDisplayName("Who's Home")
            .description("Everyone, with the room they're in or Away.")
            .supportedFamilies([.systemSmall])
            .contentMarginsDisabled()
    }
}

struct MediumEverydayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MediumEveryday", provider: HouseProvider()) { MediumEverydayView(entry: $0) }
            .configurationDisplayName("Everyday")
            .description("The front door, who is where, and buttons for Unlock, the camera and the shades.")
            .supportedFamilies([.systemMedium])
            .contentMarginsDisabled()
    }
}

struct MediumCameraWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MediumCamera", provider: HouseProvider()) { MediumCameraView(entry: $0) }
            .configurationDisplayName("Front Door Camera")
            .description("The Front Door camera's last picture, with the door, Unlock and the shades.")
            .supportedFamilies([.systemMedium])
            .contentMarginsDisabled()
    }
}

struct MediumShadesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MediumShades", provider: HouseProvider()) { MediumShadesView(entry: $0) }
            .configurationDisplayName("Door and Shades")
            .description("The front door with Unlock and the camera, and each room's shades at a glance.")
            .supportedFamilies([.systemMedium])
            .contentMarginsDisabled()
    }
}

struct LargeCameraWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LargeCamera", provider: HouseProvider()) { LargeCameraView(entry: $0) }
            .configurationDisplayName("Everything, with Camera")
            .description("The Front Door camera's last picture, the door with Unlock, who is where, and the shades.")
            .supportedFamilies([.systemLarge])
            .contentMarginsDisabled()
    }
}

struct LargeRowsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LargeRows", provider: HouseProvider()) { LargeRowsView(entry: $0) }
            .configurationDisplayName("Everything, in Rows")
            .description("The door with Unlock, who is where, the camera, and each room's shades.")
            .supportedFamilies([.systemLarge])
            .contentMarginsDisabled()
    }
}

struct LargeHouseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LargeHouse", provider: HouseProvider()) { LargeHouseView(entry: $0) }
            .configurationDisplayName("The Whole House")
            .description("Every floor with each person in their room, the lock at the front door, the camera and the shades.")
            .supportedFamilies([.systemLarge])
            .contentMarginsDisabled()
    }
}

struct LargeAlarmWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LargeAlarm", provider: HouseProvider()) { LargeAlarmView(entry: $0) }
            .configurationDisplayName("Alarm and Everyday")
            .description("The alarm with Arm Home, Arm Away and Turn Off, the door with Unlock, who is where, Talk and the shades.")
            .supportedFamilies([.systemLarge])
            .contentMarginsDisabled()
    }
}

struct LargeAlarmCameraWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LargeAlarmCamera", provider: HouseProvider()) { LargeAlarmCameraView(entry: $0) }
            .configurationDisplayName("Alarm, with Camera")
            .description("The Front Door camera's last picture, then the alarm and the door with their buttons.")
            .supportedFamilies([.systemLarge])
            .contentMarginsDisabled()
    }
}

struct LargeSecurityWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LargeSecurity", provider: HouseProvider()) { LargeSecurityView(entry: $0) }
            .configurationDisplayName("Security")
            .description("The alarm's state with its buttons, the smoke, CO and heat detectors, and the front door.")
            .supportedFamilies([.systemLarge])
            .contentMarginsDisabled()
    }
}
