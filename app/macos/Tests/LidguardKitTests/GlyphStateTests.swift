import CoreGraphics
import XCTest
@testable import LidguardKit

/// The menu-bar states the revamp adds, from synthetic fixtures (synthetic-*: the CLI's own 0.2.0 output with only the
/// readings changed, never captured from a Mac): the heat and battery warnings while on, cooling after a switch-off for
/// heat, their order, their words for VoiceOver, and how the glyph moves.
final class GlyphStateTests: XCTestCase {
    func view(_ name: String, ack: Bool = false) throws -> MenuView {
        let doc = try Fixture.status(name)
        let s = Snapshot(status: doc)
        return Fold.fold(FoldInput(read: .document(s), now: doc.generated_at, acknowledgedOffAt: ack ? s.lastOff?.at : nil, zone: utc))
    }

    func testOnWithNominalReadingsIsTheGuard() throws {
        let v = try view("cli-0.2.0-status-on-timed")
        XCTAssertEqual(v.key, .timed)
        XCTAssertEqual(v.glyph.kind, .timer)
    }

    func testModerateThermalPressureIsAHeatWarning() throws {
        let v = try view("synthetic-status-on-thermal-moderate")
        XCTAssertEqual(v.key, .timed, "the state and its words stay the timed state's")
        XCTAssertEqual(v.glyph, GlyphSpec(kind: .heatWarning))
        XCTAssertNotNil(v.barText, "the time left stays beside the badge")
        XCTAssertTrue(v.accessibilityLabel.hasSuffix(", thermal pressure warm"), v.accessibilityLabel)
    }

    func testAWarmBatteryIsABatteryWarning() throws {
        let v = try view("synthetic-status-on-battery-warm")
        XCTAssertEqual(v.glyph, GlyphSpec(kind: .batteryWarning))
        XCTAssertTrue(v.accessibilityLabel.hasSuffix(", battery warm"), v.accessibilityLabel)
    }

    func testALowChargeOnBatteryIsABatteryWarning() throws {
        let v = try view("synthetic-status-on-charge-low")
        XCTAssertEqual(v.glyph, GlyphSpec(kind: .batteryWarning))
        XCTAssertTrue(v.accessibilityLabel.hasSuffix(", charge low"), v.accessibilityLabel)
    }

    func testHeatComesBeforeTheBattery() {
        let v = fold(snapshot { s in
            s.on = true; s.mode = .indefinite; s.sleepDisabled = true
            s.readings = Readings(at: mockNow.addingTimeInterval(-4), thermal: .ok(.moderate), batteryTemp: .ok(40.6), charge: .ok(22),
                                  power: .ok(.battery), lid: .ok(.open))
        })
        XCTAssertEqual(v.glyph.kind, .heatWarning)
        // the mockup's warm state: Moderate, 40.6 °C and 22% at once
    }

    func testASwitchOffIsShownBeforeCooling() throws {
        let v = try view("synthetic-status-off-after-battery-trip-warm")
        XCTAssertEqual(v.key, .tripped)
        XCTAssertEqual(v.glyph.kind, .tripped, "the switch-off is seen first")
    }

    func testCoolingAfterTheSwitchOffIsSeen() throws {
        let v = try view("synthetic-status-off-after-battery-trip-warm", ack: true)
        XCTAssertEqual(v.key, .off)
        XCTAssertEqual(v.glyph.kind, .cooling)
        XCTAssertTrue(v.accessibilityLabel.hasSuffix(", cooling down"), v.accessibilityLabel)
        let cooled = try view("synthetic-status-off-after-battery-trip-cooled", ack: true)
        XCTAssertEqual(cooled.glyph.kind, .off, "under the warm mark the guard is simply off")
    }

    func testCoolingOnlyFollowsHeat() {
        for (reason, cools) in [("battery-hot", true), ("battery-warm", true), ("lid-warming", true), ("battery-low", false),
                                ("timer", false), ("asked", false), ("unread", false)] {
            let s = snapshot { s in
                s.lastOff = OffEvent(reason: reason, at: mockNow.addingTimeInterval(-600))
                s.readings.batteryTemp = .ok(43)
            }
            XCTAssertEqual(Fold.cooling(s, now: mockNow), cools, reason)
        }
        let thermal = snapshot { s in
            s.lastOff = OffEvent(reason: "thermal-heavy", at: mockNow.addingTimeInterval(-600))
            s.readings.thermal = .ok(.moderate)
        }
        XCTAssertTrue(Fold.cooling(thermal, now: mockNow))
        XCTAssertFalse(Fold.cooling(thermal, now: mockNow.addingTimeInterval(Fold.coolingWindow)), "an old switch-off is history")
    }

    func testAFaultOutranksEveryBadge() {
        let v = fold(snapshot { s in
            s.on = true; s.mode = .indefinite; s.sleepDisabled = true
            s.readings.thermal = .ok(.moderate)
            s.heartbeat = mockNow.addingTimeInterval(-180)
            s.readings.at = s.heartbeat
        })
        XCTAssertEqual(v.key, .stale)
        XCTAssertEqual(v.glyph.kind, .unhealthy)
    }

    // MARK: the words and the scale

    func testAWarningSaysWhatTheGuardWillDo() throws {
        let heat = try view("synthetic-status-on-thermal-moderate")
        XCTAssertTrue(heat.header.hasSuffix(", running warm"), heat.header)
        XCTAssertEqual(heat.second, "Thermal pressure is Moderate. The guard switches off if it stays Heavy for 60 s.")
        let battery = try view("synthetic-status-on-battery-warm")
        XCTAssertEqual(battery.second, "The battery is at 39.5 °C. The guard switches off at 45 °C, or after 90 s at 42 °C or more.")
        let charge = try view("synthetic-status-on-charge-low")
        XCTAssertEqual(charge.second, "The charge is 22% on battery. The guard switches off at 15%.")
        // a calm reading keeps the timed state's own words
        let calm = try view("cli-0.2.0-status-on-timed")
        XCTAssertFalse(calm.header.contains("running warm"))
        XCTAssertTrue(calm.second.hasSuffix("Closing the lid keeps the Mac running."))
    }

    func testCoolingSaysWhatSwitchingOnWaitsFor() throws {
        let v = try view("synthetic-status-off-after-battery-trip-warm", ack: true)
        XCTAssertEqual(v.header, "Off, cooling down")
        XCTAssertEqual(v.second, "Closing the lid sleeps the Mac. Switching on waits until the battery is under 42 °C.")
        let thermal = fold(snapshot { s in
            s.lastOff = OffEvent(reason: "thermal-heavy", at: mockNow.addingTimeInterval(-600))
            s.readings.thermal = .ok(.moderate)
        }, ack: mockNow)
        XCTAssertEqual(thermal.second, "Closing the lid sleeps the Mac. Switching on waits until thermal pressure is back to Nominal.")
    }

    func testTheBatteryRowCarriesTheThermalScale() throws {
        let v = try view("synthetic-status-on-battery-warm")
        let battery = try XCTUnwrap(v.readings?.first { $0.icon == .temperature })
        let scale = try XCTUnwrap(battery.scale)
        XCTAssertEqual(scale.value, 39.5)
        XCTAssertEqual(scale.warm, 42)
        XCTAssertEqual(scale.hot, 45)
        XCTAssertEqual(scale.position(20), 0)
        XCTAssertEqual(scale.position(50), 1)
        XCTAssertEqual(scale.position(99), 1)
        XCTAssertLessThan(scale.position(scale.warm), scale.position(scale.hot))
        // only the battery's row has one, and an unread battery has none
        XCTAssertEqual(v.readings?.filter { $0.scale != nil }.count, 1)
        let unread = fold(snapshot { $0.readings.batteryTemp = .unread })
        XCTAssertNil(unread.readings?.first { $0.icon == .temperature }?.scale)
        // the span reaches past a raised switch-off mark
        XCTAssertEqual(ThermalScale(value: 30, warm: 46, hot: 50).high, 55)
    }

    // MARK: the frames

    func testEveryKindHasItsFrames() {
        for kind in GlyphKind.allCases {
            let n = Glyph.frameCount(kind)
            XCTAssertGreaterThanOrEqual(n, 1, kind.rawValue)
            for frame in 0..<n {
                let s = Glyph.sprite(GlyphSpec(kind: kind, frame: frame))
                XCTAssertEqual([s.width, s.height], [18, 18], kind.rawValue)
            }
        }
        XCTAssertEqual(Glyph.frameCount(.heatWarning), 2)
        XCTAssertEqual(Glyph.frameCount(.batteryWarning), 2)
        XCTAssertEqual(Glyph.frameCount(.cooling), 3)
        XCTAssertEqual(Glyph.frameCount(.on), 2)
        // a full timer is the guard itself
        XCTAssertEqual(Glyph.sprite(GlyphSpec(kind: .timer, fill: 1)).rows, Glyph.sprite(GlyphSpec(kind: .on)).rows)
    }

    func testWarningsOnlyMovesTheBadgesAndCooling() {
        let policy = GlyphAnimation.Policy.warningsOnly
        XCTAssertTrue(GlyphAnimation.animates(.heatWarning, policy: policy, reduceMotion: false))
        XCTAssertTrue(GlyphAnimation.animates(.batteryWarning, policy: policy, reduceMotion: false))
        XCTAssertTrue(GlyphAnimation.animates(.cooling, policy: policy, reduceMotion: false))
        XCTAssertFalse(GlyphAnimation.animates(.on, policy: policy, reduceMotion: false), "the guard stays still while all is well")
        XCTAssertTrue(GlyphAnimation.animates(.on, policy: .always, reduceMotion: false))
        for kind in [GlyphKind.off, .timer, .tripped, .unhealthy] {
            XCTAssertFalse(GlyphAnimation.animates(kind, policy: .always, reduceMotion: false), kind.rawValue)
        }
    }

    func testReduceMotionAndNeverShowTheStillFrame() {
        for kind in GlyphKind.allCases {
            for beat in 0..<12 {
                XCTAssertEqual(GlyphAnimation.frame(GlyphSpec(kind: kind), beat: beat, policy: .always, reduceMotion: true).frame, 0)
                XCTAssertEqual(GlyphAnimation.frame(GlyphSpec(kind: kind), beat: beat, policy: .never, reduceMotion: false).frame, 0)
            }
        }
        // a transient (half-opacity) glyph never moves
        XCTAssertEqual(GlyphAnimation.frame(GlyphSpec(kind: .cooling, opacity: 0.5), beat: 1, policy: .always, reduceMotion: false).frame, 0)
    }

    func testFramesCycleThroughEverySprite() {
        for kind in [GlyphKind.heatWarning, .batteryWarning, .cooling, .on] {
            let seen = Set((0..<20).map { GlyphAnimation.frame(GlyphSpec(kind: kind), beat: $0, policy: .always, reduceMotion: false).frame })
            XCTAssertEqual(seen, Set(0..<Glyph.frameCount(kind)), kind.rawValue)
        }
        XCTAssertLessThanOrEqual(1 / GlyphAnimation.beat, 2, "at most two frames a second")
    }
}
