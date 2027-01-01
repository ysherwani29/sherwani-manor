import SwiftUI

/// The app's colors, from the screen designs. The widgets share this file (see `project.yml`); the
/// rest of the look is in `Theme.swift`.
enum Palette {
    static let background = Color(hex: 0x17181A)
    static let text = Color(hex: 0xF2F3F5)
    static let secondary = Color(hex: 0xA4A7AD)
    /// Text on outlined buttons and chips.
    static let control = Color(hex: 0xC9CBD0)
    static let border = Color(hex: 0x3A3C40)
    /// The lines between rows, and the empty part of a bar.
    static let divider = Color(hex: 0x2C2E32)
    /// The border of something that is away or off.
    static let dimBorder = Color(hex: 0x5A5D63)
    static let placeholder = Color(hex: 0x8E9197)
    static let tile = Color(hex: 0x202226)
    static let warning = Color(hex: 0xF0B45A)
    static let warningBorder = Color(hex: 0xB8791F)
    static let good = Color(hex: 0x5FD08A)
    static let alarm = Color(hex: 0xFF7A70)
    static let alarmBorder = Color(hex: 0x7A3A36)
    /// A shade's fabric, and the faint weave drawn across it on the large window.
    static let fabric = Color(hex: 0x55585E)
    static let weave = Color(hex: 0x5F6268)
    /// Spotify's green, for the dot beside its name on the Music screen.
    static let spotify = Color(hex: 0x1ED760)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
