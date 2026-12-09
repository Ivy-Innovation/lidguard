import CoreGraphics
import Foundation
import XCTest
@testable import LidguardKit

/// The app icon: the guard lands on whole pixels at every size, the 32 px icon is the 16 px one doubled, and the two
/// hand-placed sizes match their goldens (LIDGUARD_UPDATE_GOLDENS=1 rewrites them).
final class AppIconTests: XCTestCase {
    func pixels(_ size: Int, _ options: AppIconDrawing.Options = AppIconDrawing.Options()) throws -> (Int, [UInt8]) {
        let png = try XCTUnwrap(AppIconDrawing.png(pixels: size, options: options))
        let decoded = try XCTUnwrap(SpriteTests.rgba(png))
        return (decoded.width, decoded.bytes)
    }

    func at(_ img: (Int, [UInt8]), _ x: Int, _ y: Int) -> [UInt8] {
        let i = (y * img.0 + x) * 4
        return Array(img.1[i..<(i + 4)])
    }

    /// Every sprite pixel of the mascot covers a square of one colour: no art pixel is split or blurred.
    func testTheGuardSitsOnWholePixels() throws {
        let mascot = PixelSprite.named("mascot")
        for size in [64, 128, 256, 512, 1024] {
            let img = try pixels(size)
            let m = AppIconDrawing.mascotScale(size), o = AppIconDrawing.mascotOrigin(size)
            XCTAssertEqual(m * 32, size, "half the icon's width at \(size)")
            for (x, y) in mascot.pixels() {
                let first = at(img, o.x + x * m, o.y + y * m)
                for dy in 0..<m {
                    for dx in 0..<m where at(img, o.x + x * m + dx, o.y + y * m + dy) != first {
                        XCTFail("\(size) px: sprite pixel (\(x), \(y)) is not one colour")
                        return
                    }
                }
            }
            // the eyes are the sprite's white shine
            let eye = mascot.pixels("e").first!
            XCTAssertEqual(at(img, o.x + eye.x * m, o.y + eye.y * m), [255, 255, 255, 255], "\(size) px eye")
        }
    }

    func testThirtyTwoIsSixteenDoubled() throws {
        let small = try pixels(16, AppIconDrawing.Options(hinted: true))
        let big = try pixels(32, AppIconDrawing.Options(hinted: true))
        // inside the tile, away from its rounded corners: the guard and the rule
        for y in 2..<14 {
            for x in 2..<14 {
                let want = at(small, x, y)
                for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                    XCTAssertEqual(at(big, 2 * x + dx, 2 * y + dy), want, "(\(x), \(y))")
                }
            }
        }
    }

    func testTheHandPlacedSizesMatchTheirGoldens() throws {
        let update = ProcessInfo.processInfo.environment["LIDGUARD_UPDATE_GOLDENS"] == "1"
        for size in [16, 32] {
            let url = SpriteTests.goldens.appendingPathComponent("app-icon-\(size).png")
            let png = try XCTUnwrap(AppIconDrawing.png(pixels: size, options: AppIconDrawing.Options(hinted: true)))
            if update { try png.write(to: url); continue }
            let want = try XCTUnwrap(SpriteTests.rgba(Data(contentsOf: url)))
            let got = try XCTUnwrap(SpriteTests.rgba(png))
            XCTAssertTrue(got.bytes == want.bytes, "app icon \(size) px differs from its golden")
        }
    }

    func testEveryDockTileDiffers() throws {
        let tiles: [DockTile] = [.off, .on, .timed("1:42"), .tripped, .unhealthy]
        let images = try tiles.map { try pixels(128, AppIconDrawing.dockOptions(for: $0)).1 }
        XCTAssertEqual(Set(images.map { $0.hashValue }).count, tiles.count)
    }
}
