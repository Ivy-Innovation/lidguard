import AppKit
import LidguardKit
import SwiftUI

/// The glyphs and the app icon as AppKit images, drawn from LidguardKit's vector geometry. Menu-bar images are
/// template images: the system draws them black or white and highlights them when the menu is open.
enum Images {
    private static var cache: [String: NSImage] = [:]

    /// A glyph at `points` square, as a template image.
    static func glyph(_ spec: GlyphSpec, points: CGFloat = 18) -> NSImage {
        let key = "g-\(spec.kind.rawValue)-\(spec.fill)-\(spec.opacity)-\(spec.frame)-\(points)"
        if let hit = cache[key] { return hit }
        let image = NSImage(size: NSSize(width: points, height: points), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.scaleBy(x: rect.width / Glyph.canvas, y: rect.height / Glyph.canvas)
            Glyph.draw(spec, in: ctx, color: NSColor.black.cgColor)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = nil
        cache[key] = image
        return image
    }

    /// The status item: the glyph, and in the timed state the time left beside it in SF Pro 13 pt with monospaced
    /// digits. One template image, so the system tints both.
    static func statusItem(_ spec: GlyphSpec, text: String?) -> NSImage {
        let key = "s-\(spec.kind.rawValue)-\(spec.fill)-\(spec.opacity)-\(spec.frame)-\(text ?? "")"
        if let hit = cache[key] { return hit }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let textSize = text.map { ($0 as NSString).size(withAttributes: attrs) } ?? .zero
        let gap: CGFloat = text == nil ? 0 : 4
        let size = NSSize(width: 18 + gap + ceil(textSize.width), height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            Glyph.draw(spec, in: ctx, color: NSColor.black.cgColor)
            ctx.restoreGState()
            if let text {
                (text as NSString).draw(at: NSPoint(x: 18 + gap, y: (18 - textSize.height) / 2), withAttributes: attrs)
            }
            return true
        }
        image.isTemplate = true
        cache[key] = image
        return image
    }

    /// A shared sprite at a whole number of points per pixel, in a palette. Drawn at the screen's own scale, so on a
    /// Retina display each sprite pixel is a square of whole device pixels.
    static func sprite(_ name: String, scale: Int, palette: [Character: CGColor], paletteName: String) -> NSImage {
        let key = "p-\(name)-\(scale)-\(paletteName)"
        if let hit = cache[key] { return hit }
        let sprite = PixelSprite.named(name)
        let image = NSImage(size: NSSize(width: sprite.width * scale, height: sprite.height * scale), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            sprite.draw(in: ctx, scale: CGFloat(scale), colours: palette)
            return true
        }
        cache[key] = image
        return image
    }

    /// The app icon (or a Dock tile variant) at `pixels`.
    static func appIcon(_ options: AppIconDrawing.Options = AppIconDrawing.Options(), pixels: Int = 256) -> NSImage {
        let key = "i-\(options)-\(pixels)"
        if let hit = cache[key] { return hit }
        let size = NSSize(width: pixels, height: pixels)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            AppIconDrawing.draw(in: ctx, size: rect.width, options: options)
            return true
        }
        cache[key] = image
        if cache.count > 400 { cache.removeAll() }
        return image
    }
}

/// The Dock tile, drawn by the app when Show in Dock is on (never the system's red badge).
@MainActor
enum DockTileView {
    private static var last: DockTile?

    static func update(_ tile: DockTile) {
        guard NSApp.activationPolicy() == .regular, tile != last else { return }
        last = tile
        let view = NSImageView(image: Images.appIcon(AppIconDrawing.dockOptions(for: tile), pixels: 256))
        view.imageScaling = .scaleProportionallyUpOrDown
        NSApp.dockTile.contentView = view
        NSApp.dockTile.display()
    }

    static func reset() { last = nil }
}

/// The safety bands' named colours from the asset catalogue (Any, Dark and High Contrast appearances).
extension Band {
    var colour: Color { Color(colourName, bundle: .main) }
}

/// The band's shape, so the scale reads without colour: a filled circle, a filled triangle, a filled diamond, a dashed
/// ring. Hidden from VoiceOver, since the word carries it.
struct BandMark: View {
    let band: Band
    var body: some View {
        Group {
            switch band {
            case .normal: Circle().fill(band.colour).frame(width: 7, height: 7)
            case .warm: TriangleShape().fill(band.colour).frame(width: 8, height: 7)
            case .hot: DiamondShape().fill(band.colour).frame(width: 8, height: 8)
            case .unread: Circle().strokeBorder(band.colour, style: StrokeStyle(lineWidth: 1.2, dash: [1.8, 1.4])).frame(width: 8, height: 8)
            }
        }
        .frame(width: 10, height: 10)
        .accessibilityHidden(true)
    }
}

struct TriangleShape: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.midX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

struct DiamondShape: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.midX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.midY))
            p.closeSubpath()
        }
    }
}

/// A shared sprite as a SwiftUI image: whole points per pixel, the outline dark on light surfaces and light on dark.
struct PixelImage: View {
    let name: String
    var scale = 1
    /// Night: the colours of the landing page's night ground, whatever the appearance.
    var night = false
    var grey = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let (palette, key): ([Character: CGColor], String) = grey ? (PixelPalette.grey, "grey")
            : night ? (PixelPalette.night, "night") : scheme == .dark ? (PixelPalette.dark, "dark") : (PixelPalette.light, "light")
        Image(nsImage: Images.sprite(name, scale: scale, palette: palette, paletteName: key))
            .interpolation(.none)
            .accessibilityHidden(true)
    }
}

extension ReadingIcon {
    /// The reading's pixel icon (art/sprites.txt).
    var sprite: String {
        switch self {
        case .thermal: return "row-thermal"
        case .temperature: return "row-temperature"
        case .charge: return "row-charge"
        case .power: return "row-power"
        case .lid: return "row-lid"
        case .rise: return "row-rise"
        }
    }

    var symbol: String {
        switch self {
        case .thermal: return "gauge.with.dots.needle.33percent"
        case .temperature: return "thermometer.medium"
        case .charge: return "battery.75percent"
        case .power: return "powerplug"
        case .lid: return "laptopcomputer"
        case .rise: return "chart.line.uptrend.xyaxis"
        }
    }
}

/// Copy with `code` in backticks, shown as monospaced text.
func copyText(_ s: String) -> Text {
    if let a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
        return Text(a)
    }
    return Text(s)
}
