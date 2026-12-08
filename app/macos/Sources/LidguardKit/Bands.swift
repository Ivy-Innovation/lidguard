import Foundation

/// The safety colour scale: four bands, each a colour (a named colour in the asset catalogue), a word and a shape
/// (lidguard-design-language.md, "The safety colour scale"). A reading the Mac does not have has no band.
public enum Band: String, CaseIterable, Sendable {
    case normal, warm, hot, unread

    /// The named colour in the asset catalogue.
    public var colourName: String { "band-\(rawValue)" }
    /// The word that carries the band without colour.
    public var word: String { rawValue }
}

/// Which band a reading is in, from the thresholds in force, never from constants (the table "Which band a reading is
/// in"). Each function takes the reading as the guard reported it.
public enum Bands {
    public static func thermal(_ r: Reading<ThermalLevel>) -> Band? {
        switch r {
        case .absent: return nil
        case .unread: return .unread
        case .ok(let level):
            switch level {
            case .nominal: return .normal
            case .moderate: return .warm
            case .heavy, .trapping, .sleeping: return .hot
            }
        }
    }

    public static func batteryTemp(_ r: Reading<Double>, _ t: Thresholds) -> Band? {
        switch r {
        case .absent: return nil
        case .unread: return .unread
        case .ok(let c):
            let warm = Double(t["BATTERY_WARM_C"])
            if c >= warm { return .hot }
            if c >= warm - 4 { return .warm }
            return .normal
        }
    }

    public static func charge(_ r: Reading<Int>, power: Reading<PowerSource>, _ t: Thresholds) -> Band? {
        switch r {
        case .absent: return nil
        case .unread: return .unread
        case .ok(let pct):
            guard power == .ok(.battery) else { return .normal }
            let floor = t["BATTERY_LOW_PCT"]
            if pct <= floor { return .hot }
            if pct <= floor + 10 { return .warm }
            return .normal
        }
    }

    public static func lidRise(_ r: LidRise, _ t: Thresholds) -> Band {
        let limit = Double(t["LID_RISE_C"])
        if r.rise >= limit { return .hot }
        if r.rise >= limit / 2 { return .warm }
        return .normal
    }
}
