import CoreGraphics
import Foundation

/// The five menu-bar glyphs of the design language, drawn as vector paths on the 18 x 18 pt canvas
/// (lidguard-design-language.md, "Menu-bar template icon set"). Coordinates are top-left origin, y down,
/// the same numbers as the mockup's SVG.
public enum GlyphKind: String, CaseIterable, Sendable {
    case off = "lidguard.off"
    case on = "lidguard.on"
    case timer = "lidguard.on.timer"
    case tripped = "lidguard.tripped"
    case unhealthy = "lidguard.unhealthy"
}

public struct GlyphSpec: Equatable, Sendable {
    public var kind: GlyphKind
    /// The fraction of the shield still filled in the timed state, always a whole number of eighths from 1/8 to 8/8.
    public var fill: Double
    /// 1, or 0.5 for the transient states (working, reading status).
    public var opacity: Double

    public init(kind: GlyphKind, fill: Double = 1, opacity: Double = 1) {
        self.kind = kind
        self.fill = fill
        self.opacity = opacity
    }
}

public enum Glyph {
    public static let canvas: CGFloat = 18

    /// The timer's drain in eighths: the fill falls one eighth of the shield at a time, and never below 1/8 while any
    /// time is left (so a timed state never draws as an empty shield, which would read as off).
    public static func eighths(left: TimeInterval, length: TimeInterval) -> Int {
        guard length > 0 else { return 8 }
        let ratio = max(0, min(1, left / length))
        return max(1, Int((ratio * 8).rounded(.up)))
    }

    public static func drainFraction(left: TimeInterval, length: TimeInterval) -> Double {
        Double(eighths(left: left, length: length)) / 8
    }

    /// The shield outline: M9 1.75 L14.75 3.9 V8.4 C14.75 12.1 12.35 14.9 9 16.25 C5.65 14.9 3.25 12.1 3.25 8.4 V3.9 Z
    public static func shieldPath() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 9, y: 1.75))
        p.addLine(to: CGPoint(x: 14.75, y: 3.9))
        p.addLine(to: CGPoint(x: 14.75, y: 8.4))
        p.addCurve(to: CGPoint(x: 9, y: 16.25), control1: CGPoint(x: 14.75, y: 12.1), control2: CGPoint(x: 12.35, y: 14.9))
        p.addCurve(to: CGPoint(x: 3.25, y: 8.4), control1: CGPoint(x: 5.65, y: 14.9), control2: CGPoint(x: 3.25, y: 12.1))
        p.addLine(to: CGPoint(x: 3.25, y: 3.9))
        p.closeSubpath()
        return p
    }

    /// The seam: 7 pt wide, 1.5 pt high, centred 1 pt below the middle.
    public static let seamRect = CGRect(x: 5.5, y: 9.25, width: 7, height: 1.5)

    /// The top of the timer's fill, for a fraction of the shield's height (1.75 to 16.25).
    public static func fillTop(fraction: Double) -> CGFloat {
        1.75 + 14.5 * CGFloat(1 - max(0, min(1, fraction)))
    }

    /// Draws a glyph into a context whose user space is the 18 x 18 canvas with y running down. Colour is the
    /// context's current fill and stroke colour; the caller sets black for a template image.
    public static func draw(_ spec: GlyphSpec, in ctx: CGContext, color: CGColor) {
        ctx.saveGState()
        ctx.setAlpha(CGFloat(spec.opacity))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(color)
        ctx.setStrokeColor(color)
        ctx.setLineWidth(1.5)
        ctx.setLineJoin(.round)
        let shield = shieldPath()
        switch spec.kind {
        case .off:
            ctx.addPath(shield)
            ctx.strokePath()
            ctx.addPath(CGPath(roundedRect: seamRect, cornerWidth: 0.75, cornerHeight: 0.75, transform: nil))
            ctx.fillPath()
        case .on, .timer:
            let fraction = spec.kind == .on ? 1 : spec.fill
            ctx.addPath(shield)
            ctx.strokePath()
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: fillTop(fraction: fraction), width: canvas, height: canvas))
            ctx.addPath(shield)
            ctx.drawPath(using: .fillStroke)
            ctx.restoreGState()
            // the seam cut out of the fill
            ctx.setBlendMode(.clear)
            ctx.addPath(CGPath(roundedRect: seamRect, cornerWidth: 0.75, cornerHeight: 0.75, transform: nil))
            ctx.fillPath()
            ctx.setBlendMode(.normal)
        case .tripped:
            ctx.addPath(shield)
            ctx.strokePath()
            ctx.addPath(CGPath(roundedRect: CGRect(x: 8.125, y: 5, width: 1.75, height: 5.6),
                               cornerWidth: 0.875, cornerHeight: 0.875, transform: nil))
            ctx.fillPath()
            ctx.fillEllipse(in: CGRect(x: 9 - 1.05, y: 12.7 - 1.05, width: 2.1, height: 2.1))
        case .unhealthy:
            ctx.setLineDash(phase: 0, lengths: [2.6, 1.8])
            ctx.addPath(shield)
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: 2.6, y: 2.2))
            ctx.addLine(to: CGPoint(x: 15.4, y: 15.8))
            ctx.strokePath()
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// The glyph as SVG on the 18 x 18 canvas: the source files beside the app, and a check that the drawing and the
    /// mockup agree.
    public static func svg(_ spec: GlyphSpec) -> String {
        let shield = "M9 1.75 L14.75 3.9 V8.4 C14.75 12.1 12.35 14.9 9 16.25 C5.65 14.9 3.25 12.1 3.25 8.4 V3.9 Z"
        let seam = "<rect x=\"5.5\" y=\"9.25\" width=\"7\" height=\"1.5\" rx=\"0.75\""
        var body = ""
        switch spec.kind {
        case .off:
            body = "<path d=\"\(shield)\" fill=\"none\" stroke=\"#000\" stroke-width=\"1.5\" stroke-linejoin=\"round\"/>\(seam) fill=\"#000\"/>"
        case .on, .timer:
            let f = spec.kind == .on ? 1 : spec.fill
            let y = String(format: "%.3f", Double(fillTop(fraction: f)))
            body = "<defs><mask id=\"m\" maskUnits=\"userSpaceOnUse\" x=\"0\" y=\"0\" width=\"18\" height=\"18\"><rect width=\"18\" height=\"18\" fill=\"#fff\"/>\(seam) fill=\"#000\"/></mask>"
                + "<clipPath id=\"c\"><rect x=\"0\" y=\"\(y)\" width=\"18\" height=\"18\"/></clipPath></defs>"
                + "<path d=\"\(shield)\" fill=\"none\" stroke=\"#000\" stroke-width=\"1.5\" stroke-linejoin=\"round\"/>"
                + "<g mask=\"url(#m)\"><path d=\"\(shield)\" fill=\"#000\" stroke=\"#000\" stroke-width=\"1.5\" stroke-linejoin=\"round\" clip-path=\"url(#c)\"/></g>"
        case .tripped:
            body = "<path d=\"\(shield)\" fill=\"none\" stroke=\"#000\" stroke-width=\"1.5\" stroke-linejoin=\"round\"/>"
                + "<rect x=\"8.125\" y=\"5\" width=\"1.75\" height=\"5.6\" rx=\"0.875\" fill=\"#000\"/><circle cx=\"9\" cy=\"12.7\" r=\"1.05\" fill=\"#000\"/>"
        case .unhealthy:
            body = "<path d=\"\(shield)\" fill=\"none\" stroke=\"#000\" stroke-width=\"1.5\" stroke-dasharray=\"2.6 1.8\" stroke-linejoin=\"round\"/>"
                + "<line x1=\"2.6\" y1=\"2.2\" x2=\"15.4\" y2=\"15.8\" stroke=\"#000\" stroke-width=\"1.5\" stroke-linecap=\"round\"/>"
        }
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 18 18\" width=\"18\" height=\"18\">\(body)</svg>\n"
    }
}
