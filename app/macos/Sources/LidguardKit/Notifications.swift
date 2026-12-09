import CoreGraphics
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
    /// The small picture beside the words: the rule's pixel icon on the night tile.
    public var art: NotificationArt = .fault
}

/// The pixel attachment a notification carries, one per kind of switch-off, drawn from the shared sprites on the
/// landing page's night tile (64 pt, whole points per pixel).
public enum NotificationArt: String, CaseIterable, Sendable {
    case heat, battery, bag, charge, sensor, timer, fault

    /// The art for a switch-off reason (the copy table's keys).
    public static func forReason(_ reason: String) -> NotificationArt {
        switch reason {
        case "thermal-critical", "thermal-heavy": return .heat
        case "battery-hot", "battery-warm": return .battery
        case "lid-warming": return .bag
        case "battery-low": return .charge
        case "unread": return .sensor
        case "timer": return .timer
        default: return .fault
        }
    }

    /// The sprite and its scale: a 12-pixel rule icon at 4, or the guard (in greys, for a fault) at 3.
    public var sprite: (name: String, scale: Int) {
        switch self {
        case .heat: return ("rule-heat", 4)
        case .battery: return ("rule-hotbatt", 4)
        case .bag: return ("rule-bag", 4)
        case .charge: return ("rule-lowbatt", 4)
        case .sensor: return ("rule-sensor", 4)
        case .timer: return ("rule-timer", 4)
        case .fault: return ("mascot", 3)
        }
    }

    /// The art as a PNG, 64 pt at `scale` pixels per point: a night tile with the sprite centred on whole pixels.
    public func png(scale: Int = 2) -> Data? {
        let size = 64 * scale
        guard let ctx = PixelSprite.bitmap(width: size, height: size) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(size))
        ctx.scaleBy(x: 1, y: -1)
        let tile = CGRect(x: 0, y: 0, width: size, height: size)
        ctx.addPath(CGPath(roundedRect: tile, cornerWidth: CGFloat(14 * scale), cornerHeight: CGFloat(14 * scale), transform: nil))
        ctx.setFillColor(PixelPalette.colour(0x0E1330))
        ctx.fillPath()
        let s = PixelSprite.named(sprite.name), k = sprite.scale * scale
        let origin = CGPoint(x: (size - s.width * k) / 2, y: (size - s.height * k) / 2)
        s.draw(in: ctx, origin: origin, scale: CGFloat(k), colours: self == .fault ? PixelPalette.grey : PixelPalette.dark)
        return ctx.makeImage().flatMap(PixelSprite.encode)
    }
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
                                sound: entry.notify != .passive, art: NotificationArt.forReason(off.reason))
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
                                            subtitle: Format.plain(current.second), body: "", level: .active, category: .fault, sound: true,
                                            art: .fault))
            default: break
            }
        }
        return Decision(notifications: out, lastNotifiedOffAt: last)
    }

    /// The opt-in five-minutes-left notification.
    public static func fiveMinutesLeft(until: Date, zone: TimeZone = .current) -> NotificationSpec {
        NotificationSpec(id: "five-\(Int(until.timeIntervalSince1970))", title: "lidguard", subtitle: "5 min left",
                         body: "Closing the lid sleeps the Mac at \(Format.clock(until, zone: zone)).", level: .passive,
                         category: .fiveMinutes, sound: false, art: .timer)
    }
}
