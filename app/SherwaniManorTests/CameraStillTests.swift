import Foundation
import Testing
import UIKit
@testable import SherwaniManor

/// The stills on the Security screen's camera tiles: shown only while they are under an hour old.
@Suite("Camera stills")
struct CameraStillTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aStillFromTheLastHourIsShown() {
        #expect(CameraStill.isRecent(now, now: now))
        #expect(CameraStill.isRecent(now.addingTimeInterval(-59 * 60), now: now))
    }

    @Test func anOlderStillIsNot() {
        #expect(!CameraStill.isRecent(now.addingTimeInterval(-60 * 60), now: now))
        #expect(!CameraStill.isRecent(now.addingTimeInterval(-24 * 60 * 60), now: now))
    }

    /// The clock may have been set back since the still was taken; a small slip is fine, more is not.
    @Test func aStillFromTheFutureIsNotTrusted() {
        #expect(CameraStill.isRecent(now.addingTimeInterval(30), now: now))
        #expect(!CameraStill.isRecent(now.addingTimeInterval(10 * 60), now: now))
    }

    @Test func ageWording() {
        #expect(CameraStill.ageText(now.addingTimeInterval(-20), now: now) == "Just now")
        #expect(CameraStill.ageText(now.addingTimeInterval(-60), now: now) == "1 min ago")
        #expect(CameraStill.ageText(now.addingTimeInterval(-12 * 60 - 40), now: now) == "12 min ago")
        #expect(CameraStill.ageText(now.addingTimeInterval(-59 * 60), now: now) == "59 min ago")
    }

    /// A frame taken before the stream has drawn anything is black, and must not be kept as the photo.
    @MainActor @Test func aBlackFrameIsTooDarkToKeep() {
        func frame(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            }
        }
        #expect(HomeStore.averageBrightness(of: frame(.black)) < 0.02)
        #expect(HomeStore.averageBrightness(of: frame(.darkGray)) >= 0.02)   // a night picture still counts
    }
}
