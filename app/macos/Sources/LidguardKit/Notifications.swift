import Foundation

/// What the app notifies, chosen from the status (lidguard-menubar.md, "Notifications"): one notification per
/// switch-off, never more. The guard stays quiet while the app runs, so this is the only one the person gets.
public struct NotificationSpec: Equatable, Sendable {
    public enum Category: String, Sendable { case trip, timer, fault, fiveMinutes = "five-minutes" }

    public var id: String
    public var title: String
    public var subtitle: String
    public var body: String
    public var level: Copy.NotifyLevel
    public var category: Category
    public var sound: Bool
}

public enum NotificationPlanner {
    /// A switch-off older than this when the app first sees it is history, not news.
    public static let freshFor: TimeInterval = 600

    /// The notification for a switch-off, or nil for those the copy table says send none.
    public static func forOff(_ off: OffEvent, _ s: Snapshot, zone: TimeZone = .current, askedLength: TimeInterval? = nil) -> NotificationSpec? {
        guard let entry = Copy.reasons[off.reason], entry.notify != .none, let short = entry.short else { return nil }
        let input = FoldInput(read: .document(s), now: off.at, askedLength: askedLength, zone: zone)
        let fill = Fold.reasonValues(off, s, input)
        let category: NotificationSpec.Category = entry.trip ? .trip : (off.reason == "timer" ? .timer : .fault)
        return NotificationSpec(id: "off-\(Int(off.at.timeIntervalSince1970))", title: Copy.offTitle,
                                subtitle: Format.plain(Copy.fill(short, fill)),
                                body: Format.plain(Copy.fill(entry.todo ?? "", fill)), level: entry.notify, category: category,
                                sound: entry.notify != .passive)
    }

    public struct Decision: Equatable, Sendable {
        public var notifications: [NotificationSpec]
        public var lastNotifiedOffAt: Date?
    }

    /// Decides what to send on a new read. `lastNotifiedOffAt` is the app's memory of the newest switch-off it has
    /// notified (or seen at its first read), so a relaunch never repeats one.
    public static func plan(previous: MenuView?, current: MenuView, snapshot: Snapshot?, lastNotifiedOffAt: Date?,
                            now: Date, zone: TimeZone = .current, askedLength: TimeInterval? = nil) -> Decision {
        var out: [NotificationSpec] = []
        var last = lastNotifiedOffAt
        if let s = snapshot, let off = s.lastOff {
            if last == nil {
                // the first read ever: remember, and say nothing about the past unless it just happened
                if now.timeIntervalSince(off.at) < 60, let spec = forOff(off, s, zone: zone, askedLength: askedLength) { out.append(spec) }
                last = off.at
            } else if let l = last, off.at > l {
                if now.timeIntervalSince(off.at) < freshFor, let spec = forOff(off, s, zone: zone, askedLength: askedLength) {
                    out.append(spec)
                }
                last = off.at
            }
        }
        // faults while on: once on the way in
        if let prev = previous, prev.key != current.key, prev.toggle.on || current.toggle.on {
            switch current.key {
            case .stale, .offFailed:
                out.append(NotificationSpec(id: "fault-\(current.key.rawValue)-\(Int(now.timeIntervalSince1970))", title: current.header,
                                            subtitle: Format.plain(current.second), body: "", level: .active, category: .fault, sound: true))
            default: break
            }
        }
        return Decision(notifications: out, lastNotifiedOffAt: last)
    }

    /// The opt-in five-minutes-left notification.
    public static func fiveMinutesLeft(until: Date, zone: TimeZone = .current) -> NotificationSpec {
        NotificationSpec(id: "five-\(Int(until.timeIntervalSince1970))", title: "lidguard", subtitle: "5 min left",
                         body: "Closing the lid sleeps the Mac at \(Format.clock(until, zone: zone)).", level: .passive,
                         category: .fiveMinutes, sound: false)
    }
}
