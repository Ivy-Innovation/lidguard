import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// The colour app icon and its Dock tiles, drawn on macOS's 1024 x 1024 grid: the guard mascot (art/sprites.txt) on a
/// night rounded square with the landing page's thermal rule under it. The mascot is drawn at a whole number of pixels
/// per sprite pixel at every size, and the 16 and 32 px icons are the small mascot placed by hand, so no pixel of the
/// art ever lands between two.
public enum AppIconDrawing {
    public enum Appearance: Sendable { case standard, dark, grey }

    public enum Plate: Equatable, Sendable {
        case none
        case time(String)
        case trip
        case unhealthy
    }

    public struct Options: Equatable, Sendable {
        public var appearance: Appearance = .standard
        /// A mint glow behind the guard (0 to 1): the Dock tile while lidguard is on.
        public var glow: Double = 0
        /// The 16 and 32 px drawing: the small mascot on whole pixels, flat colours, no shadow.
        public var hinted = false
        public var plate: Plate = .none
        public init(appearance: Appearance = .standard, glow: Double = 0, hinted: Bool = false, plate: Plate = .none) {
            self.appearance = appearance
            self.glow = glow
            self.hinted = hinted
            self.plate = plate
        }
    }

    public struct RGB: Equatable, Sendable {
        public var r, g, b: Double
        public init(hex: UInt32) {
            r = Double((hex >> 16) & 0xFF) / 255
            g = Double((hex >> 8) & 0xFF) / 255
            b = Double(hex & 0xFF) / 255
        }
        func cg(_ alpha: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: alpha) }
    }

    struct Palette {
        var top, bottom: RGB
        var stars: Double
    }

    static func palette(_ a: Appearance) -> Palette {
        switch a {
        case .standard: return Palette(top: RGB(hex: 0x1A2050), bottom: RGB(hex: 0x0B0F22), stars: 0.8)
        case .dark: return Palette(top: RGB(hex: 0x121638), bottom: RGB(hex: 0x05070F), stars: 0.6)
        case .grey: return Palette(top: RGB(hex: 0x3A3F47), bottom: RGB(hex: 0x22262C), stars: 0.25)
        }
    }

    /// The thermal scale, cool to hot, with where each colour sits along the rule.
    static let thermal: [(RGB, CGFloat)] = [(RGB(hex: 0x3FC9B2), 0), (RGB(hex: 0x52E3B4), 0.52), (RGB(hex: 0xF5B748), 0.733),
                                            (RGB(hex: 0xFF6B57), 0.833), (RGB(hex: 0xE0443A), 1)]

    /// The sprite colours for an appearance: the grey tile draws the guard in greys.
    static func spriteColours(_ a: Appearance) -> [Character: CGColor] {
        guard a == .grey else { return PixelPalette.night }
        var out = PixelPalette.night
        for (letter, grey) in [("g", 0.62), ("G", 0.45), ("w", 0.85), ("e", 0.95), ("c", 0.62)] as [(Character, Double)] {
            out[letter] = CGColor(gray: grey, alpha: 1)
        }
        out["k"] = CGColor(gray: 0.1, alpha: 1)
        return out
    }

    /// The Dock tile for a state: a mint glow while on, the time left on a plate, a coral plate after a switch-off by
    /// the guard, and the grey tile when the guard is not answering.
    public static func dockOptions(for tile: DockTile) -> Options {
        switch tile {
        case .off: return Options()
        case .on: return Options(glow: 0.55)
        case .timed(let text): return Options(glow: 0.55, plate: .time(text))
        case .tripped: return Options(plate: .trip)
        case .unhealthy: return Options(appearance: .grey, plate: .unhealthy)
        }
    }

    /// Pixels per sprite pixel for the mascot at an icon size: half the icon's width, in whole pixels.
    public static func mascotScale(_ size: Int) -> Int { max(1, size / 32) }

    /// Where the mascot's top left lands, in whole pixels from the top left of the icon.
    public static func mascotOrigin(_ size: Int) -> (x: Int, y: Int) {
        let m = mascotScale(size)
        return ((size - 16 * m) / 2, Int((Double(size) * 0.2).rounded()))
    }

    /// Draws the icon into `ctx` filling a square of `size` points with its origin at the bottom left (the usual
    /// CoreGraphics bitmap orientation).
    public static func draw(in ctx: CGContext, size: CGFloat, options: Options = Options()) {
        if options.hinted {
            drawHinted(in: ctx, size: Int(size.rounded()), options: options)
            return
        }
        let p = palette(options.appearance)
        let px = Int(size.rounded())
        ctx.saveGState()
        // y running down, in pixels
        ctx.translateBy(x: 0, y: size)
        ctx.scaleBy(x: 1, y: -1)
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let unit = size / 1024

        // the body on macOS's grid, with the system's soft shadow
        let body = CGRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
        let bodyPath = CGPath(roundedRect: body, cornerWidth: 185 * unit, cornerHeight: 185 * unit, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 10 * unit), blur: 28 * unit, color: CGColor(gray: 0, alpha: 0.28))
        ctx.addPath(bodyPath)
        ctx.setFillColor(p.bottom.cg())
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.clip()
        let g = CGGradient(colorsSpace: rgb, colors: [p.top.cg(), p.bottom.cg()] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: body.minY), end: CGPoint(x: 0, y: body.maxY), options: [])

        // a few stars, each a whole number of pixels
        let star = max(1, px / 128)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.953, blue: 0.769, alpha: p.stars))
        for (sx, sy) in [(190, 180), (790, 150), (850, 330), (160, 430), (700, 240), (300, 290)] as [(Double, Double)] {
            ctx.fill(CGRect(x: (sx * unit).rounded(), y: (sy * unit).rounded(), width: CGFloat(star), height: CGFloat(star)))
        }

        // the glow while on
        let m = mascotScale(px)
        let o = mascotOrigin(px)
        if options.glow > 0 {
            let centre = CGPoint(x: CGFloat(o.x + 8 * m), y: CGFloat(o.y) + 7.5 * CGFloat(m))
            let glow = CGGradient(colorsSpace: rgb, colors: [RGB(hex: 0x52E3B4).cg(0.5 * options.glow), RGB(hex: 0x52E3B4).cg(0)] as CFArray,
                                  locations: [0, 1])!
            ctx.drawRadialGradient(glow, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: 15 * CGFloat(m), options: [])
        }

        // the thermal rule under the guard
        let ruleY = (Double(px) * 0.765).rounded()
        let ruleH = max(1, (Double(px) * 0.022).rounded())
        let ruleW = (Double(px) * 0.46).rounded()
        let ruleX = ((Double(px) - ruleW) / 2).rounded()
        let rule = CGRect(x: ruleX, y: ruleY, width: ruleW, height: ruleH)
        let colours = thermal.map { options.appearance == .grey ? CGColor(gray: 0.55, alpha: 1) : $0.0.cg() }
        let scale = CGGradient(colorsSpace: rgb, colors: colours as CFArray, locations: thermal.map(\.1))!
        ctx.saveGState()
        ctx.clip(to: rule)
        ctx.drawLinearGradient(scale, start: CGPoint(x: rule.minX, y: 0), end: CGPoint(x: rule.maxX, y: 0), options: [])
        ctx.restoreGState()
        ctx.restoreGState()

        // the edge
        ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 0.5 * unit, dy: 0.5 * unit), cornerWidth: 184.5 * unit, cornerHeight: 184.5 * unit, transform: nil))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.10))
        ctx.setLineWidth(3 * unit)
        ctx.strokePath()

        // the guard, on whole pixels
        PixelSprite.named("mascot").draw(in: ctx, origin: CGPoint(x: o.x, y: o.y), scale: CGFloat(m),
                                          colours: spriteColours(options.appearance))
        ctx.restoreGState()

        // the plates are drawn on the 1024 grid, y down
        ctx.saveGState()
        ctx.translateBy(x: 0, y: size)
        ctx.scaleBy(x: size / 1024, y: -size / 1024)
        drawPlate(options.plate, in: ctx)
        ctx.restoreGState()
    }

    /// The 16 and 32 px icons: the small mascot placed by hand on a flat night tile, the thermal rule as three flat
    /// runs, everything on whole pixels (32 is 16 doubled).
    static func drawHinted(in ctx: CGContext, size: Int, options: Options) {
        let k = max(1, size / 16)
        let p = palette(options.appearance)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(size))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldAntialias(true)
        let inset = CGFloat(k)
        let tile = CGRect(x: inset, y: inset, width: CGFloat(size) - 2 * inset, height: CGFloat(size) - 2 * inset)
        ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 3 * CGFloat(k), cornerHeight: 3 * CGFloat(k), transform: nil))
        ctx.setFillColor(p.bottom.cg())
        ctx.fillPath()
        PixelSprite.named("mascot-small").draw(in: ctx, origin: CGPoint(x: 2 * k, y: 2 * k), scale: CGFloat(k),
                                                colours: spriteColours(options.appearance))
        ctx.setShouldAntialias(false)
        let runs: [(Int, Int, RGB)] = [(2, 7, RGB(hex: 0x52E3B4)), (9, 3, RGB(hex: 0xF5B748)), (12, 2, RGB(hex: 0xFF6B57))]
        for (x, w, c) in runs {
            ctx.setFillColor(options.appearance == .grey ? CGColor(gray: 0.55, alpha: 1) : c.cg())
            ctx.fill(CGRect(x: x * k, y: 13 * k, width: w * k, height: k))
        }
        ctx.restoreGState()
    }

    static func drawPlate(_ plate: Plate, in ctx: CGContext) {
        let white = CGColor(gray: 1, alpha: 1)
        switch plate {
        case .none:
            return
        case .time(let text):
            ctx.addPath(CGPath(roundedRect: CGRect(x: 420, y: 700, width: 560, height: 270), cornerWidth: 135, cornerHeight: 135, transform: nil))
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.74))
            ctx.fillPath()
            drawCentredText(text, centreX: 700, baseline: 892, size: 190, in: ctx)
        case .trip, .unhealthy:
            let disc = CGRect(x: 806 - 132, y: 806 - 132, width: 264, height: 264)
            ctx.setFillColor(plate == .trip ? RGB(hex: 0xD93F33).cg() : RGB(hex: 0x8E8E93).cg())
            ctx.fillEllipse(in: disc)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
            ctx.setLineWidth(14)
            ctx.strokeEllipse(in: disc)
            ctx.setFillColor(white)
            ctx.setStrokeColor(white)
            if plate == .trip {
                ctx.addPath(CGPath(roundedRect: CGRect(x: 790, y: 712, width: 32, height: 112), cornerWidth: 16, cornerHeight: 16, transform: nil))
                ctx.fillPath()
                ctx.fillEllipse(in: CGRect(x: 806 - 19, y: 870 - 19, width: 38, height: 38))
            } else {
                ctx.setLineWidth(30)
                ctx.setLineCap(.round)
                ctx.move(to: CGPoint(x: 744, y: 744))
                ctx.addLine(to: CGPoint(x: 868, y: 868))
                ctx.strokePath()
            }
        }
    }

    static func drawCentredText(_ text: String, centreX: CGFloat, baseline: CGFloat, size: CGFloat, in ctx: CGContext) {
        let base = CTFontCreateUIFontForLanguage(.system, size, nil)!
        // semibold with monospaced digits
        let traits: [CFString: Any] = [kCTFontWeightTrait: 0.3]
        let attrs: [CFString: Any] = [kCTFontTraitsAttribute: traits,
                                      kCTFontFeatureSettingsAttribute: [[kCTFontFeatureTypeIdentifierKey: 6, kCTFontFeatureSelectorIdentifierKey: 0]]]
        let desc = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), attrs as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(desc, size, nil)
        let str = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ])
        let line = CTLineCreateWithAttributedString(str)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        ctx.saveGState()
        ctx.translateBy(x: centreX - CGFloat(width) / 2, y: baseline)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// A PNG of the icon at `pixels` x `pixels`.
    public static func png(pixels: Int, options: Options = Options()) -> Data? {
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        draw(in: ctx, size: CGFloat(pixels), options: options)
        guard let image = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}

/// What the Dock tile shows, from the fold (only drawn when the person turned Show in Dock on).
public enum DockTile: Equatable, Sendable {
    case off
    case on
    case timed(String)
    case tripped
    case unhealthy
}
