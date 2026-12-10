import Foundation

/// `lidguard-status/1` and `lidguard-history/1` as the CLI prints them (docs/schema/ in the lidguard repository).
/// Decoding is strict on the fields the app reads: an unknown `schema` or a missing field is `cli-unreadable`, never a
/// guess. `Snapshot(status:)` maps a decoded document onto the app's model.
public enum Contract {
    public static let statusSchema = "lidguard-status/1"
    public static let historySchema = "lidguard-history/1"

    public enum DecodeError: Error, Equatable, CustomStringConvertible {
        case notJSON
        case wrongSchema(String?)
        case invalid(String)

        public var description: String {
            switch self {
            case .notJSON: return "the output is not JSON"
            case .wrongSchema(let s): return "it reports \(s ?? "no schema")"
            case .invalid(let s): return s
            }
        }
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            guard let date = instant(s) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "not an instant: \(s)")
            }
            return date
        }
        return d
    }

    /// `2026-12-07T14:40:00Z`, UTC to the second.
    public static func instant(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    static func checkSchema(_ data: Data, _ expected: String) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw DecodeError.notJSON }
        let schema = object["schema"] as? String
        guard schema == expected else { throw DecodeError.wrongSchema(schema) }
    }

    public static func decodeStatus(_ data: Data) throws -> Status {
        try checkSchema(data, statusSchema)
        do {
            return try decoder().decode(Status.self, from: data)
        } catch let e as DecodingError {
            throw DecodeError.invalid(describe(e))
        }
    }

    public static func decodeHistory(_ data: Data) throws -> History {
        try checkSchema(data, historySchema)
        do {
            return try decoder().decode(History.self, from: data)
        } catch let e as DecodingError {
            throw DecodeError.invalid(describe(e))
        }
    }

    static func describe(_ e: DecodingError) -> String {
        func path(_ c: [CodingKey]) -> String { c.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".") }
        switch e {
        case .keyNotFound(let k, let ctx): return "\(path(ctx.codingPath + [k])) is missing"
        case .typeMismatch(_, let ctx), .valueNotFound(_, let ctx), .dataCorrupted(let ctx):
            return "\(path(ctx.codingPath)) is not what lidguard-status/1 allows"
        @unknown default: return "it does not match the schema"
        }
    }

    // MARK: lidguard-status/1

    public struct Status: Decodable, Equatable {
        public var schema: String
        public var version: String
        public var generated_at: Date
        public var os: OS
        public var on: Bool
        public var mode: String?
        public var since: Date?
        public var until: Date?
        public var setting: Setting
        public var `guard`: Guard
        public var readings: Readings
        public var capabilities: Capabilities
        public var last_off: LastOff?
        public var refused: Refused?
        public var lock: Lock
        public var log: String
        public var thresholds: ThresholdSet
        public var fans: Fans
        public var history: HistoryFile
    }

    public struct OS: Decodable, Equatable {
        public var name: String
        public var version: String?
        public var arch: String
    }

    public struct Setting: Decodable, Equatable {
        public var sleep_disabled: Bool?
    }

    public struct Guard: Decodable, Equatable {
        public var installed: Bool
        public var health: String
        public var loop: String
        public var pid: Int?
        public var reset_job: String
        public var path: String
        public var version: String?
        public var interval_s: Int
        public var heartbeat: Date?
        public var heartbeat_age_s: Int?
        public var passwordless: Passwordless
    }

    public struct Passwordless: Decodable, Equatable {
        public var on: Bool
        public var working: Bool
    }

    public struct ThermalReading: Decodable, Equatable {
        public var value: String?
        public var status: String
        public var source: String?
    }

    public struct NumberReading: Decodable, Equatable {
        public var value: Double?
        public var unit: String
        public var status: String
    }

    public struct WordReading: Decodable, Equatable {
        public var value: String?
        public var status: String
    }

    public struct LidRiseReading: Decodable, Equatable {
        public var value: Double?
        public var unit: String
        public var over_s: Int?
        public var window_s: Int
        public var status: String
    }

    public struct Readings: Decodable, Equatable {
        public var at: Date?
        public var age_s: Int?
        public var thermal_pressure: ThermalReading
        public var battery_temperature: NumberReading
        public var charge: NumberReading
        public var power_source: WordReading
        public var lid: WordReading
        public var lid_rise: LidRiseReading
    }

    public struct Capabilities: Decodable, Equatable {
        public var laptop: Bool
        public var lid: Bool
        public var battery: Bool
        public var battery_temp: Bool
        public var thermal_source: String?
        public var fans: Int?
    }

    public struct LastOff: Decodable, Equatable {
        public var reason: String
        public var trip: Bool
        public var detail: String
        public var at: Date
    }

    public struct Refused: Decodable, Equatable {
        public var reason: String
        public var detail: String
        public var at: Date
    }

    public enum Lock: Decodable, Equatable {
        case word(String)
        case seconds(Int)
        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let n = try? c.decode(Int.self) {
                self = .seconds(n)
            } else {
                let s = try c.decode(String.self)
                guard ["immediate", "off", "unknown"].contains(s) else {
                    throw DecodingError.dataCorruptedError(in: c, debugDescription: "lock")
                }
                self = .word(s)
            }
        }
    }

    public struct ThresholdValue: Decodable, Equatable {
        public var value: Int
        public var `default`: Int
        public var min: Int
        public var max: Int
    }

    public struct ThresholdSet: Decodable, Equatable {
        public var values: [String: ThresholdValue]
        public var notes: [String]
    }

    public struct FanEntry: Decodable, Equatable {
        public var index: Int
        public var actual_rpm: Int?
        public var min_rpm: Int?
        public var max_rpm: Int?
        public var target_rpm: Int?
        public var mode: String
    }

    public struct Held: Decodable, Equatable {
        public var rpm: Int
        public var until: Date
    }

    public struct Fans: Decodable, Equatable {
        public var control: String
        public var detail: String?
        public var write_path: String?
        public var held: Held?
        public var at: Date?
        public var fans: [FanEntry]
    }

    public struct HistoryFile: Decodable, Equatable {
        public var enabled: Bool
        public var path: String
        public var oldest: Date?
        public var newest: Date?
        public var bytes: Int
    }

    // MARK: lidguard-history/1

    public struct History: Decodable, Equatable {
        public var schema: String
        public var version: String
        public var generated_at: Date
        public var from: Date
        public var to: Date
        public var since_s: Int
        public var step_s: Int
        public var interval_s: Int
        public var samples: [Sample]
        public var events: [Event]
        public var summary: Summary
    }

    public struct Sample: Decodable, Equatable {
        public var t: Int
        public var n: Int
        public var on: Bool
        public var thermal: String?
        public var battery_c: Double?
        public var charge_pct: Int?
        public var power: String?
        public var lid: String?
        public var sleep_disabled: Bool?
        public var fan_rpm: [Int?]?
    }

    public struct Event: Decodable, Equatable {
        public var t: Int
        public var kind: String
        public var mode: String?
        public var until: Int?
        public var reason: String?
        public var trip: Bool?
        public var detail: String?
        public var rpm: Int?
        public var ok: Bool?
    }

    public struct Stats: Decodable, Equatable {
        public var min: Double
        public var max: Double
        public var mean: Double
        public var n: Int
    }

    public struct Summary: Decodable, Equatable {
        public var passes: Int
        public var malformed: Int
        public var battery_c: Stats?
        public var charge_pct: Stats?
        public var fan_rpm: [Stats?]
        public var on_passes: Int
        public var trips: Int
        public var offs: Int
    }
}

// MARK: - the status document onto the app's model

extension Snapshot {
    /// The guard's off reasons onto the copy table's keys (the copy says `restarted` and `sleep-enabled-outside` for
    /// the contract's `restart` and `external`).
    public static func copyKey(offReason r: String) -> String {
        switch r {
        case "restart": return "restarted"
        case "external": return "sleep-enabled-outside"
        default: return r
        }
    }

    /// The guard's refusal reasons onto the copy table's refusal keys.
    public static func copyKey(refusal r: String) -> String {
        switch r {
        case "thermal-critical": return "thermal-heavy"
        case "boot-unreadable": return "no-boot-session"
        default: return r
        }
    }

    public init(status s: Contract.Status) {
        func reading<V>(_ status: String, _ value: V?) -> Reading<V> {
            switch status {
            case "ok": return value.map { .ok($0) } ?? .unread
            case "absent", "skipped": return .absent
            default: return .unread
            }
        }
        let r = s.readings
        // "no-data": the guard has recorded no pass yet; nothing is wrong, there is simply nothing to show
        let thermal: Reading<ThermalLevel> = r.thermal_pressure.status == "no-data" ? .absent
            : reading(r.thermal_pressure.status, r.thermal_pressure.value.flatMap(ThermalLevel.init(rawValue:)))
        func noData<V>(_ status: String, _ rd: Reading<V>) -> Reading<V> { status == "no-data" ? .absent : rd }
        var lidRise: LidRise?
        if r.lid_rise.status == "ok", let v = r.lid_rise.value {
            lidRise = LidRise(rise: v, seconds: r.lid_rise.over_s ?? r.lid_rise.window_s)
        }
        let readings = Readings(
            at: r.at,
            thermal: thermal,
            batteryTemp: noData(r.battery_temperature.status, reading(r.battery_temperature.status, r.battery_temperature.value)),
            charge: noData(r.charge.status, reading(r.charge.status, r.charge.value.map { Int($0.rounded()) })),
            power: noData(r.power_source.status, reading(r.power_source.status, r.power_source.value.flatMap(PowerSource.init(rawValue:)))),
            lid: noData(r.lid.status, reading(r.lid.status, r.lid.value.flatMap(LidPosition.init(rawValue:)))),
            lidRise: lidRise)

        let lock: Snapshot.Lock
        switch s.lock {
        case .seconds(let n): lock = .delay(seconds: n)
        case .word("immediate"): lock = .immediate
        case .word("off"): lock = .off
        default: lock = .unknown
        }

        var entries: [String: Threshold] = [:]
        for (k, v) in s.thresholds.values {
            entries[k] = Threshold(value: v.value, defaultValue: v.default, min: v.min, max: v.max)
        }

        // the heartbeat only counts against the guard when the guard says it is late: a 0.1 guard records none
        let heartbeat: Date?
        switch s.guard.health {
        case "stale", "not-running":
            heartbeat = s.guard.heartbeat ?? s.generated_at.addingTimeInterval(-(Fold.staleAfter + 1))
        default:
            heartbeat = s.guard.heartbeat
        }

        let fanReport: FanReport
        let f = s.fans
        let fans = f.fans.map { e in
            Fan(id: e.index, name: Snapshot.fanName(e.index, count: f.fans.count), rpm: e.actual_rpm, min: e.min_rpm ?? 0,
                max: e.max_rpm ?? 0, target: e.mode == "manual" ? (e.target_rpm ?? f.held?.rpm ?? 0) : nil)
        }
        fanReport = FanReport(supported: !["unsupported", "no-fans", "no-helper", "unreadable"].contains(f.control),
                              enabled: f.control == "ready", fans: fans, note: Snapshot.fanNote(f.control, f.detail),
                              heldByLidguard: f.held != nil)

        self.init(version: s.version, on: s.on, mode: s.mode.flatMap(Mode.init(rawValue:)), until: s.until, since: s.since,
                  sleepDisabled: s.setting.sleep_disabled, readings: readings,
                  lastOff: s.last_off.map { OffEvent(reason: Snapshot.copyKey(offReason: $0.reason), detail: $0.detail, at: $0.at) },
                  refused: s.refused.map { RefusalEvent(reason: Snapshot.copyKey(refusal: $0.reason), detail: $0.detail, at: $0.at) },
                  heartbeat: heartbeat, thresholds: Thresholds(entries: entries, notes: s.thresholds.notes), lock: lock,
                  logPath: s.log,
                  guardInfo: GuardInfo(installed: s.guard.installed, resetJob: s.guard.reset_job == "loaded",
                                       passwordless: s.guard.passwordless.on, account: nil, path: s.guard.path,
                                       loopRunning: s.guard.loop == "running", version: s.guard.version),
                  fans: fanReport, intel: s.os.arch == "x86_64")
        self.passwordlessWorking = s.guard.passwordless.working
        self.heldFans = f.held.map { HeldFans(rpm: $0.rpm, until: $0.until) }
        self.historyEnabled = s.history.enabled
    }

    static func fanName(_ index: Int, count: Int) -> String {
        if count == 2 { return index == 0 ? "Left" : "Right" }
        if count == 1 { return "Fan" }
        return "Fan \(index + 1)"
    }

    static func fanNote(_ control: String, _ detail: String?) -> String? {
        switch control {
        case "unsupported": return Copy.Fans.unsupported
        case "no-helper": return "lidguard's fan helper is missing or not owned by root, so the fans cannot be read or set. Reinstall lidguard."
        case "unreadable": return "lidguard could not read the fans" + (detail.map { ": \($0)" } ?? ".")
        default: return nil
        }
    }
}

/// The hold lidguard keeps on the fans, from `fans.held`.
public struct HeldFans: Equatable, Sendable {
    public var rpm: Int
    public var until: Date
    public init(rpm: Int, until: Date) {
        self.rpm = rpm
        self.until = until
    }
}
