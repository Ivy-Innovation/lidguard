import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// The colour app icon and its Dock tiles, drawn on macOS's 1024 x 1024 grid (lidguard-design-language.md, "The colour
/// app icon" and "The Dock tile and its state"): an ivory shield on a slate rounded square, the seam lit green.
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
        /// Overrides the appearance's seam colour (RGB 0 to 1).
        public var seam: RGB?
        public var glow: Double?
        /// The 16 and 32 px drawing: no gradient, no glow, the seam 2 px high on whole pixels.
        public var hinted = false
        public var plate: Plate = .none
        public init(appearance: Appearance = .standard, seam: RGB? = nil, glow: Double? = nil, hinted: Bool = false, plate: Plate = .none) {
            self.appearance = appearance
            self.seam = seam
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
        var b0, b1, s0, s1, seam: RGB
        var glow: Double
    }

    static func palette(_ a: Appearance) -> Palette {
        switch a {
        case .standard:
            return Palette(b0: RGB(hex: 0x2B3644), b1: RGB(hex: 0x121820), s0: RGB(hex: 0xF3EEE4), s1: RGB(hex: 0xE6E0D4), seam: RGB(hex: 0x22C55E), glow: 0.35)
        case .dark:
            return Palette(b0: RGB(hex: 0x1B222B), b1: RGB(hex: 0x07090C), s0: RGB(hex: 0xE6E0D4), s1: RGB(hex: 0xD8D1C3), seam: RGB(hex: 0x4ADE80), glow: 0.35)
        case .grey:
            return Palette(b0: RGB(hex: 0x3A3F47), b1: RGB(hex: 0x22262C), s0: RGB(hex: 0x9EA3AA), s1: RGB(hex: 0x8E939A), seam: RGB(hex: 0xB9BDC3), glow: 0)
        }
    }

    /// The Dock tile for a state (the seam brightens while on, amber with a plate when tripped, grey when unhealthy).
    public static func dockOptions(for tile: DockTile) -> Options {
        switch tile {
        case .off: return Options()
        case .on: return Options(seam: RGB(hex: 0x3BE07A), glow: 0.6)
        case .timed(let text): return Options(seam: RGB(hex: 0x3BE07A), glow: 0.6, plate: .time(text))
        case .tripped: return Options(seam: RGB(hex: 0xF2A516), glow: 0.45, plate: .trip)
        case .unhealthy: return Options(appearance: .grey, plate: .unhealthy)
        }
    }

    /// Draws the icon into `ctx` filling a square of `size` points with its origin at the bottom left (the usual
    /// CoreGraphics bitmap orientation).
    public static func draw(in ctx: CGContext, size: CGFloat, options: Options = Options()) {
        let p = palette(options.appearance)
        let seamColour = options.seam ?? p.seam
        let glow = options.hinted ? 0 : (options.glow ?? p.glow)
        ctx.saveGState()
        // to the 1024 grid with y running down, as the mockup's SVG
        ctx.translateBy(x: 0, y: size)
        ctx.scaleBy(x: size / 1024, y: -size / 1024)
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

        // the body, with the system's soft shadow
        let body = CGRect(x: 100, y: 100, width: 824, height: 824)
        let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
        if !options.hinted {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -10 * size / 1024), blur: 28 * size / 1024, color: CGColor(gray: 0, alpha: 0.28))
            ctx.addPath(bodyPath)
            ctx.setFillColor(p.b1.cg())
            ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.clip()
        if options.hinted {
            ctx.setFillColor(p.b1.cg())
            ctx.fill(body)
        } else {
            let g = CGGradient(colorsSpace: rgb, colors: [p.b0.cg(), p.b1.cg()] as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])
        }
        ctx.restoreGState()
        if !options.hinted {
            ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 184.5, cornerHeight: 184.5, transform: nil))
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.10))
            ctx.setLineWidth(3)
            ctx.strokePath()
        }

        // the shield, 520 tall, its lower half 6% darker (the base under the lid)
        let s = 520.0 / 14.5
        var t = CGAffineTransform(translationX: 512 - 9 * s, y: 240 - 1.75 * s).scaledBy(x: s, y: s)
        let shield = Glyph.shieldPath().copy(using: &t)!
        ctx.saveGState()
        ctx.addPath(shield)
        ctx.clip()
        if options.hinted {
            ctx.setFillColor(p.s0.cg())
            ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        } else {
            ctx.setFillColor(p.s0.cg())
            ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 530))
            ctx.setFillColor(p.s1.cg())
            ctx.fill(CGRect(x: 0, y: 530, width: 1024, height: 494))
        }
        ctx.restoreGState()

        // the seam, lit from inside
        let seam: CGRect
        if options.hinted {
            let px = 1024 / size
            let height = 2 * px
            let width = (360 / px).rounded() * px
            let top = ((530 / px) - 1).rounded() * px
            seam = CGRect(x: ((1024 - width) / 2 / px).rounded() * px, y: top, width: width, height: height)
            ctx.setFillColor(seamColour.cg())
            ctx.fill(seam)
        } else {
            seam = CGRect(x: 362, y: 512, width: 300, height: 36)
            let seamPath = CGPath(roundedRect: seam, cornerWidth: 18, cornerHeight: 18, transform: nil)
            if glow > 0 {
                ctx.saveGState()
                ctx.setShadow(offset: .zero, blur: 48 * size / 1024, color: seamColour.cg(min(1, glow * 1.6)))
                ctx.addPath(seamPath)
                ctx.setFillColor(seamColour.cg())
                ctx.fillPath()
                ctx.restoreGState()
            }
            ctx.addPath(seamPath)
            ctx.setFillColor(seamColour.cg())
            ctx.fillPath()
        }

        drawPlate(options.plate, in: ctx)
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
            ctx.setFillColor(plate == .trip ? RGB(hex: 0xE39A12).cg() : RGB(hex: 0x8E8E93).cg())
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
