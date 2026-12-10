import Foundation

/// What the last `lidguard status --json` read gave.
public enum StatusRead: Equatable, Sendable {
    /// Before the first read.
    case none
    case document(Snapshot)
    /// Exit 2: the guard is not installed (with the document when the CLI printed one).
    case notInstalled(Snapshot?)
    /// No `lidguard` at the fixed paths or the one set in Settings.
    case cliMissing
    /// Output the app does not understand (an unknown schema, a decode failure, an old CLI); the detail says which.
    case unreadable(String)
    /// Two reads in a row took longer than 10 s.
    case timeout
}

/// The lengths the menu offers.
public enum Length: Equatable, Hashable, Sendable {
    case hours(Int)
    case untilOff

    public var minutes: Int? {
        if case .hours(let h) = self { return h * 60 }
        return nil
    }

    public static let menu: [Length] = [.hours(1), .hours(2), .hours(8), .untilOff]
}

/// An action a row or button offers. The app maps each to a CLI call or a system pane; the fold only names it.
public enum MenuAction: Equatable, Sendable {
    case switchOn(Length)
    case switchOff
    case dismiss
    case installGuard
    /// Put this release's guard in place over an older one: `lidguard install`, which always needs the admin password
    /// once, since a guard that updated itself from files the user can write would be a way for any program to run as
    /// root.
    case updateGuard
    case repairGuard
    case turnOnPasswordless
    case openLockScreen
    case openSettings
    case openLog
    case copy(String)
}

public enum WorkingAction: Equatable, Sendable {
    case on(Length)
    case off
}

/// The fourteen states the mockup draws (plus the copy table's timeout and sleep-outside), one per menu.
public enum MenuStateKey: String, CaseIterable, Sendable {
    case off
    case indefinite
    case timed
    case tripped
    case timerEnded = "timer-ended"
    case refused
    case working
    case unknown
    case notInstalled = "not-installed"
    case stale
    case offFailed = "off-failed"
    case passwordlessLost = "passwordless-lost"
    case cliMissing = "cli-missing"
    case cliUnreadable = "cli-unreadable"
    case cliTimeout = "cli-timeout"
    case sleepOutside = "sleep-outside"

    /// The fourteen drawn in the mockup's gallery (its fifteenth, "On, readings warm", is the timed state with warm
    /// readings).
    public static let mockup: [MenuStateKey] = [.off, .indefinite, .timed, .tripped, .timerEnded, .refused, .working, .unknown,
                                                .notInstalled, .stale, .offFailed, .passwordlessLost, .cliMissing, .cliUnreadable]
}

public struct FoldInput: Sendable {
    public var read: StatusRead
    public var now: Date
    /// The app's own preference `lastAcknowledgedOffAt`, never written to lidguard.
    public var acknowledgedOffAt: Date?
    public var working: WorkingAction?
    /// A refusal the app saw (an `on` that exited 1), shown until dismissed or the next on.
    public var refusal: RefusalEvent?
    /// `sudo -n` asked for a password although the status said passwordless was on.
    public var passwordlessLost = false
    /// The length the app last asked for, for the drain when the status gives no start time.
    public var askedLength: TimeInterval?
    public var showTimeInMenuBar = true
    public var zone: TimeZone = .current

    public init(read: StatusRead, now: Date, acknowledgedOffAt: Date? = nil, working: WorkingAction? = nil,
                refusal: RefusalEvent? = nil, passwordlessLost: Bool = false, askedLength: TimeInterval? = nil,
                showTimeInMenuBar: Bool = true, zone: TimeZone = .current) {
        self.read = read
        self.now = now
        self.acknowledgedOffAt = acknowledgedOffAt
        self.working = working
        self.refusal = refusal
        self.passwordlessLost = passwordlessLost
        self.askedLength = askedLength
        self.showTimeInMenuBar = showTimeInMenuBar
        self.zone = zone
    }
}

public struct AlertButton: Equatable, Sendable {
    public var label: String
    public var action: MenuAction
    public var primary: Bool
}

public struct AlertCard: Equatable, Sendable {
    public var title: String
    public var reason: String?
    public var todo: String?
    public var buttons: [AlertButton]
    /// Grey for a fault of the app or its set-up; amber for the guard's own switch-offs.
    public var grey: Bool
}

public enum ReadingIcon: String, Sendable { case thermal, temperature, charge, power, lid, rise }

/// The thermal scale under the battery's row, as the landing page draws it: the reading, the warm mark and the
/// switch-off mark from the thresholds in force, on a span from 20 °C to at least 5 °C past the switch-off mark.
public struct ThermalScale: Equatable, Sendable {
    public var value: Double
    public var warm: Double
    public var hot: Double
    public var low: Double
    public var high: Double

    public init(value: Double, warm: Double, hot: Double) {
        self.value = value
        self.warm = warm
        self.hot = hot
        low = 20
        high = max(50, hot + 5)
    }

    /// Where a temperature sits along the scale, 0 to 1.
    public func position(_ c: Double) -> Double { max(0, min(1, (c - low) / (high - low))) }
}

public struct ReadingRow: Equatable, Sendable {
    public var icon: ReadingIcon
    public var label: String
    public var value: String
    public var band: Band?
    public var absent: Bool
    /// The battery's temperature only: the reading on the thermal scale with the guard's marks.
    public var scale: ThermalScale? = nil

    /// "{label}, {value}, {band}" for VoiceOver.
    public var accessibilityLabel: String {
        var s = "\(label), \(Format.spoken(value))"
        if let band { s += ", \(band.word)" }
        return s
    }
}

public struct LengthRow: Equatable, Sendable {
    public var length: Length
    public var label: String
    /// The key after Command (1, 2, 8, 0).
    public var key: Character
    public var active: Bool
    public var disabled: Bool
    public var working: Bool
}

public struct Toggle: Equatable, Sendable {
    public var on: Bool
    public var disabled: Bool
    public var hint: String?
}

public struct FanRow: Equatable, Sendable {
    public var id: Int
    public var name: String
    public var value: String
    public var range: String
    public var automatic: Bool
    /// Automatic, held (by lidguard) or manual (another fan tool's hold, which lidguard leaves alone).
    public var mode: String
    public var accessibilityLabel: String
}

public struct FansView: Equatable, Sendable {
    public var rows: [FanRow]
    public var controllable: Bool
    /// Fan control is possible on this Mac but off in the config: the menu offers the switch in Settings.
    public var canTurnOn: Bool = false
    /// Why there is no control, or the guard's promise to return fans to Automatic.
    public var note: String
}

/// Everything the menu draws, chosen by the fold. The views draw this and decide nothing.
public struct MenuView: Equatable, Sendable {
    public var key: MenuStateKey
    public var glyph: GlyphSpec
    public var barText: String?
    public var tile: DockTile
    public var tileTint: TileTint
    public var header: String
    public var second: String
    public var quiet: String?
    public var alert: AlertCard?
    public var readings: [ReadingRow]?
    public var readingsNote: String?
    public var checked: String?
    public var stale: Bool
    public var blocked: String?
    public var lengths: [LengthRow]
    public var offRow: Bool
    public var guardRow: (label: String, action: MenuAction)?
    /// Why the guard row is there, when it is not obvious from the state (the guard is another release).
    public var guardNote: String? = nil
    public var safety: Bool
    public var toggle: Toggle
    public var fans: FansView?
    public var accessibilityLabel: String

    public static func == (a: MenuView, b: MenuView) -> Bool {
        a.key == b.key && a.glyph == b.glyph && a.barText == b.barText && a.tile == b.tile && a.header == b.header
            && a.second == b.second && a.quiet == b.quiet && a.alert == b.alert && a.readings == b.readings
            && a.readingsNote == b.readingsNote && a.checked == b.checked && a.stale == b.stale && a.blocked == b.blocked
            && a.lengths == b.lengths && a.offRow == b.offRow && a.guardRow?.label == b.guardRow?.label
            && a.guardRow?.action == b.guardRow?.action && a.guardNote == b.guardNote && a.safety == b.safety && a.toggle == b.toggle && a.fans == b.fans
            && a.accessibilityLabel == b.accessibilityLabel && a.tileTint == b.tileTint
    }
}

/// The header tile's tint: the accent while on, amber when tripped, grey when off or unhealthy.
public enum TileTint: Equatable, Sendable { case accent, amber, grey }

public enum Fold {
    /// A heartbeat older than this (three guard passes) is the stale state.
    public static let staleAfter: TimeInterval = 90
    /// How long an off-failed reading is believed after the switch-off it follows; later, sleep disabled without a
    /// mode is something else turning sleep off.
    public static let offFailedWindow: TimeInterval = 600

    public static func fold(_ input: FoldInput) -> MenuView {
        var v = base(input)
        v.accessibilityLabel = accessibility(v, input)
        if !input.showTimeInMenuBar { v.barText = nil }
        return v
    }

    // MARK: the states

    static func base(_ input: FoldInput) -> MenuView {
        let now = input.now
        var v = MenuView(key: .off, glyph: GlyphSpec(kind: .off), barText: nil, tile: .off, tileTint: .grey,
                         header: Copy.states["off"]!.header, second: Copy.states["off"]!.second, quiet: nil, alert: nil,
                         readings: nil, readingsNote: nil, checked: nil, stale: false, blocked: nil,
                         lengths: lengthRows(active: nil, disabled: true, working: nil, maxHours: 12), offRow: false,
                         guardRow: nil, safety: false, toggle: Toggle(on: false, disabled: true, hint: nil), fans: nil,
                         accessibilityLabel: "")

        let snapshot: Snapshot
        switch input.read {
        case .none:
            v.key = .unknown
            v.glyph.opacity = 0.5
            v.header = Copy.states["unknown"]!.header
            v.second = "Asking lidguard for its status."
            v.readingsNote = "Readings appear with the first status."
            return v
        case .cliMissing:
            unhealthy(&v, .cliMissing)
            v.second = Copy.fill(Copy.states["cli-missing"]!.second, ["tap": Copy.tap])
            let command = Copy.installCommand
            v.alert = AlertCard(title: "Install it with Homebrew", reason: "`\(command)`",
                                todo: "It looks in /opt/homebrew/bin and /usr/local/bin, or the path set in Settings.",
                                buttons: [AlertButton(label: Copy.Command.copyCommand, action: .copy(command), primary: true)], grey: true)
            return v
        case .unreadable(let detail):
            unhealthy(&v, .cliUnreadable)
            v.alert = AlertCard(title: "Versions do not match", reason: detail, todo: nil,
                                buttons: [AlertButton(label: Copy.Command.openLog, action: .openLog, primary: false)], grey: true)
            return v
        case .timeout:
            unhealthy(&v, .cliTimeout)
            return v
        case .notInstalled(let s):
            unhealthy(&v, .notInstalled)
            v.toggle.hint = "Install the guard first"
            v.readingsNote = "Readings appear once the guard is installed: it is the guard that takes them."
            v.guardRow = (Copy.Command.installGuard, .installGuard)
            _ = s
            return v
        case .document(let s):
            snapshot = s
        }

        let s = snapshot
        let t = s.thresholds
        if !s.guardInfo.installed {
            unhealthy(&v, .notInstalled)
            v.toggle.hint = "Install the guard first"
            v.readingsNote = "Readings appear once the guard is installed: it is the guard that takes them."
            v.guardRow = (Copy.Command.installGuard, .installGuard)
            return v
        }

        v.readings = readingRows(s.readings, t)
        let checkedAt = s.readings.at ?? s.heartbeat
        if let checkedAt {
            v.checked = "Checked \(Format.age(now.timeIntervalSince(checkedAt))) ago by the guard"
        }
        v.fans = fansView(s.fans)
        let maxHours = t["MAX_HOURS"]
        let activeLength = currentLength(s, input)
        let blockKey = predictedRefusal(s)
        let blockLine = blockKey.map { refusalLine($0, s).reason }

        // the base state from the document
        if s.on {
            v.toggle = Toggle(on: true, disabled: false, hint: nil)
            v.offRow = true
            v.safety = true
            v.tileTint = .accent
            v.lengths = lengthRows(active: activeLength, disabled: false, working: nil, maxHours: maxHours)
            if s.mode == .timed, let until = s.until {
                let left = until.timeIntervalSince(now)
                let length = drainLength(s, input) ?? max(left, 1)
                v.key = .timed
                v.glyph = GlyphSpec(kind: .timer, fill: Glyph.drainFraction(left: left, length: length))
                v.barText = Format.countdown(left)
                v.tile = .timed(Format.countdown(left))
                v.header = Copy.fill(Copy.states["on.timed"]!.header, ["until": Format.clock(until, zone: input.zone)])
                v.second = Copy.fill(Copy.states["on.timed"]!.second, ["left": Format.left(left)])
            } else {
                v.key = .indefinite
                v.glyph = GlyphSpec(kind: .on)
                v.tile = .on
                v.header = Copy.states["on.indefinite"]!.header
                v.second = Copy.states["on.indefinite"]!.second
            }
            if s.readings.lid == .ok(.closed) {
                v.header = Copy.states["on.lid-closed"]!.header
                v.second = Copy.states["on.lid-closed"]!.second
            }
            // a reading running warm puts its badge on the guard (heat first, then the battery) and says what the guard
            // will do about it
            if let kind = warning(s.readings, t) {
                v.glyph = GlyphSpec(kind: kind)
                v.header += Copy.runningWarm
                v.second = warningLine(kind, s)
            }
        } else if s.sleepDisabled == true {
            // sleep reads disabled with lidguard off: a switch-off that did not hold, or something else
            if let off = s.lastOff, now.timeIntervalSince(off.at) < offFailedWindow, off.reason != "reset" {
                v.key = .offFailed
                v.glyph = GlyphSpec(kind: .unhealthy)
                v.tile = .unhealthy
                v.header = Copy.states["off-failed"]!.header
                v.second = Copy.fill(Copy.states["off-failed"]!.second, ["reason": Copy.reasonNoun(off.reason)])
                v.toggle = Toggle(on: true, disabled: true, hint: nil)
                v.alert = AlertCard(title: "Switch-off did not hold", reason: nil, todo: Copy.offFailedTodo,
                                    buttons: [AlertButton(label: Copy.Command.copyCommand, action: .copy("sudo pmset -a disablesleep 0"), primary: true),
                                              AlertButton(label: Copy.Command.openLog, action: .openLog, primary: false)], grey: false)
            } else {
                v.key = .sleepOutside
                v.glyph = GlyphSpec(kind: .unhealthy)
                v.tile = .unhealthy
                v.header = Copy.states["sleep-outside"]!.header
                v.second = Copy.states["sleep-outside"]!.second
                v.toggle = Toggle(on: false, disabled: true, hint: nil)
            }
            v.lengths = lengthRows(active: nil, disabled: true, working: nil, maxHours: maxHours)
        } else {
            v.key = .off
            v.toggle = Toggle(on: false, disabled: blockLine != nil, hint: blockLine)
            v.lengths = lengthRows(active: nil, disabled: blockLine != nil, working: nil, maxHours: maxHours)
            if blockLine != nil { v.blocked = blockLine }
            if let off = s.lastOff {
                let acknowledged = input.acknowledgedOffAt.map { $0 >= off.at } ?? false
                let fill = reasonValues(off, s, input)
                let entry = Copy.reasons[off.reason]
                if Copy.tripReasons.contains(off.reason), !acknowledged, let entry {
                    v.key = .tripped
                    v.glyph = GlyphSpec(kind: .tripped)
                    v.tile = .tripped
                    v.tileTint = .amber
                    v.header = "Switched off at \(Format.clock(off.at, zone: input.zone))"
                    v.second = Copy.fill(entry.short ?? "", fill)
                    v.alert = AlertCard(title: Copy.Section.lastSwitchOff, reason: Copy.fill(entry.reason, fill),
                                        todo: entry.todo.map { Copy.fill($0, fill) },
                                        buttons: [AlertButton(label: Copy.Command.dismiss, action: .dismiss, primary: false)], grey: false)
                } else if off.reason == "timer", !acknowledged, let entry {
                    v.key = .timerEnded
                    v.quiet = Copy.fill(entry.reason, fill)
                } else if off.reason == "timer" {
                    v.quiet = "Timer ended at \(Format.clock(off.at, zone: input.zone))."
                } else if Copy.tripReasons.contains(off.reason), let entry {
                    v.quiet = "Switched off at \(Format.clock(off.at, zone: input.zone)). \(Copy.fill(entry.short ?? "", fill))."
                } else if let entry {
                    v.quiet = Copy.fill(entry.reason, fill)
                }
            }
            // a refusal the app saw, newer than the last switch-off and not yet dismissed
            if let r = input.refusal ?? s.refused.flatMap({ ref in
                guard let at = ref.at else { return nil }
                let ack = input.acknowledgedOffAt.map { $0 >= at } ?? false
                return ack || now.timeIntervalSince(at) > 600 ? nil : ref
            }), v.key == .off || v.key == .timerEnded {
                let line = refusalLine(r.reason, s, values: r.values)
                v.key = .refused
                v.quiet = nil
                var buttons: [AlertButton] = []
                if let action = line.action {
                    buttons.append(AlertButton(label: action.label, action: action.action, primary: true))
                }
                buttons.append(AlertButton(label: Copy.Command.dismiss, action: .dismiss, primary: false))
                v.alert = AlertCard(title: Copy.refusedHeader, reason: line.reason, todo: line.todo, buttons: buttons, grey: false)
                v.blocked = nil
            }
        }

        // a guard from another release than the command (Homebrew upgraded the command only): offer to update it,
        // unless the guard row already asks for something more urgent
        if v.guardRow == nil, let note = guardVersionNote(s) {
            v.guardRow = (Copy.Command.updateGuard, .updateGuard)
            v.guardNote = note
        }

        // after a switch-off for heat, once it has been seen: the guard cools until the reading is under its warm mark
        if [.off, .refused, .timerEnded].contains(v.key), cooling(s, now: now) {
            v.glyph = GlyphSpec(kind: .cooling)
            if v.key == .off, let off = s.lastOff {
                let thermal = off.reason.hasPrefix("thermal")
                let copy = Copy.states[thermal ? "cooling.thermal" : "cooling.battery"]!
                v.header = copy.header
                v.second = Copy.fill(copy.second, ["BATTERY_WARM_C": "\(t["BATTERY_WARM_C"])"])
            }
        }

        // the guard's heartbeat: stale whatever the state, since it is the guard that keeps lid-closed running safe
        if let hb = s.heartbeat, now.timeIntervalSince(hb) > staleAfter, v.key != .offFailed {
            let age = Format.age(now.timeIntervalSince(hb))
            v.key = .stale
            v.glyph = GlyphSpec(kind: .unhealthy)
            v.tile = .unhealthy
            v.tileTint = .grey
            v.header = Copy.states["stale"]!.header
            v.second = Copy.fill(Copy.states["stale"]!.second, ["age": age])
            v.stale = true
            v.checked = "Checked \(age) ago by the guard"
            v.guardRow = (Copy.Command.repairGuard, .repairGuard)
            v.guardNote = nil
            v.alert = nil
            v.barText = nil
        }

        if input.passwordlessLost || (s.guardInfo.passwordless && !s.passwordlessWorking), v.key == .off || v.key == .refused || v.key == .timerEnded {
            let parts = Copy.states["passwordless-lost"]!.second
            let split = parts.range(of: "instead. ")!
            v.key = .passwordlessLost
            v.quiet = nil
            v.alert = AlertCard(title: Copy.states["passwordless-lost"]!.header,
                                reason: String(parts[..<split.upperBound]).trimmingCharacters(in: .whitespaces),
                                todo: String(parts[split.upperBound...]),
                                buttons: [AlertButton(label: Copy.Command.turnOnPasswordless, action: .turnOnPasswordless, primary: true),
                                          AlertButton(label: Copy.Command.dismiss, action: .dismiss, primary: false)], grey: true)
        }

        if let working = input.working {
            v.key = .working
            v.alert = nil
            v.quiet = nil
            v.blocked = nil
            v.barText = nil
            switch working {
            case .on(let length):
                v.glyph = GlyphSpec(kind: length == .untilOff ? .on : .timer, fill: 1, opacity: 0.5)
                v.tile = .on
                v.header = Copy.states["working.on"]!.header
                v.second = "The guard takes it at its next pass, within 30 s."
                v.toggle = Toggle(on: true, disabled: true, hint: nil)
                v.lengths = lengthRows(active: nil, disabled: true, working: length, maxHours: maxHours)
                v.tileTint = .accent
            case .off:
                v.glyph = GlyphSpec(kind: .off, fill: 1, opacity: 0.5)
                v.tile = .off
                v.header = Copy.states["working.off"]!.header
                v.second = ""
                v.toggle = Toggle(on: false, disabled: true, hint: nil)
                v.lengths = lengthRows(active: nil, disabled: true, working: nil, maxHours: maxHours)
                v.offRow = false
                v.tileTint = .grey
            }
        }
        return v
    }

    static func unhealthy(_ v: inout MenuView, _ key: MenuStateKey) {
        v.key = key
        v.glyph = GlyphSpec(kind: .unhealthy)
        v.tile = .unhealthy
        v.tileTint = .grey
        let copy = Copy.states[key.rawValue]!
        v.header = copy.header
        v.second = copy.second
        v.toggle = Toggle(on: false, disabled: true, hint: nil)
        v.lengths = lengthRows(active: nil, disabled: true, working: nil, maxHours: 12)
    }

    // MARK: the guard's release

    /// The note when the installed guard is another release than the lidguard command that printed the status.
    public static func guardVersionNote(_ s: Snapshot) -> String? {
        guard s.guardInfo.installed, let gv = s.guardInfo.version, !gv.isEmpty, gv != s.version else { return nil }
        return Copy.fill(Copy.guardVersionNote, ["guard": gv, "version": s.version])
    }

    // MARK: warnings and cooling

    /// The warning a reading gives while on, before any rule trips: thermal pressure in the warm or hot band (Moderate,
    /// or Heavy before its time is up) first, then the battery's temperature or its charge on battery.
    public static func warning(_ r: Readings, _ t: Thresholds) -> GlyphKind? {
        func running(_ b: Band?) -> Bool { b == .warm || b == .hot }
        if running(Bands.thermal(r.thermal)) { return .heatWarning }
        if running(Bands.batteryTemp(r.batteryTemp, t)) || running(Bands.charge(r.charge, power: r.power, t)) { return .batteryWarning }
        return nil
    }

    /// What the guard does about a warning, in the copy table's words with the thresholds in force.
    static func warningLine(_ kind: GlyphKind, _ s: Snapshot) -> String {
        let r = s.readings, t = s.thresholds
        var fill: [String: String] = [
            "seconds": Format.duration(seconds: kind == .heatWarning ? t["THERMAL_HEAVY_SECONDS"] : t["BATTERY_WARM_SECONDS"]),
            "BATTERY_HOT_C": "\(t["BATTERY_HOT_C"])", "BATTERY_WARM_C": "\(t["BATTERY_WARM_C"])", "BATTERY_LOW_PCT": "\(t["BATTERY_LOW_PCT"])",
        ]
        if let level = r.thermal.value { fill["level"] = level.rawValue }
        if let c = r.batteryTemp.value { fill["temp"] = Format.temperature(c) }
        if let p = r.charge.value { fill["pct"] = Format.percent(p) }
        let key: String
        switch kind {
        case .heatWarning: key = "warm.thermal"
        default:
            let temp = Bands.batteryTemp(r.batteryTemp, t)
            key = temp == .warm || temp == .hot ? "warm.battery" : "warm.charge"
        }
        return Copy.fill(Copy.states[key]!.second, fill)
    }

    /// The switch-offs for heat, after which the guard shows it is cooling.
    public static let coolingReasons: Set<String> = ["thermal-critical", "thermal-heavy", "battery-hot", "battery-warm", "lid-warming"]
    /// A switch-off older than this is history, whatever the readings say now.
    public static let coolingWindow: TimeInterval = 2 * 3600

    /// Off after a switch-off for heat, while the reading behind it is still at or over its warm mark: thermal pressure
    /// still Moderate or worse, or the battery still at BATTERY_WARM_C or more.
    public static func cooling(_ s: Snapshot, now: Date) -> Bool {
        guard !s.on, let off = s.lastOff, coolingReasons.contains(off.reason), now.timeIntervalSince(off.at) < coolingWindow else {
            return false
        }
        switch off.reason {
        case "thermal-critical", "thermal-heavy":
            let band = Bands.thermal(s.readings.thermal)
            return band == .warm || band == .hot
        default:
            guard let c = s.readings.batteryTemp.value else { return false }
            return c >= Double(s.thresholds["BATTERY_WARM_C"])
        }
    }

    // MARK: rows

    public static func lengthRows(active: Length?, disabled: Bool, working: Length?, maxHours: Int) -> [LengthRow] {
        let labels: [(Length, String, Character)] = [(.hours(1), Copy.Command.on1h, "1"), (.hours(2), Copy.Command.on2h, "2"),
                                                     (.hours(8), Copy.Command.on8h, "8"), (.untilOff, Copy.Command.onUntilOff, "0")]
        return labels.map { length, label, key in
            let tooLong = (length.minutes ?? 0) > maxHours * 60
            let isWorking = working == length
            return LengthRow(length: length, label: label, key: key, active: active == length,
                             disabled: (disabled && !isWorking) || tooLong, working: isWorking)
        }
    }

    public static func readingRows(_ r: Readings, _ t: Thresholds) -> [ReadingRow] {
        var rows: [ReadingRow] = []
        func row<V>(_ icon: ReadingIcon, _ label: String, _ reading: Reading<V>, _ text: (V) -> String, _ band: Band?) {
            switch reading {
            case .ok(let value): rows.append(ReadingRow(icon: icon, label: label, value: text(value), band: band, absent: false))
            case .absent: rows.append(ReadingRow(icon: icon, label: label, value: "none", band: nil, absent: true))
            case .unread: rows.append(ReadingRow(icon: icon, label: label, value: "unread", band: .unread, absent: false))
            }
        }
        row(.thermal, "Thermal pressure", r.thermal, { $0.rawValue }, Bands.thermal(r.thermal))
        row(.temperature, "Battery", r.batteryTemp, { Format.temperature($0) }, Bands.batteryTemp(r.batteryTemp, t))
        if let c = r.batteryTemp.value {
            rows[rows.count - 1].scale = ThermalScale(value: c, warm: Double(t["BATTERY_WARM_C"]), hot: Double(t["BATTERY_HOT_C"]))
        }
        row(.charge, "Charge", r.charge, { Format.percent($0) }, Bands.charge(r.charge, power: r.power, t))
        row(.power, "Power", r.power, { $0.rawValue }, nil)
        row(.lid, "Lid", r.lid, { $0.rawValue }, nil)
        if let rise = r.lidRise, r.lid == .ok(.closed), r.power == .ok(.battery) {
            let value = "+\(Format.rise(rise.rise)) in \(Format.hoursMinutes(max(1, rise.seconds / 60)))"
            rows.append(ReadingRow(icon: .rise, label: "Lid warming", value: value, band: Bands.lidRise(rise, t), absent: false))
        }
        return rows
    }

    public static func fansView(_ report: FanReport?) -> FansView? {
        guard let report else { return nil }
        let rows = report.fans.map { fan -> FanRow in
            let value = fan.rpm.map { Format.rpm($0) } ?? "unread"
            let range = "\(fan.min) to \(fan.max) rpm"
            let word = fan.automatic ? Copy.Fans.automatic : (report.heldByLidguard ? "held" : "manual")
            let spoken = fan.automatic ? Copy.Fans.automatic
                : (report.heldByLidguard ? "held at \(fan.target ?? 0) rpm" : "set by another fan tool")
            return FanRow(id: fan.id, name: fan.name, value: value, range: range, automatic: fan.automatic, mode: word,
                          accessibilityLabel: "\(fan.name) fan, \(value), \(spoken), range \(range)")
        }
        let note: String
        if report.fans.isEmpty {
            note = Copy.Fans.noFans
        } else if !report.supported {
            note = report.note ?? Copy.Fans.unsupported
        } else if !report.enabled {
            note = Copy.Fans.controlOff
        } else {
            note = Copy.Fans.returnsNote
        }
        return FansView(rows: rows, controllable: report.controllable && !report.fans.isEmpty,
                        canTurnOn: report.supported && !report.enabled && !report.fans.isEmpty, note: note)
    }

    // MARK: refusals predicted from the readings

    /// The guard's `arm_block` predicted from the readings and thresholds in force, and the CLI's screen-lock check.
    /// The guard still decides; this only greys the switch and says why before the person tries.
    public static func predictedRefusal(_ s: Snapshot) -> String? {
        let r = s.readings, t = s.thresholds
        if !r.missing.isEmpty { return "unread" }
        if let level = r.thermal.value, [.heavy, .trapping, .sleeping].contains(level) { return "thermal-heavy" }
        if let c = r.batteryTemp.value, c >= Double(t["BATTERY_WARM_C"]) { return "battery-warm" }
        if r.power == .ok(.battery), let pct = r.charge.value, pct <= t["BATTERY_LOW_PCT"] { return "battery-low" }
        if t["REQUIRE_IMMEDIATE_LOCK"] == 1 {
            switch s.lock {
            case .immediate: break
            case .off: return "lock-off"
            case .delay: return "lock-delay"
            case .unknown: return "lock-unknown"
            }
        }
        return nil
    }

    public struct RefusalLine: Equatable {
        public var reason: String
        public var todo: String
        public var action: (label: String, action: MenuAction)?
        public static func == (a: RefusalLine, b: RefusalLine) -> Bool {
            a.reason == b.reason && a.todo == b.todo && a.action?.label == b.action?.label && a.action?.action == b.action?.action
        }
    }

    public static func refusalLine(_ key: String, _ s: Snapshot, values: [String: String] = [:]) -> RefusalLine {
        let r = s.readings, t = s.thresholds
        var fill: [String: String] = [
            "BATTERY_WARM_C": "\(t["BATTERY_WARM_C"])",
            "BATTERY_LOW_PCT": "\(t["BATTERY_LOW_PCT"])",
            "MAX_HOURS": "\(t["MAX_HOURS"])",
            "missing": Copy.missingWords(r.missing),
        ]
        if let level = r.thermal.value { fill["level"] = level.rawValue }
        if let c = r.batteryTemp.value { fill["temp"] = Format.temperature(c) }
        if let p = r.charge.value { fill["pct"] = Format.percent(p) }
        if case .delay(let seconds) = s.lock { fill["delay"] = Format.duration(seconds: seconds) }
        for (k, v) in values { fill[k] = v }
        guard let entry = Copy.refusals[key] else {
            return RefusalLine(reason: values["detail"] ?? "lidguard did not switch on.", todo: "Try again in a minute.", action: nil)
        }
        var action: (String, MenuAction)?
        if let label = entry.action {
            switch key {
            case "not-installed": action = (label, .installGuard)
            case "too-long": action = (label, .openSettings)
            default: action = (label, .openLockScreen)
            }
        }
        return RefusalLine(reason: Copy.fill(entry.reason, fill), todo: Copy.fill(entry.todo, fill), action: action)
    }

    // MARK: switch-off values

    /// The values a reason line names, from the contract's own values first, then the readings and thresholds.
    public static func reasonValues(_ off: OffEvent, _ s: Snapshot, _ input: FoldInput) -> [String: String] {
        let r = s.readings, t = s.thresholds
        var fill: [String: String] = [
            "at": Format.clock(off.at, zone: input.zone),
            "BATTERY_HOT_C": "\(t["BATTERY_HOT_C"])",
            "BATTERY_WARM_C": "\(t["BATTERY_WARM_C"])",
            "BATTERY_LOW_PCT": "\(t["BATTERY_LOW_PCT"])",
        ]
        if let level = r.thermal.value { fill["level"] = level.rawValue }
        if let c = r.batteryTemp.value { fill["temp"] = Format.temperature(c) }
        if let p = r.charge.value { fill["pct"] = Format.percent(p) }
        switch off.reason {
        case "thermal-heavy": fill["seconds"] = Format.duration(seconds: t["THERMAL_HEAVY_SECONDS"])
        case "battery-warm": fill["seconds"] = Format.duration(seconds: t["BATTERY_WARM_SECONDS"])
        case "unread": fill["seconds"] = Format.duration(seconds: t["UNREAD_SECONDS"])
        default: break
        }
        if !r.missing.isEmpty { fill["missing"] = Copy.missingWords(r.missing) }
        if let rise = r.lidRise {
            fill["rise"] = Format.rise(rise.rise)
            fill["minutes"] = Format.hoursMinutes(max(1, rise.seconds / 60))
        }
        if off.reason == "timer" {
            if let since = s.since {
                fill["length"] = Format.hoursMinutes(Int((off.at.timeIntervalSince(since) / 60).rounded()))
            } else if let asked = input.askedLength {
                fill["length"] = Format.hoursMinutes(Int((asked / 60).rounded()))
            } else {
                fill["length"] = "time"
            }
        }
        for (k, v) in off.values { fill[k] = v }
        return fill
    }

    // MARK: lengths and the drain

    static func drainLength(_ s: Snapshot, _ input: FoldInput) -> TimeInterval? {
        if let since = s.since, let until = s.until, until > since { return until.timeIntervalSince(since) }
        return input.askedLength
    }

    static func currentLength(_ s: Snapshot, _ input: FoldInput) -> Length? {
        guard s.on else { return nil }
        if s.mode == .indefinite || s.until == nil { return .untilOff }
        guard let length = drainLength(s, input) else { return nil }
        for h in [1, 2, 8] where abs(length - Double(h * 3600)) < 90 { return .hours(h) }
        return nil
    }

    // MARK: VoiceOver

    static func accessibility(_ v: MenuView, _ input: FoldInput) -> String {
        var s = "lidguard, " + v.header.lowercased().replacingOccurrences(of: "…", with: "")
        if v.key == .timed, case .document(let snap) = input.read, let until = snap.until {
            s += ", " + Format.spokenLeft(until.timeIntervalSince(input.now)) + " left"
        }
        if v.key == .tripped {
            s += ", " + Format.spoken(v.second).lowercased()
        }
        switch v.glyph.kind {
        case .heatWarning: s += ", thermal pressure warm"
        case .batteryWarning:
            if case .document(let snap) = input.read, let b = Bands.batteryTemp(snap.readings.batteryTemp, snap.thresholds), b == .warm || b == .hot {
                s += ", battery warm"
            } else {
                s += ", charge low"
            }
        case .cooling: s += ", cooling down"
        default: break
        }
        return s
    }
}

extension Copy {
    /// `{reason}` in the off-failed line: what the guard switched off for, as a noun.
    public static func reasonNoun(_ key: String) -> String {
        switch key {
        case "thermal-critical", "thermal-heavy": return "thermal pressure"
        case "battery-hot", "battery-warm": return "battery heat"
        case "battery-low": return "a low charge"
        case "lid-warming": return "a warming lid"
        case "unread": return "a reading it could not take"
        case "timer": return "the timer"
        case "asked": return "your switch-off"
        default: return key
        }
    }
}
