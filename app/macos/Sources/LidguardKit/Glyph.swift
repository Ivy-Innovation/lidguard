import CoreGraphics
import Foundation

/// The menu-bar glyphs: pixel art on the 18 x 18 pt grid, one pixel per point, drawn from the shared sprites
/// (art/sprites.txt, the bar-* frames). They are template images: one ink, which the system tints for light, dark and
/// the open menu. The guard mascot is the shape throughout: asleep in outline when off, solid and awake when on, with a
/// badge when a reading runs warm, heat rising off it while it cools after a switch-off.
public enum GlyphKind: String, CaseIterable, Sendable {
    case off = "lidguard.off"
    /// On until switched off: the guarding mascot, which blinks when the menu-bar animation is set to Always.
    case on = "lidguard.on"
    case timer = "lidguard.on.timer"
    /// On, with thermal pressure in the warm or hot band before a rule trips: a flame badge.
    case heatWarning = "lidguard.on.heat"
    /// On, with the battery's temperature or charge in the warm or hot band before a rule trips: a battery badge.
    case batteryWarning = "lidguard.on.battery"
    case tripped = "lidguard.tripped"
    /// Off after a switch-off for heat, while the reading behind it is still at or over its warm mark.
    case cooling = "lidguard.cooling"
    case unhealthy = "lidguard.unhealthy"
}

public struct GlyphSpec: Equatable, Sendable {
    public var kind: GlyphKind
    /// The fraction of the shield still filled in the timed state, always a whole number of eighths from 1/8 to 8/8.
    public var fill: Double
    /// 1, or 0.5 for the transient states (working, reading status).
    public var opacity: Double
    /// Which frame of an animated glyph (0 is the still frame, shown with Reduce Motion or the animation off).
    public var frame: Int

    public init(kind: GlyphKind, fill: Double = 1, opacity: Double = 1, frame: Int = 0) {
        self.kind = kind
        self.fill = fill
        self.opacity = opacity
        self.frame = frame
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

    /// The shield's rows on the grid: the mascot fills rows 1 to 15.
    static let shieldTop = 1, shieldRows = 15

    /// The first row of the timer's fill for a fraction: whole rows, from the top row when full to the last two rows
    /// at one eighth.
    public static func fillTopRow(fraction: Double) -> Int {
        shieldTop + Int((Double(shieldRows) * (1 - max(0, min(1, fraction)))).rounded())
    }

    /// The frames of each kind, by sprite name.
    public static func frameNames(_ kind: GlyphKind) -> [String] {
        switch kind {
        case .off: return ["bar-off"]
        case .on: return ["bar-on", "bar-on-blink"]
        case .timer: return ["bar-on"]
        case .heatWarning: return ["bar-heat-1", "bar-heat-2"]
        case .batteryWarning: return ["bar-battery-1", "bar-battery-2"]
        case .tripped: return ["bar-tripped"]
        case .cooling: return ["bar-cooling-1", "bar-cooling-2", "bar-cooling-3"]
        case .unhealthy: return ["bar-unhealthy"]
        }
    }

    public static func frameCount(_ kind: GlyphKind) -> Int { frameNames(kind).count }

    /// The pixels of a glyph: its frame, or for the timer the solid shield below the fill line and the awake outline
    /// above it.
    public static func sprite(_ spec: GlyphSpec) -> PixelSprite {
        let names = frameNames(spec.kind)
        let frame = PixelSprite.named(names[max(0, spec.frame) % names.count])
        guard spec.kind == .timer else { return frame }
        let top = fillTopRow(fraction: spec.fill)
        let solid = PixelSprite.named("bar-on").rows, outline = PixelSprite.named("bar-outline-open").rows
        let rows = (0..<solid.count).map { y in y >= top ? solid[y] : outline[y] }
        return PixelSprite(rows: rows, name: "timer-\(top)")
    }

    /// Draws a glyph into a context whose user space is the 18 x 18 canvas with y running down, in one colour (black
    /// for a template image).
    public static func draw(_ spec: GlyphSpec, in ctx: CGContext, color: CGColor) {
        ctx.saveGState()
        ctx.setAlpha(CGFloat(spec.opacity))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        sprite(spec).draw(in: ctx, ink: color)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// The glyph as SVG on the 18 x 18 canvas: the source files beside the app.
    public static func svg(_ spec: GlyphSpec) -> String {
        sprite(spec).svg(colours: ["q": "#000"])
    }
}

/// How the menu-bar glyph moves: Always (the guarding blink too), Warnings only (the heat and battery badges and the
/// cooling frames; the default) or Never. Frames swap whole, at most two a second, and only the still frame shows with
/// Reduce Motion on.
public enum GlyphAnimation {
    public enum Policy: String, CaseIterable, Sendable {
        case always
        case warningsOnly = "warnings-only"
        case never
    }

    /// One beat of the frame clock: two frames a second at most.
    public static let beat: TimeInterval = 0.5

    /// The frame shown on each beat, looping.
    public static func sequence(_ kind: GlyphKind) -> [Int] {
        switch kind {
        case .on: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 1]
        case .heatWarning: return [0, 1]
        case .batteryWarning: return [0, 0, 1, 1]
        case .cooling: return [0, 1, 2]
        default: return [0]
        }
    }

    /// Whether a kind moves under a policy.
    public static func animates(_ kind: GlyphKind, policy: Policy, reduceMotion: Bool) -> Bool {
        if reduceMotion || policy == .never || sequence(kind).count < 2 { return false }
        switch kind {
        case .heatWarning, .batteryWarning, .cooling: return true
        case .on: return policy == .always
        default: return false
        }
    }

    /// The glyph to show on a beat. A glyph that does not move under the policy always shows its still frame.
    public static func frame(_ spec: GlyphSpec, beat: Int, policy: Policy, reduceMotion: Bool) -> GlyphSpec {
        var out = spec
        guard spec.opacity == 1, animates(spec.kind, policy: policy, reduceMotion: reduceMotion) else {
            out.frame = 0
            return out
        }
        let seq = sequence(spec.kind)
        out.frame = seq[((beat % seq.count) + seq.count) % seq.count]
        return out
    }
}
