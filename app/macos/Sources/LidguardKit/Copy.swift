import Foundation

/// Every word the app shows for a state, a switch-off, a refusal or a command, keyed as in the design language's copy
/// tables (lidguard-design-language.md, "Copy"). Templates keep their placeholders in braces; `fill` puts the values
/// from `lidguard-status/1` in. Nothing else in the app writes a sentence a person reads about lidguard's state.
public enum Copy {
    public struct Entry: Equatable, Sendable {
        public var header: String?
        public var short: String?
        public var reason: String
        public var todo: String?
        public var notify: NotifyLevel
        public var trip: Bool
    }

    public enum NotifyLevel: String, Sendable { case timeSensitive = "time-sensitive", active, passive, none }

    // MARK: states

    public static let states: [String: (header: String, second: String)] = [
        "off": ("Off", "Closing the lid sleeps the Mac."),
        "on.indefinite": ("On until you switch it off", "Closing the lid keeps the Mac running. It ends at the next restart."),
        "on.timed": ("On until {until}", "{left} left. Closing the lid keeps the Mac running."),
        "on.lid-closed": ("On, lid closed", "The display is off and the screen is locked."),
        "working.on": ("Switching on…", ""),
        "working.off": ("Switching off…", ""),
        "unknown": ("Reading status…", ""),
        "not-installed": ("Guard not installed", "lidguard cannot switch on without its guard. Install it once with your admin password; with passwordless, that is the last time."),
        "stale": ("Guard not responding", "Its last check was {age} ago. Repair the guard, and switch off if the lid will be closed."),
        "off-failed": ("Could not switch off", "The guard switched off for {reason} but sleep still reads disabled. It tries again every 30 s."),
        "cli-missing": ("lidguard command not found", "Install it with Homebrew from the {tap} tap, then open this app again."),
        "cli-unreadable": ("Status unreadable", "`lidguard status --json` gave output this app does not understand. Update lidguard and this app to the same release."),
        "cli-timeout": ("lidguard did not answer", "`lidguard status` took longer than 10 s. The guard keeps working without the app."),
        "blocked": ("", "Not available now. {refusal}"),
        "passwordless-lost": ("Password needed", "Passwordless is on, but sudo asked for a password, so this time macOS asks instead. Turn passwordless on again in Settings."),
        "sleep-outside": ("Sleep is off outside lidguard", "Something other than lidguard turned sleep off. The guard turns it back on within 30 s."),
        // the revamp's states: a reading running warm while on (the header gains runningWarm), and cooling after a
        // switch-off for heat
        "warm.thermal": ("", "Thermal pressure is {level}. The guard switches off if it stays Heavy for {seconds}."),
        "warm.battery": ("", "The battery is at {temp}. The guard switches off at {BATTERY_HOT_C} °C, or after {seconds} at {BATTERY_WARM_C} °C or more."),
        "warm.charge": ("", "The charge is {pct} on battery. The guard switches off at {BATTERY_LOW_PCT}%."),
        "cooling.battery": ("Off, cooling down", "Closing the lid sleeps the Mac. Switching on waits until the battery is under {BATTERY_WARM_C} °C."),
        "cooling.thermal": ("Off, cooling down", "Closing the lid sleeps the Mac. Switching on waits until thermal pressure is back to Nominal."),
    ]

    /// Under "Update the guard…": the guard is another release than the command.
    public static let guardVersionNote = "The guard is {guard} and lidguard is {version}. Updating asks for your admin password once."

    /// Added to the header while a reading runs warm.
    public static let runningWarm = ", running warm"

    /// The do line for the fault states that have one as words rather than as an action.
    public static let offFailedTodo = "Open the lid, or run `sudo pmset -a disablesleep 0` in Terminal."

    /// The published tap. The repository is its own tap, so `brew tap` needs its URL.
    public static let tap = "Ivy-Innovation/lidguard"
    public static let tapURL = "https://github.com/Ivy-Innovation/lidguard"
    /// The command that installs the lidguard formula from a fresh Homebrew.
    public static let installCommand = "brew tap \(tap) \(tapURL) && brew trust \(tap.lowercased()) && brew install lidguard"

    // MARK: switch-off reasons

    public static let offTitle = "lidguard switched off"

    public static let reasons: [String: Entry] = [
        "thermal-critical": Entry(short: "Thermal pressure {level}", reason: "Thermal pressure reached {level}, so lidguard switched off at once.",
                                  todo: "Open the lid and let the Mac cool on a hard surface before you switch on again.", notify: .timeSensitive, trip: true),
        "battery-hot": Entry(short: "Battery at {temp}", reason: "The battery reached {temp} (limit {BATTERY_HOT_C} °C).",
                             todo: "Open the lid and move the Mac somewhere cooler. Switch on again once the battery is under {BATTERY_WARM_C} °C.", notify: .timeSensitive, trip: true),
        "battery-low": Entry(short: "Charge {pct} on battery", reason: "The charge fell to {pct} on battery (floor {BATTERY_LOW_PCT}%).",
                             todo: "Plug in the charger, then switch on again.", notify: .timeSensitive, trip: true),
        "thermal-heavy": Entry(short: "Thermal pressure Heavy for {seconds}", reason: "Thermal pressure stayed Heavy for {seconds}.",
                               todo: "Quit heavy work or open the lid for airflow, then switch on again.", notify: .timeSensitive, trip: true),
        "battery-warm": Entry(short: "Battery warm for {seconds}", reason: "The battery stayed at {BATTERY_WARM_C} °C or more for {seconds}.",
                              todo: "Open the lid and let it cool. Switch on again once the battery is under {BATTERY_WARM_C} °C.", notify: .timeSensitive, trip: true),
        "lid-warming": Entry(short: "Battery warmed {rise} with the lid closed", reason: "With the lid closed on battery, the battery warmed {rise} in {minutes}, as it does in a bag.",
                             todo: "Take the Mac out of any bag or sleeve and let it cool before you switch on again.", notify: .timeSensitive, trip: true),
        "unread": Entry(short: "Could not read {missing}", reason: "lidguard could not read {missing} for {seconds}, so it switched off rather than run blind.",
                        todo: "Switch on again. If it happens again, run `lidguard status` in Terminal and include it in a report.", notify: .timeSensitive, trip: true),
        "timer": Entry(short: "Timer ended", reason: "The {length} you asked for ended at {at}.",
                       todo: "Closing the lid sleeps the Mac again. Switch on again if you need more time.", notify: .passive, trip: false),
        "asked": Entry(short: nil, reason: "You switched it off at {at}.", todo: nil, notify: .none, trip: false),
        "restarted": Entry(short: nil, reason: "The Mac restarted at {at}, which ends \"until you switch it off\".",
                           todo: "Switch on again if you still need it.", notify: .none, trip: false),
        "sleep-enabled-outside": Entry(short: "Sleep turned back on outside lidguard", reason: "Something outside lidguard turned sleep back on, so lidguard is off.",
                                       todo: "Use lidguard to switch on again.", notify: .none, trip: false),
        "reset": Entry(short: "Sleep turned back on", reason: "Sleep was off without lidguard asking for it, so the guard turned it back on.",
                       todo: "If you used `pmset` yourself, use lidguard instead.", notify: .active, trip: false),
        "reaped": Entry(short: "Guard stopped answering", reason: "The guard stopped answering for {seconds}, so the reaper switched off.",
                        todo: "Repair the guard, then switch on again.", notify: .active, trip: false),
    ]

    /// The seven safety rules: the only reasons that put the exclamation mark on the icon.
    public static let tripReasons: Set<String> = ["thermal-critical", "battery-hot", "battery-low", "thermal-heavy", "battery-warm", "lid-warming", "unread"]

    /// `{missing}` in words.
    public static let readingNames: [String: String] = [
        "thermal-pressure": "the thermal pressure",
        "battery-temperature": "the battery temperature",
        "charge": "the charge",
        "lid": "the lid",
        "power-source": "the power source",
        "sleep-setting": "the sleep setting",
    ]

    // MARK: refusals

    public static let refusedHeader = "Did not switch on"

    public struct Refusal: Equatable, Sendable {
        public var reason: String
        public var todo: String
        public var action: String?
    }

    public static let refusals: [String: Refusal] = [
        "not-installed": Refusal(reason: "The guard is not installed.", todo: "Install it once with your admin password.", action: "Install guard…"),
        "lock-delay": Refusal(reason: "The screen locks {delay} after the display turns off, so the Mac would stay unlocked that long with the lid closed.",
                              todo: "Set the screen lock to Immediately.", action: "Open Lock Screen settings"),
        "lock-off": Refusal(reason: "The screen lock is off, so anyone opening the lid would find your session unlocked.",
                            todo: "Turn on \u{201C}Require password\u{201D} and set it to Immediately.", action: "Open Lock Screen settings"),
        "lock-unknown": Refusal(reason: "The screen lock setting could not be read.", todo: "Check Lock Screen settings, then try again.", action: "Open Lock Screen settings"),
        "thermal-heavy": Refusal(reason: "Thermal pressure is {level}.", todo: "Wait until it is Nominal or Moderate, then try again.", action: nil),
        "battery-warm": Refusal(reason: "The battery is at {temp} (warm mark {BATTERY_WARM_C} °C).", todo: "Let it cool under {BATTERY_WARM_C} °C, then try again.", action: nil),
        "battery-low": Refusal(reason: "The charge is {pct} on battery (floor {BATTERY_LOW_PCT}%).", todo: "Plug in the charger, then try again.", action: nil),
        "unread": Refusal(reason: "lidguard cannot read {missing}.", todo: "Try again in a minute. If it persists, run `lidguard status` in Terminal.", action: nil),
        "too-long": Refusal(reason: "The longest time is {MAX_HOURS} h.", todo: "Choose a shorter time, or raise the limit in Settings.", action: "Settings…"),
        "no-boot-session": Refusal(reason: "The Mac's boot session could not be read, so \"until you switch it off\" could outlast a restart.",
                                   todo: "Choose a length instead.", action: nil),
    ]

    // MARK: commands and headers

    public enum Command {
        public static let updateGuard = "Update the guard…"
        public static let on1h = "Switch on for 1 h"
        public static let on2h = "Switch on for 2 h"
        public static let on8h = "Switch on for 8 h"
        public static let onUntilOff = "Switch on until I switch it off"
        public static let off = "Switch off"
        public static let openLog = "Open log"
        public static let settings = "Settings…"
        public static let installGuard = "Install guard…"
        public static let repairGuard = "Repair guard"
        public static let turnOnPasswordless = "Turn on passwordless…"
        public static let uninstall = "Uninstall lidguard…"
        public static let quit = "Quit lidguard"
        public static let dismiss = "Dismiss"
        public static let copyCommand = "Copy command"
        public static let openLockScreen = "Open Lock Screen settings"
        public static let history = "History…"
    }

    public enum Section {
        public static let readings = "Readings"
        public static let keepRunning = "Keep running with the lid closed"
        public static let lastSwitchOff = "Last switch-off"
        public static let guardSection = "Guard"
        public static let fans = "Fans"
        public static let lastHour = "Last hour"
    }

    /// The one sentence the README opens with, in the same words.
    public static let safetyLine = "Never put the Mac in a bag or a closed space while lidguard is on."

    public static let quitHelpWhileOn = "lidguard stays on and the guard keeps watching after you quit"

    // MARK: fans (added for 0.2.0, in the same voice)

    public enum Fans {
        public static let unsupported = "Fan control is not available on this Mac. lidguard shows the fans' speeds only."
        public static let noFans = "This Mac has no fans lidguard can read."
        public static let controlOff = "Fan control is off in lidguard's configuration, so the speeds are shown only."
        public static let automatic = "Automatic"
        public static let returnsNote = "The guard returns the fans to Automatic on any switch-off by the guard, when you switch off, on heat, and when this app quits. A hold also ends by itself after {minutes} unless the app renews it."
        public static let setSpeed = "Hold at"
        public static let oneControl = "lidguard holds every fan at one speed, each within its own range."
        /// The switch in Settings, its warning (the README's, in one line) and the menu's way to it.
        public static let controlSwitch = "Fan control"
        public static let controlWarning = "A fan held low while the Mac works hard lets it run hotter than macOS would allow; a fan held high is loud and wears faster."
        public static let controlDone = "Fan control is on. Hold a speed from the Fans section of the menu."
        public static let controlUndone = "Fan control is off. The guard gives the fans back to macOS."
        public static let turnOn = "Turn on fan control…"
    }

    // MARK: history

    public enum History {
        public static let title = "History"
        public static let thermal = "Thermal pressure"
        public static let battery = "Battery temperature"
        public static let charge = "Charge"
        public static let fan = "Fan speed"
        public static let empty = "No history yet. The guard records a sample on every pass."
        public static let unavailable = "This lidguard has no history. Update lidguard to the release this app was built with."
        public static let on = "On"
        public static let off = "Off"
        public static let trip = "Switched off by the guard"
    }

    // MARK: filling placeholders

    /// Replaces each `{name}` with its value. A placeholder with no value is left in place, so a missing field shows
    /// in review instead of being silently dropped.
    public static func fill(_ template: String, _ values: [String: String]) -> String {
        var out = template
        for (key, value) in values {
            out = out.replacingOccurrences(of: "{\(key)}", with: value)
        }
        return out
    }

    /// `{missing}` from the guard's names (`battery-temperature charge`), joined with "and".
    public static func missingWords(_ names: [String]) -> String {
        let words = names.map { readingNames[$0] ?? $0 }
        switch words.count {
        case 0: return "a reading"
        case 1: return words[0]
        default: return words.dropLast().joined(separator: ", ") + " and " + words.last!
        }
    }
}
