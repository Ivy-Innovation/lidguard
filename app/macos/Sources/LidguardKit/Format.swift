import Foundation

/// The units rule of the design language: `45.3 °C` (one decimal for a reading, none for a limit, a space before
/// `°C`), `15%`, durations as `90 s`, `8 min`, `1 h 42 min`, the menu bar's countdown as `1:42`, times on the 24-hour
/// clock (16:40), dates as 7 Dec.
public enum Format {
    public static func temperature(_ c: Double) -> String {
        String(format: "%.1f °C", locale: Locale(identifier: "en_GB"), c)
    }

    public static func limit(_ c: Int) -> String { "\(c) °C" }

    public static func percent(_ p: Int) -> String { "\(p)%" }

    public static func rise(_ c: Double) -> String {
        String(format: "%.1f °C", locale: Locale(identifier: "en_GB"), c)
    }

    /// A span the guard measured: under two minutes in seconds (`90 s`), then minutes (`8 min`), then hours and
    /// minutes (`1 h 42 min`).
    public static func duration(seconds: Int) -> String {
        if seconds < 120 { return "\(max(0, seconds)) s" }
        let minutes = seconds / 60
        return hoursMinutes(minutes)
    }

    /// Whole minutes as `42 min`, `2 h` or `1 h 42 min`.
    public static func hoursMinutes(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        if m == 0 { return "\(h) h" }
        return "\(h) h \(m) min"
    }

    /// Time left, rounded up to the minute, as words (`1 h 42 min`).
    public static func left(_ seconds: TimeInterval) -> String {
        hoursMinutes(Int((max(0, seconds) / 60).rounded(.up)))
    }

    /// Time left for the menu bar and the Dock plate (`1:42`).
    public static func countdown(_ seconds: TimeInterval) -> String {
        let m = Int((max(0, seconds) / 60).rounded(.up))
        return String(format: "%d:%02d", m / 60, m % 60)
    }

    /// The age of the guard's last check, for "Checked 4 s ago" and "Its last check was 3 min ago".
    public static func age(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min" }
        return hoursMinutes(s / 60)
    }

    static func clockFormatter(_ format: String, _ zone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = zone
        f.dateFormat = format
        return f
    }

    public static func clock(_ date: Date, zone: TimeZone = .current) -> String {
        clockFormatter("HH:mm", zone).string(from: date)
    }

    public static func day(_ date: Date, zone: TimeZone = .current) -> String {
        clockFormatter("d MMM", zone).string(from: date)
    }

    /// Spoken form of a countdown for VoiceOver: "1 hour 42 minutes".
    public static func spokenLeft(_ seconds: TimeInterval) -> String {
        let total = Int((max(0, seconds) / 60).rounded(.up))
        let h = total / 60, m = total % 60
        var parts: [String] = []
        if h > 0 { parts.append(h == 1 ? "1 hour" : "\(h) hours") }
        if m > 0 || h == 0 { parts.append(m == 1 ? "1 minute" : "\(m) minutes") }
        return parts.joined(separator: " ")
    }

    /// Spoken form of a value for VoiceOver ("39.8 degrees Celsius").
    public static func spoken(_ value: String) -> String {
        value.replacingOccurrences(of: " °C", with: " degrees Celsius")
    }

    public static func rpm(_ rpm: Int) -> String { "\(rpm) rpm" }

    /// Removes the backticks the copy table uses for code, for surfaces that cannot show it (notifications).
    public static func plain(_ s: String) -> String { s.replacingOccurrences(of: "`", with: "") }
}
