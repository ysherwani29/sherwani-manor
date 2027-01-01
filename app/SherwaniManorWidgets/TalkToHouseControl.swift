import AppIntents
import SwiftUI
import WidgetKit

/// "Talk to the House", for Control Center, the Lock Screen and the Action button: opens the app
/// listening (`TalkToHouseIntent`).
struct TalkToHouseControl: ControlWidget {
    static let kind = "com.example.sherwanimanor.talk"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: TalkToHouseIntent()) {
                Label("Talk to the House", systemImage: "mic.fill")
            }
        }
        .displayName("Talk to the House")
        .description("Opens Sherwani Manor listening.")
    }
}
