import Foundation
import Testing
@testable import Hearthside

/// Push notifications: what arrives with one, where a tap leads, and what the phone tells Home Assistant.
@Suite("Notifications")
struct PushTests {
    // MARK: What arrives

    @Test func readsWhatHomeAssistantSends() {
        let payload = PushPayload(userInfo: [
            "aps": ["alert": ["title": "Front door"], "category": "doorbell"],
            "kind": "doorbell", "link": "camera", "image": "camera.front_doorbell",
        ])
        #expect(payload == PushPayload(kind: .doorbell, link: .frontCamera, image: "camera.front_doorbell"))
    }

    @Test func leavesOutWhatItDoesNotKnow() {
        // A kind or link added in Home Assistant before the app knows it must not break a tap.
        let payload = PushPayload(userInfo: ["kind": "sprinklers", "link": "garden", "image": 7])
        #expect(payload == PushPayload())
        #expect(PushPayload(userInfo: [:]) == PushPayload())
    }

    @Test func aDemoNotificationCarriesWhatARealOneWould() {
        for kind in PushKind.allCases {
            let payload = PushPayload(kind: kind, link: .shades, image: "camera.x")
            #expect(PushPayload(userInfo: payload.userInfo) == payload)
        }
        #expect(PushPayload().userInfo.isEmpty)
    }

    // MARK: Where a tap leads

    private let tap = "com.apple.UNNotificationDefaultActionIdentifier"

    @Test func aTapFollowsTheLinkSent() {
        #expect(PushPayload(kind: .doorbell, link: .shades).destination(action: tap) == .shades)
        #expect(PushPayload(link: .frontDoor).destination(action: tap) == .frontDoor)
    }

    @Test func withoutALinkATapGoesByTheKind() {
        #expect(PushPayload(kind: .doorbell).destination(action: tap) == .frontCamera)
        #expect(PushPayload(kind: .door).destination(action: tap) == .frontDoor)
        #expect(PushPayload(kind: .guest).destination(action: tap) == .frontDoor)
        #expect(PushPayload(kind: .lock).destination(action: tap) == .frontDoor)
        #expect(PushPayload(kind: .pets).destination(action: tap) == .home)
        // The alarm is at the top of Security; the reminder opens the arm sheet.
        #expect(PushPayload(kind: .alarm).destination(action: tap) == .frontDoor)
        #expect(PushPayload(kind: .water).destination(action: tap) == .frontDoor)
        #expect(PushPayload(kind: .arm).destination(action: tap) == .armHome)
        #expect(PushPayload(kind: .arm, link: .armAway).destination(action: tap) == .armAway)
    }

    @Test func withNothingToGoByATapOpensHome() {
        #expect(PushPayload().destination(action: tap) == .home)
    }

    @Test func theButtonsLeadToTheCameraAndToFaceID() {
        let ring = PushPayload(kind: .doorbell, link: .frontCamera)
        #expect(ring.destination(action: "view-live") == .frontCamera)
        #expect(ring.destination(action: "unlock") == .unlockFrontDoor)
    }

    @Test func onlyTheUnlockButtonLeadsToFaceID() {
        // A notification cannot bring up the Face ID prompt by naming the unlock link: a plain tap
        // on it opens the front door's screen and asks for nothing.
        let sneaky = PushPayload(userInfo: ["kind": "doorbell", "link": "unlock"])
        #expect(sneaky.link == .unlockFrontDoor)
        #expect(sneaky.destination(action: tap) == .frontDoor)
        #expect(sneaky.destination(action: "view-live") == .frontCamera)
        #expect(sneaky.destination(action: "something-else") == .frontDoor)
        for kind in PushKind.allCases {
            #expect(kind.link != .unlockFrontDoor)
        }
    }

    @Test func theAlarmsButtonsOpenTheApp() {
        let alarm = PushPayload(kind: .alarm, link: .frontDoor)
        #expect(alarm.destination(action: "alarm-off") == .alarmOff)
        let reminder = PushPayload(kind: .arm, link: .armHome)
        #expect(reminder.destination(action: "arm-home") == .armHome)
        #expect(reminder.destination(action: "arm-away") == .armAway)
        #expect(PushKind.alarm.actions == [.alarmOff])
        #expect(PushKind.arm.actions == [.armHome, .armAway])
        #expect(PushKind.doorbell.actions == [.viewLive, .unlock])
        #expect(PushKind.water.actions.isEmpty)
        // Arming and turning off are only told: no button, and a tap opens Security and asks for nothing.
        #expect(PushKind.armed.actions.isEmpty && PushKind.armed.link == .frontDoor && !PushKind.armed.isTimeSensitive)
        #expect(PushPayload(kind: .armed).destination(action: tap) == .frontDoor)
    }

    @Test func onlyTheTurnOffButtonLeadsToTurningTheAlarmOff() {
        // A notification cannot turn the alarm off, or cancel arming, by naming that link: a plain
        // tap opens Security and asks for nothing.
        let sneaky = PushPayload(userInfo: ["kind": "alarm", "link": "alarm-off"])
        #expect(sneaky.link == .alarmOff)
        #expect(sneaky.destination(action: tap) == .frontDoor)
        #expect(sneaky.destination(action: "something-else") == .frontDoor)
        for kind in PushKind.allCases {
            #expect(!kind.link.needsKey)
        }
        // The buttons that lead to Face ID are offered on an unlocked phone only.
        #expect(PushAction.unlock.needsUnlockedPhone && PushAction.alarmOff.needsUnlockedPhone)
        #expect(!PushAction.armHome.needsUnlockedPhone && !PushAction.armAway.needsUnlockedPhone && !PushAction.viewLive.needsUnlockedPhone)
    }

    @MainActor @Test func everyKindWithButtonsHasItsCategory() {
        let categories = PushService.categories
        #expect(Set(categories.map(\.identifier)) == ["doorbell", "alarm", "arm"])
        for category in categories {
            let kind = PushKind(rawValue: category.identifier)
            #expect(category.actions.map(\.identifier) == kind?.actions.map(\.rawValue))
            for action in category.actions {
                // Every button opens the app: none acts on the house from the notification.
                #expect(action.options.contains(.foreground))
                let leadsToFaceID = ["unlock", "alarm-off"].contains(action.identifier)
                #expect(action.options.contains(.authenticationRequired) == leadsToFaceID)
            }
        }
    }

    @Test func whatIsWrongNowComesThroughAFocus() {
        #expect(PushKind.allCases.filter(\.isTimeSensitive) == [.doorbell, .alarm, .water])
    }

    @Test func everyKindHasWordsAndADemo() {
        for kind in PushKind.allCases {
            #expect(!kind.title.isEmpty && !kind.detail.isEmpty && !kind.systemImage.isEmpty)
            #expect(!kind.demo.title.isEmpty && !kind.demo.message.isEmpty)
        }
        // The names Home Assistant's automations use; changing one here would silently drop its notifications' buttons.
        #expect(PushKind.allCases.map(\.rawValue) == ["doorbell", "unlocked", "door", "guest", "lock", "alarm", "armed", "water", "arm", "pets"])
        #expect(PushAction.viewLive.rawValue == "view-live" && PushAction.unlock.rawValue == "unlock")
        #expect(PushAction.alarmOff.rawValue == "alarm-off" && PushAction.armHome.rawValue == "arm-home" && PushAction.armAway.rawValue == "arm-away")
    }

    // MARK: Which of Apple's push services

    private func profile(_ environment: String?) -> Data {
        let entry = environment.map { "<key>aps-environment</key>\n\t\t<string>\($0)</string>" } ?? ""
        let text = """
        \u{30}\u{82}binary<?xml version="1.0"?><plist><dict><key>Entitlements</key><dict>
        <key>application-identifier</key><string>"".com.example.hearthside</string>
        \(entry)
        <key>get-task-allow</key><true/></dict></dict></plist>binary\u{FF}
        """
        return text.data(using: .isoLatin1)!
    }

    @Test func aBuildFromXcodeUsesTheSandbox() {
        #expect(PushEnvironment.detect(profile: profile("development"), isSimulator: false) == .sandbox)
    }

    @Test func aTestFlightBuildUsesProduction() {
        // TestFlight and App Store builds carry no profile.
        #expect(PushEnvironment.detect(profile: nil, isSimulator: false) == .production)
        // An ad hoc build carries one that says production.
        #expect(PushEnvironment.detect(profile: profile("production"), isSimulator: false) == .production)
        #expect(PushEnvironment.detect(profile: profile(nil), isSimulator: false) == .production)
        #expect(PushEnvironment.detect(profile: Data(), isSimulator: false) == .production)
    }

    @Test func theSimulatorUsesTheSandbox() {
        #expect(PushEnvironment.detect(profile: nil, isSimulator: true) == .sandbox)
        #expect(PushEnvironment.detect(profile: profile("production"), isSimulator: true) == .sandbox)
    }

    // MARK: The phone's choices

    @Test func everyKindIsOnUntilTurnedOff() {
        var muted = MutedPushKinds()
        #expect(PushKind.allCases.allSatisfy(muted.isOn))
        #expect(muted.stored.isEmpty)
        muted.set(.pets, on: false)
        muted.set(.doorbell, on: false)
        #expect(!muted.isOn(.pets) && !muted.isOn(.doorbell) && muted.isOn(.door))
        // Always in the same order, whatever order they were turned off in.
        #expect(muted.stored == ["doorbell", "pets"])
        muted.set(.doorbell, on: true)
        #expect(muted.stored == ["pets"])
    }

    @Test func theChoicesSurviveBeingStored() {
        let muted = MutedPushKinds([.guest, .lock])
        #expect(MutedPushKinds(stored: muted.stored) == muted)
        // A kind from a newer or older build is dropped.
        #expect(MutedPushKinds(stored: ["pets", "sprinklers"]) == MutedPushKinds([.pets]))
    }

    @Test func aDeviceTokenIsSentAsLowerCaseHex() {
        #expect(Data([0x00, 0x0f, 0xa1, 0xff]).pushTokenHex == "000fa1ff")
        #expect(Data().pushTokenHex.isEmpty)
    }

    // MARK: Home Assistant's answers

    @MainActor @Test func homeAssistantsRefusalsAreSaidInWords() {
        #expect(PushService.problem("Validation error: This Home Assistant user is not one of the people in hearthside_push.yaml: say whose phone it is") == .needsOwner)
        #expect(PushService.problem("Action hearthside_push.register not found") == .failed("Home Assistant's push integration is not set up."))
        #expect(PushService.problem("Push is not set up: hearthside_push.yaml could not be read") == .failed("Push is not set up: hearthside_push.yaml could not be read"))
    }
}
