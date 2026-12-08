import Foundation
import XCTest

/// CONTRAST: each band colour in the asset catalogue reaches 4.5:1 as 13 pt text on the lightest and darkest menu
/// material (#FFFFFF and #E5E5E7 in light, #1C1C1E and #3A3A3C in dark), and the High Contrast set does as well or better.
final class ColourTests: XCTestCase {
    static let catalogue = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Resources/Assets.xcassets")

    struct Variant { var dark: Bool; var high: Bool; var rgb: (Double, Double, Double) }

    func variants(_ name: String) throws -> [Variant] {
        let url = Self.catalogue.appendingPathComponent("\(name).colorset/Contents.json")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        return (json["colors"] as! [[String: Any]]).map { c in
            let appearances = (c["appearances"] as? [[String: String]]) ?? []
            let comps = (c["color"] as! [String: Any])["components"] as! [String: String]
            func v(_ k: String) -> Double { Double(Int(comps[k]!.dropFirst(2), radix: 16)!) / 255 }
            return Variant(dark: appearances.contains { $0["value"] == "dark" }, high: appearances.contains { $0["value"] == "high" },
                           rgb: (v("red"), v("green"), v("blue")))
        }
    }

    static func luminance(_ c: (Double, Double, Double)) -> Double {
        func lin(_ x: Double) -> Double { x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
    }

    static func contrast(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static func hex(_ h: Int) -> (Double, Double, Double) {
        (Double((h >> 16) & 0xFF) / 255, Double((h >> 8) & 0xFF) / 255, Double(h & 0xFF) / 255)
    }

    func testBandColoursReachAA() throws {
        let light = [Self.hex(0xFFFFFF), Self.hex(0xE5E5E7)], dark = [Self.hex(0x1C1C1E), Self.hex(0x3A3A3C)]
        for band in ["band-normal", "band-warm", "band-hot", "band-unread"] {
            let vs = try variants(band)
            XCTAssertEqual(vs.count, 4, "\(band): Any, Dark and both High Contrast appearances")
            for v in vs {
                let worst = (v.dark ? dark : light).map { Self.contrast(v.rgb, $0) }.min()!
                XCTAssertGreaterThanOrEqual(worst, 4.5, "\(band) dark=\(v.dark) high=\(v.high): \(worst)")
            }
            for dark in [false, true] {
                let normal = vs.first { $0.dark == dark && !$0.high }!, high = vs.first { $0.dark == dark && $0.high }!
                let bg = dark ? Self.hex(0x3A3A3C) : Self.hex(0xE5E5E7)
                XCTAssertGreaterThanOrEqual(Self.contrast(high.rgb, bg), Self.contrast(normal.rgb, bg), "\(band) high contrast")
            }
        }
    }
}
