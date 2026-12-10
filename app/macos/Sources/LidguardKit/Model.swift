import Foundation

/// The app's view of one `lidguard status --json` document, after decoding (Contract.swift maps the schema onto it).
/// The fold reads only this, so a change of field names in the contract touches the decoder and nothing else.
public struct Snapshot: Equatable, Sendable {
    public enum Mode: String, Sendable { case timed, indefinite }

    public enum Lock: Equatable, Sendable {
        case immediate
        case off
        case delay(seconds: Int)
        case unknown
    }

    public var version: String
    public var on: Bool
    public var mode: Mode?
    public var until: Date?
    /// When the current mode was switched on, if the CLI says; used for the timer's drain.
    public var since: Date?
    /// The OS setting as read back (`pmset -g`, SleepDisabled); nil when it could not be read.
    public var sleepDisabled: Bool?
    public var readings: Readings
    public var lastOff: OffEvent?
    public var refused: RefusalEvent?
    public var heartbeat: Date?
    public var thresholds: Thresholds
    public var lock: Lock
    public var logPath: String?
    public var guardInfo: GuardInfo
    public var fans: FanReport?
    public var intel: Bool
    /// `sudo -n` really runs the guard (the contract's `guard.passwordless.working`).
    public var passwordlessWorking = true
    /// The manual speed lidguard holds the fans at, and until when.
    public var heldFans: HeldFans?
    public var historyEnabled = true

    public init(version: String = "0.0.0", on: Bool = false, mode: Mode? = nil, until: Date? = nil, since: Date? = nil,
                sleepDisabled: Bool? = false, readings: Readings = Readings(), lastOff: OffEvent? = nil,
                refused: RefusalEvent? = nil, heartbeat: Date? = nil, thresholds: Thresholds = Thresholds(),
                lock: Lock = .immediate, logPath: String? = "/var/log/lidguard.log", guardInfo: GuardInfo = GuardInfo(),
                fans: FanReport? = nil, intel: Bool = false) {
        self.version = version
        self.on = on
        self.mode = mode
        self.until = until
        self.since = since
        self.sleepDisabled = sleepDisabled
        self.readings = readings
        self.lastOff = lastOff
        self.refused = refused
        self.heartbeat = heartbeat
        self.thresholds = thresholds
        self.lock = lock
        self.logPath = logPath
        self.guardInfo = guardInfo
        self.fans = fans
        self.intel = intel
    }
}

/// A reading as the guard reports it: a value, absent (the Mac does not have it: a desktop has no battery), or unread
/// (it should have it and could not read it).
public enum Reading<Value: Equatable & Sendable>: Equatable, Sendable {
    case ok(Value)
    case absent
    case unread

    public var value: Value? {
        if case .ok(let v) = self { return v }
        return nil
    }
}

public enum ThermalLevel: String, CaseIterable, Sendable {
    case nominal = "Nominal", moderate = "Moderate", heavy = "Heavy", trapping = "Trapping", sleeping = "Sleeping"

    /// 0 to 4, for the history chart's band.
    public var rank: Int { ThermalLevel.allCases.firstIndex(of: self)! }
}

public enum PowerSource: String, Sendable { case mains, battery }
public enum LidPosition: String, Sendable { case open, closed }

public struct LidRise: Equatable, Sendable {
    public var rise: Double
    public var seconds: Int
    public init(rise: Double, seconds: Int) {
        self.rise = rise
        self.seconds = seconds
    }
}

public struct Readings: Equatable, Sendable {
    public var at: Date?
    public var thermal: Reading<ThermalLevel>
    public var batteryTemp: Reading<Double>
    public var charge: Reading<Int>
    public var power: Reading<PowerSource>
    public var lid: Reading<LidPosition>
    /// Only while the lid is closed on battery.
    public var lidRise: LidRise?

    public init(at: Date? = nil, thermal: Reading<ThermalLevel> = .ok(.nominal), batteryTemp: Reading<Double> = .ok(31.4),
                charge: Reading<Int> = .ok(82), power: Reading<PowerSource> = .ok(.mains), lid: Reading<LidPosition> = .ok(.open),
                lidRise: LidRise? = nil) {
        self.at = at
        self.thermal = thermal
        self.batteryTemp = batteryTemp
        self.charge = charge
        self.power = power
        self.lid = lid
        self.lidRise = lidRise
    }

    /// The readings a pass could not take, in the guard's names, for `{missing}`.
    public var missing: [String] {
        var m: [String] = []
        if thermal == .unread { m.append("thermal-pressure") }
        if batteryTemp == .unread { m.append("battery-temperature") }
        if charge == .unread { m.append("charge") }
        if power == .unread { m.append("power-source") }
        if lid == .unread { m.append("lid") }
        return m
    }
}

public struct OffEvent: Equatable, Sendable {
    public var reason: String
    public var detail: String?
    public var at: Date
    /// Values the reason line names, when the contract carries them (`level`, `temp`, `pct`, `seconds`, `rise`,
    /// `minutes`, `missing`, `length`); anything missing falls back to the readings and thresholds.
    public var values: [String: String]

    public init(reason: String, detail: String? = nil, at: Date, values: [String: String] = [:]) {
        self.reason = reason
        self.detail = detail
        self.at = at
        self.values = values
    }
}

public struct RefusalEvent: Equatable, Sendable {
    public var reason: String
    public var detail: String?
    public var at: Date?
    public var values: [String: String]
    public init(reason: String, detail: String? = nil, at: Date? = nil, values: [String: String] = [:]) {
        self.reason = reason
        self.detail = detail
        self.at = at
        self.values = values
    }
}

public struct Threshold: Equatable, Sendable {
    public var value: Int
    public var defaultValue: Int
    public var min: Int
    public var max: Int
    public init(value: Int, defaultValue: Int, min: Int, max: Int) {
        self.value = value
        self.defaultValue = defaultValue
        self.min = min
        self.max = max
    }
}

/// The thresholds in force, with their defaults and ranges, as the guard reports them. The defaults below are only
/// the fallback for a key the guard did not report (and the test fixtures' values); the bands read what is in force.
public struct Thresholds: Equatable, Sendable {
    public static let order = ["MAX_HOURS", "THERMAL_HEAVY_SECONDS", "BATTERY_HOT_C", "BATTERY_WARM_C", "BATTERY_WARM_SECONDS",
                               "BATTERY_LOW_PCT", "LID_RISE_C", "LID_RISE_SECONDS", "UNREAD_SECONDS", "INTEL_SPEED_HEAVY_PCT",
                               "REQUIRE_IMMEDIATE_LOCK", "NOTIFY", "INTERVAL_SECONDS"]
    static let fallback: [String: Threshold] = [
        "INTERVAL_SECONDS": Threshold(value: 30, defaultValue: 30, min: 10, max: 60),
        "MAX_HOURS": Threshold(value: 12, defaultValue: 12, min: 1, max: 24),
        "THERMAL_HEAVY_SECONDS": Threshold(value: 60, defaultValue: 60, min: 0, max: 300),
        "BATTERY_HOT_C": Threshold(value: 45, defaultValue: 45, min: 35, max: 50),
        "BATTERY_WARM_C": Threshold(value: 42, defaultValue: 42, min: 30, max: 47),
        "BATTERY_WARM_SECONDS": Threshold(value: 90, defaultValue: 90, min: 0, max: 600),
        "BATTERY_LOW_PCT": Threshold(value: 15, defaultValue: 15, min: 5, max: 50),
        "LID_RISE_C": Threshold(value: 5, defaultValue: 5, min: 1, max: 15),
        "LID_RISE_SECONDS": Threshold(value: 600, defaultValue: 600, min: 60, max: 3600),
        "UNREAD_SECONDS": Threshold(value: 60, defaultValue: 60, min: 30, max: 300),
        "INTEL_SPEED_HEAVY_PCT": Threshold(value: 50, defaultValue: 50, min: 10, max: 99),
        "REQUIRE_IMMEDIATE_LOCK": Threshold(value: 1, defaultValue: 1, min: 0, max: 1),
        "NOTIFY": Threshold(value: 1, defaultValue: 1, min: 0, max: 1),
    ]

    public var entries: [String: Threshold]
    public var notes: [String]

    public init(entries: [String: Threshold] = [:], notes: [String] = []) {
        self.entries = entries
        self.notes = notes
    }

    public subscript(_ key: String) -> Int {
        entries[key]?.value ?? Thresholds.fallback[key]?.value ?? 0
    }

    public func entry(_ key: String) -> Threshold? { entries[key] ?? Thresholds.fallback[key] }
}

public struct GuardInfo: Equatable, Sendable {
    public var installed: Bool
    public var resetJob: Bool
    public var passwordless: Bool
    public var account: String?
    public var path: String
    public var loopRunning: Bool?
    /// The installed guard's release (lidguard-guard version), when the status reports it.
    public var version: String?
    public init(installed: Bool = true, resetJob: Bool = true, passwordless: Bool = true, account: String? = nil,
                path: String = "/usr/local/libexec/lidguard-guard", loopRunning: Bool? = nil, version: String? = nil) {
        self.version = version
        self.installed = installed
        self.resetJob = resetJob
        self.passwordless = passwordless
        self.account = account
        self.path = path
        self.loopRunning = loopRunning
    }
}

/// The fans as the CLI reports them. Speeds are read-only always; `controllable` is true only when the CLI says fan
/// control is both enabled in lidguard's configuration and supported on this Mac.
public struct FanReport: Equatable, Sendable {
    public var supported: Bool
    public var enabled: Bool
    public var fans: [Fan]
    public var note: String?
    /// lidguard holds the fans (`fans.held`); a manual fan without it is another fan tool's doing.
    public var heldByLidguard: Bool

    public var controllable: Bool { supported && enabled }

    public init(supported: Bool, enabled: Bool, fans: [Fan], note: String? = nil, heldByLidguard: Bool = false) {
        self.supported = supported
        self.enabled = enabled
        self.fans = fans
        self.note = note
        self.heldByLidguard = heldByLidguard
    }
}

public struct Fan: Equatable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    public var rpm: Int?
    public var min: Int
    public var max: Int
    /// nil while on automatic; the target the person set otherwise.
    public var target: Int?
    public init(id: Int, name: String, rpm: Int?, min: Int, max: Int, target: Int? = nil) {
        self.id = id
        self.name = name
        self.rpm = rpm
        self.min = min
        self.max = max
        self.target = target
    }
    public var automatic: Bool { target == nil }
}
