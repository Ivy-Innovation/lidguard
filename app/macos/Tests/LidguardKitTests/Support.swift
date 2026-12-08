import Foundation
@testable import LidguardKit

enum Fixture {
    static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
            throw NSError(domain: "fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "no fixture \(name)"])
        }
        return try Data(contentsOf: url)
    }

    static func status(_ name: String) throws -> Contract.Status { try Contract.decodeStatus(data(name)) }
}

let utc = TimeZone(identifier: "UTC")!

func at(_ s: String) -> Date { Contract.instant(s)! }

/// The mockup's fixture clock: 14:58 on Mon 7 Dec, a 2 h timer switched on at 14:40.
let mockNow = at("2026-12-07T14:58:00Z")

func snapshot(_ build: (inout Snapshot) -> Void = { _ in }) -> Snapshot {
    var s = Snapshot(version: "0.2.0", heartbeat: mockNow.addingTimeInterval(-4))
    s.readings.at = mockNow.addingTimeInterval(-4)
    build(&s)
    return s
}

func fold(_ s: Snapshot, now: Date = mockNow, ack: Date? = nil, working: WorkingAction? = nil, refusal: RefusalEvent? = nil,
          passwordlessLost: Bool = false) -> MenuView {
    Fold.fold(FoldInput(read: .document(s), now: now, acknowledgedOffAt: ack, working: working, refusal: refusal,
                        passwordlessLost: passwordlessLost, zone: utc))
}

func fold(_ read: StatusRead) -> MenuView {
    Fold.fold(FoldInput(read: read, now: mockNow, zone: utc))
}
