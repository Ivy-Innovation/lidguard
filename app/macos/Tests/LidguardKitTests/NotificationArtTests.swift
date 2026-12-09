import CoreGraphics
import XCTest
@testable import LidguardKit

/// The notifications' pixel art: every switch-off reason has its picture, each kind of notification carries one, and
/// each picture is the rule's sprite on the night tile, on whole pixels.
final class NotificationArtTests: XCTestCase {
    func testEveryReasonHasItsArt() {
        let expected: [String: NotificationArt] = [
            "thermal-critical": .heat, "thermal-heavy": .heat, "battery-hot": .battery, "battery-warm": .battery,
            "lid-warming": .bag, "battery-low": .charge, "unread": .sensor, "timer": .timer, "reset": .fault, "reaped": .fault,
        ]
        for (reason, art) in expected { XCTAssertEqual(NotificationArt.forReason(reason), art, reason) }
        for reason in Copy.tripReasons { XCTAssertNotEqual(NotificationArt.forReason(reason), .fault, "\(reason): a safety rule has its own picture") }
    }

    func testEachNotificationCarriesItsArt() {
        let s = snapshot { s in s.readings.batteryTemp = .ok(45.3) }
        XCTAssertEqual(NotificationPlanner.forOff(OffEvent(reason: "battery-hot", at: mockNow), s, zone: utc)?.art, .battery)
        XCTAssertEqual(NotificationPlanner.forOff(OffEvent(reason: "timer", at: mockNow), s, zone: utc)?.art, .timer)
        XCTAssertEqual(NotificationPlanner.fiveMinutesLeft(until: mockNow, zone: utc).art, .timer)
    }

    func testEachArtIsItsSpriteOnTheNightTile() throws {
        var seen = Set<[UInt8]>()
        for art in NotificationArt.allCases {
            let img = try XCTUnwrap(SpriteTests.rgba(try XCTUnwrap(art.png(scale: 2))), art.rawValue)
            XCTAssertEqual([img.width, img.height], [128, 128], art.rawValue)
            func px(_ x: Int, _ y: Int) -> [UInt8] { let i = (y * 128 + x) * 4; return Array(img.bytes[i..<(i + 4)]) }
            XCTAssertEqual(px(0, 0)[3], 0, "\(art.rawValue): rounded corner")
            XCTAssertEqual(px(64, 4), [0x0E, 0x13, 0x30, 255], "\(art.rawValue): the night tile")
            // the sprite's pixels are squares of one colour
            let (name, k) = art.sprite
            let s = PixelSprite.named(name), scale = k * 2
            let ox = (128 - s.width * scale) / 2, oy = (128 - s.height * scale) / 2
            for (x, y) in s.pixels() {
                let first = px(ox + x * scale, oy + y * scale)
                XCTAssertEqual(px(ox + x * scale + scale - 1, oy + y * scale + scale - 1), first, "\(art.rawValue) (\(x), \(y))")
            }
            seen.insert(img.bytes)
        }
        XCTAssertEqual(seen.count, NotificationArt.allCases.count, "each picture differs")
    }
}
