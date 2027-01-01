import CoreGraphics
import LocalAuthentication
import Testing
@testable import SherwaniManor

/// Which layout each window gets, for the iPhone Duo above all, and the words on the Unlock button.
@Suite("Layouts")
struct LayoutTests {
    @Test("Ordinary iPhones keep one column", arguments: [
        CGSize(width: 375, height: 667),  // iPhone SE
        CGSize(width: 402, height: 874),  // iPhone 17
        CGSize(width: 440, height: 956),  // iPhone 17 Pro Max
    ])
    func phones(size: CGSize) {
        #expect(ScreenLayout.of(size: size, hinge: .none) == .compact)
    }

    @Test func duoCoverIsShort() {
        #expect(ScreenLayout.of(size: CGSize(width: 466, height: 678), hinge: .closed) == .short)
    }

    @Test func duoOpenFlatHasTwoPanels() {
        #expect(ScreenLayout.of(size: CGSize(width: 951, height: 669), hinge: .fullyOpen) == .wide)
        // Half open held like a book is still wide.
        #expect(ScreenLayout.of(size: CGSize(width: 951, height: 669), hinge: .partiallyOpen) == .wide)
    }

    @Test func duoOnATableIsTable() {
        #expect(ScreenLayout.of(size: CGSize(width: 669, height: 951), hinge: .partiallyOpen) == .table)
        // Opened flat and turned upright, it is one column.
        #expect(ScreenLayout.of(size: CGSize(width: 669, height: 951), hinge: .fullyOpen) == .compact)
    }

    @Test("An iPad on its side has two panels", arguments: [
        CGSize(width: 1133, height: 744),   // iPad mini
        CGSize(width: 1210, height: 834),   // iPad Pro 11-inch
        CGSize(width: 1376, height: 1032),  // iPad Pro 13-inch
    ])
    func iPadsOnTheirSide(size: CGSize) {
        #expect(ScreenLayout.of(size: size, hinge: .none) == .wide)
    }

    // The 13-inch is wide enough for two panels even upright, but they would be long and thin.
    @Test("An iPad held upright has two columns under the house", arguments: [
        CGSize(width: 744, height: 1133),
        CGSize(width: 834, height: 1210),
        CGSize(width: 1032, height: 1376),
    ])
    func iPadsUpright(size: CGSize) {
        #expect(ScreenLayout.of(size: size, hinge: .none) == .tall)
    }

    @Test func iPadWindows() {
        // A narrow window is laid out as an iPhone, a middling one as an upright iPad.
        #expect(ScreenLayout.of(size: CGSize(width: 400, height: 1032), hinge: .none) == .compact)
        #expect(ScreenLayout.of(size: CGSize(width: 800, height: 700), hinge: .none) == .tall)
    }

    @Test func unlockSaysHowThePhoneChecks() {
        #expect(Biometry(.faceID).unlockTitle == "Unlock with Face ID")
        #expect(Biometry(.touchID).unlockTitle == "Unlock with Touch ID")
        #expect(Biometry(.touchID).systemImage == "touchid")
        #expect(Biometry(.none).unlockTitle == "Unlock with Passcode")
        #expect(Biometry(.touchID).failureMessage == "Touch ID did not confirm it was you.")
    }
}
