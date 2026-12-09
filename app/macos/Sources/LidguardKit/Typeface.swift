import Foundation

/// The type carried over from the landing page: IBM Plex Sans for headings and IBM Plex Mono for readings, times and
/// numerals. Body text and controls stay in the system font, so Bold Text and the text-size setting keep working.
/// The faces ship in the bundle's Resources/Fonts (ATSApplicationFontsPath) under the SIL Open Font License.
public enum Typeface {
    /// The PostScript names of the bundled faces, as CoreText reports them.
    public static let headingFace = "IBMPlexSans-SemiBold"
    public static let monoFace = "IBMPlexMono-Regular"
    public static let monoMediumFace = "IBMPlexMono-Medium"
    public static let faces = [headingFace, monoFace, monoMediumFace]
    /// The files in Resources/Fonts, one per face, and the licence beside them.
    public static let files = faces.map { "\($0).ttf" }
    public static let licence = "OFL.txt"
}

/// The palette carried over from the landing page, as named colours in the asset catalogue.
public enum Palette {
    /// The night ground of the header tile, first run's hero and the notification attachments.
    public static let night = "night"
    /// The guard's colour: on, the switch, links (the "normal" band's colour too).
    public static let accent = "accent"
    /// The thermal scale, cool to hot, as the landing page draws it: mint up to the warm mark, amber at it, coral at
    /// the switch-off mark.
    public static let thermal = ["thermal-cool", "thermal-mint", "thermal-warm", "thermal-hot"]
}
