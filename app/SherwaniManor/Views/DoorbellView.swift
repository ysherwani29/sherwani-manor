import SwiftUI

/// Someone rang the doorbell: the front door camera, the door's state, and Talk, Unlock and Dismiss.
///
/// Shown over the front door camera's live view when the app opens at the camera just after a ring,
/// on a phone with a hinge (see `RootView`). Its layout follows the phone: on the iPhone Duo's cover
/// the camera sits above the words and buttons; open flat, the camera fills the panel left of the fold
/// and the buttons the panel right of it; half open on a table, the camera fills the top half and
/// larger buttons the bottom half, nearest the hand.
struct DoorbellView: View {
    @Environment(HomeStore.self) private var store
    @Environment(\.screenLayout) private var layout
    @Environment(\.hinge) private var hinge
    @Environment(\.dismiss) private var dismiss
    @State private var phase: CameraPhase = .connecting
    @State private var isMuted = true
    @State private var unlockFailed = false
    @State private var biometry = Biometry.current

    private static let camera = HouseConfig.cameras.first ?? ""
    private var cameraName: String { HouseConfig.cameraNames[Self.camera] ?? "Front Door" }

    var body: some View {
        Group {
            switch layout {
            case .table:
                FoldSplit(axis: .vertical) {
                    camera(bleeds: [.top, .horizontal])
                } second: {
                    controls(buttonHeight: 72).padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 28)
                }
            case .wide:
                FoldSplit {
                    camera(bleeds: [.vertical, .leading])
                } second: {
                    controls(buttonHeight: 72).padding(.horizontal, 20).padding(.vertical, 24)
                }
            case .compact, .short, .tall:
                VStack(spacing: 0) {
                    camera(bleeds: .horizontal)
                        .frame(height: 236)
                    controls(buttonHeight: 56).padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 20)
                }
            }
        }
        .background(Palette.background.ignoresSafeArea())
        .alert("Front door not unlocked", isPresented: $unlockFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(biometry.failureMessage)
        }
    }

    /// The live picture, running on to `bleeds` under the bars, with Live and Sound over it clear of them.
    private func camera(bleeds: Edge.Set) -> some View {
        CameraPicture(entityId: Self.camera, name: cameraName, isMuted: isMuted, fills: true, bleeds: bleeds,
                      phase: $phase, badgeInsets: EdgeInsets(top: 12, leading: 20, bottom: 0, trailing: 0))
            .overlay(alignment: .topTrailing) {
                Button {
                    isMuted.toggle()
                } label: {
                    Pill(title: isMuted ? "Sound Off" : "Sound On",
                         systemImage: isMuted ? "speaker.slash" : "speaker.wave.2", filled: true)
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                // The demo picture has no sound.
                .disabled(store.isDemo || phase != .live)
                .padding(.top, 6)
                .padding(.trailing, 20)
            }
    }

    /// Who rang and when, the door's state, then the buttons at the bottom.
    private func controls(buttonHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Someone's at the front door")
                    .font(.system(size: layout == .compact || layout == .short ? 22 : 26, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .accessibilityAddTraits(.isHeader)
                if let ring = store.date(HouseConfig.doorbell) {
                    Text("Doorbell rang at \(shortTime(ring))")
                        .font(.system(size: 15))
                        .foregroundStyle(Palette.secondary)
                }
            }
            FrontDoorPills()

            Spacer(minLength: 12)

            if hinge == .closed {
                Text("Unfold the phone for a bigger camera view")
                    .font(Typeface.footnote)
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity)
            }
            // Talking through the doorbell needs the camera's two-way audio, which the app does not
            // have yet; the button is here, greyed, where it will go.
            Button {} label: {
                Label("Hold to Talk", systemImage: "mic")
            }
            .buttonStyle(PrimaryButtonStyle(minHeight: buttonHeight))
            .disabled(true)
            .accessibilityHint("Talking through the doorbell is not set up yet")
            HStack(spacing: 12) {
                doorButton(height: buttonHeight)
                Button {
                    dismiss()
                } label: {
                    Label("Dismiss", systemImage: "xmark")
                }
                .buttonStyle(OutlineButtonStyle(minHeight: buttonHeight))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Unlock while the door is locked, which always asks for Face ID or Touch ID (or the passcode)
    /// first; Lock once it is unlocked.
    @ViewBuilder private func doorButton(height: CGFloat) -> some View {
        if store.isFrontDoorLocked {
            Button {
                Task { unlockFailed = !(await store.unlockFrontDoor()) }
            } label: {
                Label(biometry.unlockTitle, systemImage: biometry.systemImage)
            }
            .buttonStyle(OutlineButtonStyle(minHeight: height))
        } else {
            Button { store.lockFrontDoor() } label: {
                Label("Lock", systemImage: "lock")
            }
            .buttonStyle(OutlineButtonStyle(minHeight: height))
            // Locking with the door open would throw the bolt into thin air.
            .disabled(store.isFrontDoorOpen == true)
        }
    }
}

/// The front door's two pills: open or closed, and locked or unlocked.
struct FrontDoorPills: View {
    @Environment(HomeStore.self) private var store

    var body: some View {
        HStack(spacing: 8) {
            doorPill
            lockPill
        }
        .animation(.smooth, value: store.isFrontDoorOpen)
        .animation(.smooth, value: store.frontDoorLock)
    }

    private var doorPill: Pill {
        switch store.isFrontDoorOpen {
        case true?: Pill(title: "Open", dot: Palette.alarm)
        case false?: Pill(title: "Closed", dot: Palette.good)
        case nil: Pill(title: "Door sensor unavailable", dot: Palette.secondary)
        }
    }

    private var lockPill: Pill {
        let lock = store.frontDoorLock
        let tint: Color = switch lock {
        case .locked: Palette.good
        case .unlocked, .jammed: Palette.alarm
        default: Palette.secondary
        }
        return Pill(title: lock.title, systemImage: lock.systemImage, iconTint: tint)
    }
}

extension HomeStore {
    /// Whether the doorbell rang within the last two minutes, so opening the front camera means
    /// answering it.
    func doorbellJustRang(now: Date = Date()) -> Bool {
        guard let ring = date(HouseConfig.doorbell) else { return false }
        return now.timeIntervalSince(ring) < 120
    }
}
