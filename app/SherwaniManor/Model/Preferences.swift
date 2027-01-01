/// Keys for the choices the app remembers on this device (stored in UserDefaults through @AppStorage).
enum Preference {
    /// Whether the floor plan marks where each presence sensor is mounted and the way it faces. Off by default.
    static let showPresenceSensors = "showPresenceSensors"
    static let parlorFurniture = "parlorFurniture"
    static let parlorPendants = "parlorPendants"
    /// Whether the app shows made-up demo data instead of the house. Off by default; switched in Settings.
    static let demoMode = "demoMode"
    /// The alerts marked as read (alert id → its severity then), so Home leaves them out. Not used in demo mode.
    static let readAlerts = "readAlerts"
    /// The kinds of notification turned off on this phone (see `MutedPushKinds`). None by default.
    static let mutedPushKinds = "mutedPushKinds"
    /// Whose phone this is, by the person's key, chosen in Settings when Home Assistant cannot tell
    /// from the signed-in user. Not set by default.
    static let pushOwner = "pushOwner"
    /// Whether voice replies are spoken: a `VoiceSpeaking` raw value. Auto by default.
    static let voiceSpeaking = "voiceSpeaking"
    /// The Assist pipeline voice uses, by id. Not set: the one Home Assistant prefers.
    static let voicePipeline = "voicePipeline"
    /// The language model behind the chosen pipeline, which Siri's "Ask Sherwani Manor" passes on
    /// what the house doesn't understand (see `VoiceFallback`). Not set: Siri asks the house only.
    static let voiceFallbackAgent = "voiceFallbackAgent"
    /// The shopping list's to-do entity in Home Assistant. Not set: `todo.shopping`. Launching with
    /// "-shoppingList todo.shopping_test" uses the test list instead.
    static let shoppingList = "shoppingList"
    /// When this phone's shop started (seconds since 1970), while one is under way.
    static let shoppingStartedAt = "shoppingStartedAt"
    /// When this phone last showed the shopping list, which decides what is marked New.
    static let shoppingSeenAt = "shoppingSeenAt"
    /// The key of the person who last used the shopping list on this phone, for "added by" with no signal.
    static let shoppingMe = "shoppingMe"
    /// What this phone remembers of the heating and cooling (a `ClimateMemory`, as JSON), so switching
    /// between Heat and Cool puts each room's own temperature back. Not used in demo mode.
    static let climateMemory = "climateMemory"
}
