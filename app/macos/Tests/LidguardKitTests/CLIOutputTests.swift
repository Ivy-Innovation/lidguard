import XCTest
@testable import LidguardKit

/// Decoding against what lidguard 0.2.0 itself printed, not only the contract's hand-written examples. The fixtures
/// named cli-0.2.0-* were captured from `bin/lidguard status --json` and `history --json` of the 0.2.0 tree: each state
/// through the bats suite's fakes, and one from this Mac's real install (a 0.1.0 guard under the 0.2.0 CLI).
final class CLIOutputTests: XCTestCase {
    static let statuses: [(String, MenuStateKey)] = [
        ("status-not-installed", .notInstalled),
        ("status-no-heartbeat", .off),
        ("status-off-fresh", .off),
        ("status-on-timed", .timed),
        ("status-on-fans-held", .timed),
        ("status-on-stale", .stale),
        ("status-on-indefinite-lid-rise", .indefinite),
        ("status-off-after-trip", .tripped),
        ("status-refused", .tripped),
        ("status-desktop", .tripped),
        ("status-real-mac-guard-0.1.0", .off),
    ]

    func testDecodesEveryStatusTheCLIPrinted() throws {
        for (name, _) in Self.statuses {
            let s = try Fixture.status("cli-0.2.0-\(name)")
            XCTAssertEqual(s.schema, "lidguard-status/1", name)
            XCTAssertEqual(s.version, "0.2.0", name)
        }
    }

    func testEveryCLIStatusFoldsToTheExpectedState() throws {
        for (name, key) in Self.statuses {
            let doc = try Fixture.status("cli-0.2.0-\(name)")
            let s = Snapshot(status: doc)
            let read: StatusRead = s.guardInfo.installed ? .document(s) : .notInstalled(s)
            // the fold's clock is the document's own: a fixture's readings are fresh at the instant it was printed
            let view = Fold.fold(FoldInput(read: read, now: doc.generated_at, zone: utc))
            XCTAssertEqual(view.key, key, name)
        }
    }

    func testTheCLIsStatesMapOntoTheSnapshot() throws {
        let held = Snapshot(status: try Fixture.status("cli-0.2.0-status-on-fans-held"))
        XCTAssertEqual(held.heldFans?.rpm, 3000)
        XCTAssertEqual(held.fans?.controllable, true)
        let rise = Snapshot(status: try Fixture.status("cli-0.2.0-status-on-indefinite-lid-rise"))
        XCTAssertEqual(rise.mode, .indefinite)
        XCTAssertEqual(rise.readings.lidRise?.rise, 2.0)
        let trip = Snapshot(status: try Fixture.status("cli-0.2.0-status-off-after-trip"))
        XCTAssertEqual(trip.lastOff?.reason, "battery-hot")
        let refused = Snapshot(status: try Fixture.status("cli-0.2.0-status-refused"))
        XCTAssertEqual(refused.refused?.reason, "thermal-heavy")
        let real = Snapshot(status: try Fixture.status("cli-0.2.0-status-real-mac-guard-0.1.0"))
        XCTAssertTrue(real.guardInfo.installed)
        XCTAssertEqual(real.fans?.controllable, false)
    }

    func testDecodesEveryHistoryTheCLIPrinted() throws {
        let raw = try Contract.decodeHistory(try Fixture.data("cli-0.2.0-history-raw"))
        XCTAssertEqual(raw.step_s, 0)
        XCTAssertEqual(HistorySeries(history: raw).trips, 1)
        let stepped = try Contract.decodeHistory(try Fixture.data("cli-0.2.0-history-5m"))
        XCTAssertEqual(stepped.step_s, 300)
        XCTAssertFalse(HistorySeries(history: stepped).points.isEmpty)
        let empty = try Contract.decodeHistory(try Fixture.data("cli-0.2.0-history-real-mac-empty"))
        XCTAssertTrue(empty.samples.isEmpty)
        XCTAssertTrue(HistorySeries(history: empty).points.isEmpty)
    }
}
