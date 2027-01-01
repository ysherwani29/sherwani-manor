import SwiftUI

/// What a lock is doing, from its Home Assistant state.
enum LockState: Equatable {
    case locked, unlocked, locking, unlocking, jammed
    /// No reading, for example when the lock is offline.
    case unknown

    init(_ state: String?) {
        switch state {
        case "locked": self = .locked
        case "unlocked", "open", "opening": self = .unlocked
        case "locking": self = .locking
        case "unlocking": self = .unlocking
        case "jammed": self = .jammed
        default: self = .unknown
        }
    }

    var title: String {
        switch self {
        case .locked: "Locked"
        case .unlocked: "Unlocked"
        case .locking: "Locking…"
        case .unlocking: "Unlocking…"
        case .jammed: "Jammed"
        case .unknown: "Lock unavailable"
        }
    }

    var systemImage: String {
        switch self {
        case .locked, .locking: "lock.fill"
        case .unlocked, .unlocking: "lock.open.fill"
        case .jammed: "exclamationmark.lock.fill"
        case .unknown: "lock.slash.fill"
        }
    }

    var tint: Color {
        switch self {
        case .locked: .green
        case .unlocked, .jammed: .red
        case .locking, .unlocking: .orange
        case .unknown: .gray
        }
    }
}
