import Foundation

/// `lidguard history --json` as chart series: the thermal pressure band, the battery temperature, the charge, the fan
/// speeds, and the on, off and trip events to mark on them.
public struct HistorySeries: Equatable, Sendable {
    public struct Point: Equatable, Sendable, Identifiable {
        public var id: Int { Int(date.timeIntervalSince1970) }
        public var date: Date
        public var on: Bool
        public var thermal: ThermalLevel?
        public var batteryC: Double?
        public var chargePct: Int?
        /// The highest fan speed in the sample, for the one fan line.
        public var fanRPM: Int?
        public var fans: [Int?]

        public init(date: Date, on: Bool, thermal: ThermalLevel?, batteryC: Double?, chargePct: Int?, fanRPM: Int?, fans: [Int?]) {
            self.date = date
            self.on = on
            self.thermal = thermal
            self.batteryC = batteryC
            self.chargePct = chargePct
            self.fanRPM = fanRPM
            self.fans = fans
        }
    }

    public enum EventKind: String, Equatable, Sendable { case on, off, trip, refused, reset, fanManual, fanAuto }

    public struct Event: Equatable, Sendable, Identifiable {
        public var id: String { "\(Int(date.timeIntervalSince1970))-\(kind.rawValue)-\(reason ?? "")" }
        public var date: Date
        public var kind: EventKind
        public var reason: String?
        /// The words for a tooltip or VoiceOver, from the copy table.
        public var label: String

        public init(date: Date, kind: EventKind, reason: String?, label: String) {
            self.date = date
            self.kind = kind
            self.reason = reason
            self.label = label
        }
    }

    public enum Range: String, CaseIterable, Sendable, Identifiable {
        case hour = "1h", day = "24h", week = "7d"
        public var id: String { rawValue }
        /// `--since` and `--step` for the CLI: about 120 to 700 points whatever the range.
        public var arguments: (since: String, step: String) {
            switch self {
            case .hour: return ("1h", "raw")
            case .day: return ("24h", "5m")
            case .week: return ("7d", "15m")
            }
        }
        public var title: String {
            switch self {
            case .hour: return "1 h"
            case .day: return "24 h"
            case .week: return "7 d"
            }
        }
        public var seconds: TimeInterval {
            switch self {
            case .hour: return 3600
            case .day: return 86400
            case .week: return 7 * 86400
            }
        }
    }

    public var from: Date
    public var to: Date
    public var stepSeconds: Int
    public var points: [Point]
    public var events: [Event]
    public var trips: Int
    public var batteryMax: Double?
    public var fanCount: Int

    public init(from: Date, to: Date, stepSeconds: Int, points: [Point], events: [Event], trips: Int, batteryMax: Double?, fanCount: Int) {
        self.from = from
        self.to = to
        self.stepSeconds = stepSeconds
        self.points = points
        self.events = events
        self.trips = trips
        self.batteryMax = batteryMax
        self.fanCount = fanCount
    }

    public init(history h: Contract.History) {
        from = h.from
        to = h.to
        stepSeconds = h.step_s
        points = h.samples.map { s in
            let fans = s.fan_rpm ?? []
            return Point(date: Date(timeIntervalSince1970: TimeInterval(s.t)), on: s.on,
                         thermal: s.thermal.flatMap(ThermalLevel.init(rawValue:)), batteryC: s.battery_c, chargePct: s.charge_pct,
                         fanRPM: fans.compactMap { $0 }.max(), fans: fans)
        }
        events = h.events.compactMap { e in
            let date = Date(timeIntervalSince1970: TimeInterval(e.t))
            switch e.kind {
            case "on":
                return Event(date: date, kind: .on, reason: e.mode, label: e.mode == "timed" ? "Switched on with a timer" : "Switched on until switched off")
            case "off":
                let key = Snapshot.copyKey(offReason: e.reason ?? "")
                let trip = e.trip ?? Copy.tripReasons.contains(key)
                let short = Copy.reasons[key]?.short.map { Format.plain($0) }
                let label = trip ? "Switched off by the guard: \(e.detail ?? key)" : (short ?? "Switched off")
                return Event(date: date, kind: trip ? .trip : .off, reason: key, label: label)
            case "refused":
                return Event(date: date, kind: .refused, reason: e.reason, label: "Did not switch on: \(e.detail ?? e.reason ?? "")")
            case "reset":
                return Event(date: date, kind: .reset, reason: nil, label: "Sleep turned back on")
            case "fan":
                if e.mode == "manual" {
                    return Event(date: date, kind: .fanManual, reason: nil, label: "Fans held at \(e.rpm ?? 0) rpm")
                }
                return Event(date: date, kind: .fanAuto, reason: e.reason, label: "Fans back to Automatic")
            default:
                return nil
            }
        }
        trips = h.summary.trips
        batteryMax = h.summary.battery_c?.max
        fanCount = h.summary.fan_rpm.count
    }

    /// The on, off and trip events, the ones the charts mark.
    public var markedEvents: [Event] { events.filter { [.on, .off, .trip].contains($0.kind) } }

    /// Spans where lid-closed running was on, for the chart's shaded background.
    public var onSpans: [(start: Date, end: Date)] {
        var spans: [(Date, Date)] = []
        var start: Date?
        let step = TimeInterval(max(stepSeconds, 30))
        for p in points {
            if p.on, start == nil { start = p.date }
            if !p.on, let s = start {
                spans.append((s, p.date))
                start = nil
            }
        }
        if let s = start, let last = points.last { spans.append((s, last.date.addingTimeInterval(step))) }
        return spans
    }

    /// The band of a thermal level, for the chart's strip.
    public static func band(_ level: ThermalLevel?) -> Band {
        guard let level else { return .unread }
        return Bands.thermal(.ok(level)) ?? .unread
    }
}
