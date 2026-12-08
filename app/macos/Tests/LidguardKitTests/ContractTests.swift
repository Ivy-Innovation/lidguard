import XCTest
@testable import LidguardKit

/// JSON decoding against the contract's own examples (docs/examples/ in the lidguard repository, copied as fixtures).
final class ContractTests: XCTestCase {
    func testDecodesEveryStatusExample() throws {
        for name in ["status-on-timed", "status-off-after-trip", "status-not-installed"] {
            let s = try Fixture.status(name)
            XCTAssertEqual(s.schema, "lidguard-status/1", name)
        }
    }

    func testOnTimedMapsOntoTheSnapshot() throws {
        let s = Snapshot(status: try Fixture.status("status-on-timed"))
        XCTAssertTrue(s.on)
        XCTAssertEqual(s.mode, .timed)
        XCTAssertEqual(s.since, at("2026-12-08T09:00:00Z"))
        XCTAssertEqual(s.until, at("2026-12-08T11:00:00Z"))
        XCTAssertEqual(s.sleepDisabled, true)
        XCTAssertEqual(s.readings.thermal, .ok(.nominal))
        XCTAssertEqual(s.readings.batteryTemp, .ok(33.2))
        XCTAssertEqual(s.readings.charge, .ok(76))
        XCTAssertEqual(s.readings.power, .ok(.battery))
        XCTAssertEqual(s.readings.lid, .ok(.closed))
        XCTAssertEqual(s.readings.lidRise, LidRise(rise: 1.4, seconds: 360))
        XCTAssertEqual(s.heartbeat, at("2026-12-08T10:14:52Z"))
        XCTAssertEqual(s.lock, .immediate)
        XCTAssertTrue(s.guardInfo.installed)
        XCTAssertTrue(s.guardInfo.passwordless)
        XCTAssertTrue(s.passwordlessWorking)
        XCTAssertEqual(s.thresholds["BATTERY_HOT_C"], 45)
        XCTAssertEqual(s.thresholds.entry("FAN_CONTROL"), Threshold(value: 1, defaultValue: 0, min: 0, max: 1))
        XCTAssertEqual(s.lastOff?.reason, "timer")
        XCTAssertEqual(s.heldFans, HeldFans(rpm: 3000, until: at("2026-12-08T10:40:00Z")))
        let fans = try XCTUnwrap(s.fans)
        XCTAssertTrue(fans.controllable)
        XCTAssertEqual(fans.fans.map(\.name), ["Left", "Right"])
        XCTAssertEqual(fans.fans[0], Fan(id: 0, name: "Left", rpm: 3012, min: 1499, max: 5348, target: 3000))
        XCTAssertFalse(s.intel)
    }

    func testOffAfterTripMapsOntoTheSnapshot() throws {
        let s = Snapshot(status: try Fixture.status("status-off-after-trip"))
        XCTAssertFalse(s.on)
        XCTAssertNil(s.mode)
        XCTAssertEqual(s.lastOff, OffEvent(reason: "battery-hot", detail: "battery at 45.30 C (limit 45 C)", at: at("2026-12-08T14:32:02Z")))
        XCTAssertEqual(s.refused?.reason, "battery-warm")
        XCTAssertEqual(s.lock, .delay(seconds: 300))
        XCTAssertEqual(s.readings.lidRise, nil, "skipped is no rise")
        XCTAssertEqual(s.thresholds.notes.count, 1)
        // fan control off in the config: speeds shown, no control
        let fans = try XCTUnwrap(s.fans)
        XCTAssertTrue(fans.supported)
        XCTAssertFalse(fans.enabled)
        XCTAssertFalse(fans.controllable)
        XCTAssertFalse(s.guardInfo.passwordless)
    }

    func testNotInstalledMapsOntoTheSnapshot() throws {
        let s = Snapshot(status: try Fixture.status("status-not-installed"))
        XCTAssertFalse(s.guardInfo.installed)
        XCTAssertEqual(s.readings.thermal, .absent, "no-data is nothing to show, not a fault")
        XCTAssertEqual(s.lock, .unknown)
        XCTAssertTrue(s.intel)
        XCTAssertEqual(s.fans?.supported, false)
        XCTAssertEqual(s.fans?.fans, [])
    }

    func testRefusesAnotherSchema() throws {
        var json = String(decoding: try Fixture.data("status-on-timed"), as: UTF8.self)
        json = json.replacingOccurrences(of: "lidguard-status/1", with: "lidguard-status/2")
        XCTAssertThrowsError(try Contract.decodeStatus(Data(json.utf8))) { e in
            XCTAssertEqual(e as? Contract.DecodeError, .wrongSchema("lidguard-status/2"))
        }
    }

    func testRefusesTextAndAMissingField() throws {
        XCTAssertThrowsError(try Contract.decodeStatus(Data("off: closing the lid sleeps the Mac\n".utf8))) { e in
            XCTAssertEqual(e as? Contract.DecodeError, .notJSON)
        }
        var object = try JSONSerialization.jsonObject(with: try Fixture.data("status-on-timed")) as! [String: Any]
        object.removeValue(forKey: "readings")
        let data = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try Contract.decodeStatus(data)) { e in
            XCTAssertEqual(e as? Contract.DecodeError, .invalid("readings is missing"))
        }
    }

    func testRefusesAnUnknownLockWord() throws {
        let json = String(decoding: try Fixture.data("status-on-timed"), as: UTF8.self)
            .replacingOccurrences(of: "\"lock\": \"immediate\"", with: "\"lock\": \"sometimes\"")
        XCTAssertThrowsError(try Contract.decodeStatus(Data(json.utf8)))
    }

    func testReasonsMapOntoTheCopyKeys() {
        XCTAssertEqual(Snapshot.copyKey(offReason: "restart"), "restarted")
        XCTAssertEqual(Snapshot.copyKey(offReason: "external"), "sleep-enabled-outside")
        XCTAssertEqual(Snapshot.copyKey(offReason: "battery-hot"), "battery-hot")
        XCTAssertEqual(Snapshot.copyKey(refusal: "thermal-critical"), "thermal-heavy")
        XCTAssertEqual(Snapshot.copyKey(refusal: "boot-unreadable"), "no-boot-session")
        // every reason the schema allows has words
        for r in ["thermal-critical", "battery-hot", "battery-low", "thermal-heavy", "battery-warm", "lid-warming", "unread",
                  "timer", "asked", "external", "restart"] {
            XCTAssertNotNil(Copy.reasons[Snapshot.copyKey(offReason: r)], r)
        }
        for r in ["unread", "thermal-critical", "thermal-heavy", "battery-warm", "battery-low", "too-long", "boot-unreadable"] {
            XCTAssertNotNil(Copy.refusals[Snapshot.copyKey(refusal: r)], r)
        }
    }

    func testDecodesTheHistoryExample() throws {
        let h = try Contract.decodeHistory(try Fixture.data("history-1h-5m"))
        XCTAssertEqual(h.step_s, 300)
        XCTAssertEqual(h.samples.count, 5)
        XCTAssertEqual(h.events.count, 6)
        let series = HistorySeries(history: h)
        XCTAssertEqual(series.points.map(\.fanRPM), [1499, 2840, 4410, 3900, nil])
        XCTAssertEqual(series.points.map(\.thermal), [.nominal, .moderate, .moderate, .moderate, nil])
        XCTAssertEqual(series.events.map(\.kind), [.on, .fanManual, .trip, .fanAuto, .refused, .reset])
        XCTAssertEqual(series.markedEvents.map(\.kind), [.on, .trip])
        XCTAssertEqual(series.trips, 1)
        XCTAssertEqual(series.batteryMax, 45.3)
        XCTAssertEqual(series.fanCount, 2)
        XCTAssertEqual(series.onSpans.count, 1)
        XCTAssertEqual(series.onSpans[0].start, Date(timeIntervalSince1970: 1_796_738_400))
        XCTAssertEqual(series.onSpans[0].end, Date(timeIntervalSince1970: 1_796_739_300))
        XCTAssertEqual(HistorySeries.band(.moderate), .warm)
        XCTAssertEqual(HistorySeries.band(nil), .unread)
    }

    func testHistoryRefusesTheStatusSchema() throws {
        XCTAssertThrowsError(try Contract.decodeHistory(try Fixture.data("status-on-timed"))) { e in
            XCTAssertEqual(e as? Contract.DecodeError, .wrongSchema("lidguard-status/1"))
        }
    }
}
