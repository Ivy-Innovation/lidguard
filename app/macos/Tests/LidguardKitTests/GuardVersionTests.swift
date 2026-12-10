import XCTest
@testable import LidguardKit

/// A guard from another release than the command that printed the status: the menu offers to update it (one admin
/// password), and says why; a more urgent guard row (not installed, not responding) wins.
final class GuardVersionTests: XCTestCase {
    func older(_ build: (inout Snapshot) -> Void = { _ in }) -> Snapshot {
        snapshot { s in
            s.version = "0.3.1"
            s.guardInfo.version = "0.3.0"
            build(&s)
        }
    }

    func testAnOlderGuardIsOfferedAnUpdate() {
        let v = fold(older())
        XCTAssertEqual(v.guardRow?.label, "Update the guard…")
        XCTAssertEqual(v.guardRow?.action, .updateGuard)
        XCTAssertEqual(v.guardNote, "The guard is 0.3.0 and lidguard is 0.3.1. Updating asks for your admin password once.")
        XCTAssertEqual(v.key, .off, "the state itself is unchanged")
    }

    func testTheSameReleaseOrAnUnknownOneOffersNothing() {
        XCTAssertNil(fold(snapshot { s in s.version = "0.3.1"; s.guardInfo.version = "0.3.1" }).guardRow)
        XCTAssertNil(fold(snapshot { s in s.version = "0.3.1"; s.guardInfo.version = nil }).guardNote)
    }

    func testAMoreUrgentGuardRowWins() {
        let stale = fold(older { s in
            s.on = true; s.mode = .indefinite; s.sleepDisabled = true
            s.heartbeat = mockNow.addingTimeInterval(-180)
            s.readings.at = s.heartbeat
        })
        XCTAssertEqual(stale.guardRow?.action, .repairGuard)
        XCTAssertNil(stale.guardNote)
        let missing = fold(older { s in s.guardInfo.installed = false })
        XCTAssertEqual(missing.guardRow?.action, .installGuard)
        XCTAssertNil(missing.guardNote)
    }

    func testTheStatusCarriesTheGuardsRelease() throws {
        let doc = try Fixture.status("cli-0.2.0-status-on-timed")
        XCTAssertEqual(Snapshot(status: doc).guardInfo.version, doc.guard.version)
    }
}
