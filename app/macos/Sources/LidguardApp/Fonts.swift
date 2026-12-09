import AppKit
import LidguardKit
import SwiftUI

/// The bundled faces, with the system font standing in if a face did not load (a damaged bundle, a fixture run from
/// the build folder), so text never disappears.
enum Fonts {
    static func available(_ face: String) -> Bool { NSFont(name: face, size: 12) != nil }

    /// Headings: Plex Sans SemiBold, or the system font at semibold.
    static func heading(_ size: CGFloat) -> Font {
        available(Typeface.headingFace) ? .custom(Typeface.headingFace, fixedSize: size) : .system(size: size, weight: .semibold)
    }

    /// Readings, times and numerals: Plex Mono, or the system's monospaced digits.
    static func mono(_ size: CGFloat, medium: Bool = false) -> Font {
        let face = medium ? Typeface.monoMediumFace : Typeface.monoFace
        return available(face) ? .custom(face, fixedSize: size) : .system(size: size, weight: medium ? .medium : .regular).monospacedDigit()
    }

    static func nsMono(_ size: CGFloat) -> NSFont {
        NSFont(name: Typeface.monoFace, size: size) ?? .monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }
}
