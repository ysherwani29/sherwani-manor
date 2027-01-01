import LocalAuthentication

/// How this phone confirms it is its owner before the front door unlocks: Face ID, or Touch ID on the
/// iPhone Duo. Only the words and the symbol come from here; the unlock itself always goes through
/// `LAContext` in `HomeStore.unlockFrontDoor()`.
enum Biometry: Equatable {
    case faceID, touchID, opticID
    /// No biometrics, so the passcode.
    case none

    init(_ type: LABiometryType) {
        switch type {
        case .faceID: self = .faceID
        case .touchID: self = .touchID
        case .opticID: self = .opticID
        default: self = .none
        }
    }

    /// This phone's. `biometryType` is only filled in once a policy has been checked.
    static var current: Biometry {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        return Biometry(context.biometryType)
    }

    /// "Face ID", or nil for the passcode.
    var name: String? {
        switch self {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        case .none: nil
        }
    }

    /// The front door's unlock button: "Unlock with Touch ID".
    var unlockTitle: String { name.map { "Unlock with \($0)" } ?? "Unlock with Passcode" }

    var systemImage: String {
        switch self {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        case .none: "lock.open"
        }
    }

    /// Why the door stayed locked.
    var failureMessage: String { "\(name ?? "The passcode") did not confirm it was you." }
}
