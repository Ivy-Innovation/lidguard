import CoreGraphics
import Foundation
import ImageIO

/// One of the shared pixel grids (art/sprites.txt), drawn as whole-pixel rects: crisp at any whole-number scale.
public struct PixelSprite: Equatable, Sendable {
    public let name: String
    public let rows: [String]
    public var width: Int { rows.first?.count ?? 0 }
    public var height: Int { rows.count }

    public init(rows: [String], name: String = "") {
        self.name = name
        self.rows = rows
    }

    public init?(named name: String) {
        guard let rows = Sprites.grids[name] else { return nil }
        self.init(rows: rows, name: name)
    }

    /// The sprite by name; a missing name is a programming error the tests catch, so it traps.
    public static func named(_ name: String) -> PixelSprite {
        guard let s = PixelSprite(named: name) else { preconditionFailure("no sprite \(name)") }
        return s
    }

    /// The colours (letters) the sprite uses.
    public var letters: Set<Character> {
        Set(rows.joined()).subtracting(["."])
    }

    /// The pixels of one letter, or of every letter, as (x, y) with y down.
    public func pixels(_ letter: Character? = nil) -> [(x: Int, y: Int)] {
        var out: [(Int, Int)] = []
        for (y, row) in rows.enumerated() {
            for (x, c) in row.enumerated() where c != "." && (letter == nil || c == letter) {
                out.append((x, y))
            }
        }
        return out
    }

    /// One rect per horizontal run of a letter, in sprite units with y down.
    public func runs() -> [(letter: Character, rect: CGRect)] {
        var out: [(Character, CGRect)] = []
        for (y, row) in rows.enumerated() {
            let chars = Array(row)
            var x = 0
            while x < chars.count {
                let c = chars[x]
                if c == "." { x += 1; continue }
                let start = x
                while x < chars.count, chars[x] == c { x += 1 }
                out.append((c, CGRect(x: start, y: y, width: x - start, height: 1)))
            }
        }
        return out
    }

    /// Draws into a context whose user space runs y down, the sprite's top left at `origin`, each pixel `scale`
    /// points. A letter with no colour in `colours` is skipped; `ink` (if set) draws every letter in one colour.
    public func draw(in ctx: CGContext, origin: CGPoint = .zero, scale: CGFloat = 1, colours: [Character: CGColor] = [:],
                     ink: CGColor? = nil) {
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        for (letter, r) in runs() {
            guard let colour = ink ?? colours[letter] else { continue }
            ctx.setFillColor(colour)
            ctx.fill(CGRect(x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale, height: scale))
        }
        ctx.restoreGState()
    }

    /// The sprite as SVG (one rect per run), for the glyphs' source files.
    public func svg(colours: [Character: String], canvas: (Int, Int)? = nil) -> String {
        let (w, h) = canvas ?? (width, height)
        var body = ""
        for (letter, r) in runs() {
            guard let fill = colours[letter] else { continue }
            body += "<rect x=\"\(Int(r.minX))\" y=\"\(Int(r.minY))\" width=\"\(Int(r.width))\" height=\"1\" fill=\"\(fill)\"/>"
        }
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(w) \(h)\" width=\"\(w)\" height=\"\(h)\" shape-rendering=\"crispEdges\">\(body)</svg>\n"
    }

    /// The sprite as a PNG at a whole-number scale, on a transparent ground.
    public func png(scale: Int, colours: [Character: CGColor]) -> Data? {
        guard let ctx = PixelSprite.bitmap(width: width * scale, height: height * scale) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height * scale))
        ctx.scaleBy(x: 1, y: -1)
        draw(in: ctx, scale: CGFloat(scale), colours: colours)
        return ctx.makeImage().flatMap(PixelSprite.encode)
    }

    static func bitmap(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    static func encode(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

/// The colours of the letters, as the landing page draws them.
public enum PixelPalette {
    /// On the night ground (the hero, the app icon, the header tile, notification attachments): a near-black outline.
    public static let night: [Character: CGColor] = base(outline: 0x060816)
    /// On a light surface: the ink of the light theme as the outline.
    public static let light: [Character: CGColor] = base(outline: 0x12152A)
    /// On a dark surface: a light outline, so the shape still reads.
    public static let dark: [Character: CGColor] = base(outline: 0xD4D9EC)

    public static let hex: [Character: Int] = [
        "g": 0x52E3B4, "G": 0x1C9F7A, "w": 0xF4FFFA, "e": 0xFFFFFF, "a": 0xF5B748, "y": 0xFFE29A, "r": 0xFF6B57,
        "v": 0x8F8BC4, "c": 0x52E3B4, "m": 0xB7BCD0, "d": 0x8C92AD,
    ]

    public static func colour(_ hex: Int, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static func base(outline: Int) -> [Character: CGColor] {
        var out = hex.mapValues { colour($0) }
        out["k"] = colour(outline)
        out["q"] = colour(0x000000)
        return out
    }

    /// The guard in greys: the tile while the guard is not answering.
    public static let grey: [Character: CGColor] = {
        var out = night
        for (letter, g) in [("g", 0.62), ("G", 0.45), ("w", 0.85), ("e", 0.95), ("c", 0.62)] as [(Character, Double)] {
            out[letter] = CGColor(gray: g, alpha: 1)
        }
        out["k"] = CGColor(gray: 0.1, alpha: 1)
        return out
    }()

    /// Every letter a sprite may use.
    public static let letters: Set<Character> = Set(hex.keys).union(["k", "q"])
}
