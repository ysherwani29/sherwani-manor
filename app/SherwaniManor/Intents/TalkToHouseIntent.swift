import AppIntents
import Foundation

/// Opens the app listening, as the microphone beside the tab bar does: from the Action button, a
/// Control Center or Lock Screen control ("Talk to the House"), Siri or Shortcuts.
///
/// Compiled into the app and the widget extension, which offers the control; it always runs in
/// the app. It only opens the voice panel: what you then say goes through Home Assistant, and
/// unlocking the front door or turning the alarm off still needs Face ID in the app.
struct TalkToHouseIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to the House"
    static let description = IntentDescription("Opens Sherwani Manor listening, to ask the house something or tell it what to do.")
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    func perform() async throws -> some IntentResult {
        await MainActor.run { VoiceRequests.request(.listen(.handsFree)) }
        return .result()
    }
}
