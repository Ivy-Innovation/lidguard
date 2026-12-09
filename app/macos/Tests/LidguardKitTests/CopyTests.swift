import XCTest
@testable import LidguardKit

/// The copy table, held to the design language's own tables (lidguard-design-language.md, "Copy"), string for string.
/// The strings below are pasted from the document, not from Copy.swift, so a drift in either shows here.
final class CopyTests: XCTestCase {
    func testStates() {
        let design: [String: (String, String)] = [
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
            "passwordless-lost": ("Password needed", "Passwordless is on, but sudo asked for a password, so this time macOS asks instead. Turn passwordless on again in Settings."),
            "sleep-outside": ("Sleep is off outside lidguard", "Something other than lidguard turned sleep off. The guard turns it back on within 30 s."),
            // the revamp's (lidguard-app-revamp.md): a reading running warm while on, and cooling after a switch-off
            "warm.thermal": ("", "Thermal pressure is {level}. The guard switches off if it stays Heavy for {seconds}."),
            "warm.battery": ("", "The battery is at {temp}. The guard switches off at {BATTERY_HOT_C} °C, or after {seconds} at {BATTERY_WARM_C} °C or more."),
            "warm.charge": ("", "The charge is {pct} on battery. The guard switches off at {BATTERY_LOW_PCT}%."),
            "cooling.battery": ("Off, cooling down", "Closing the lid sleeps the Mac. Switching on waits until the battery is under {BATTERY_WARM_C} °C."),
            "cooling.thermal": ("Off, cooling down", "Closing the lid sleeps the Mac. Switching on waits until thermal pressure is back to Nominal."),
        ]
        XCTAssertEqual(Copy.runningWarm, ", running warm")
        for (key, words) in design {
            XCTAssertEqual(Copy.states[key]?.header, words.0, key)
            XCTAssertEqual(Copy.states[key]?.second, words.1, key)
        }
        XCTAssertEqual(Copy.states["blocked"]?.second, "Not available now. {refusal}")
    }

    func testSwitchOffReasons() {
        let design: [String: (String?, String, String?)] = [
            "thermal-critical": ("Thermal pressure {level}", "Thermal pressure reached {level}, so lidguard switched off at once.", "Open the lid and let the Mac cool on a hard surface before you switch on again."),
            "battery-hot": ("Battery at {temp}", "The battery reached {temp} (limit {BATTERY_HOT_C} °C).", "Open the lid and move the Mac somewhere cooler. Switch on again once the battery is under {BATTERY_WARM_C} °C."),
            "battery-low": ("Charge {pct} on battery", "The charge fell to {pct} on battery (floor {BATTERY_LOW_PCT}%).", "Plug in the charger, then switch on again."),
            "thermal-heavy": ("Thermal pressure Heavy for {seconds}", "Thermal pressure stayed Heavy for {seconds}.", "Quit heavy work or open the lid for airflow, then switch on again."),
            "battery-warm": ("Battery warm for {seconds}", "The battery stayed at {BATTERY_WARM_C} °C or more for {seconds}.", "Open the lid and let it cool. Switch on again once the battery is under {BATTERY_WARM_C} °C."),
            "lid-warming": ("Battery warmed {rise} with the lid closed", "With the lid closed on battery, the battery warmed {rise} in {minutes}, as it does in a bag.", "Take the Mac out of any bag or sleeve and let it cool before you switch on again."),
            "unread": ("Could not read {missing}", "lidguard could not read {missing} for {seconds}, so it switched off rather than run blind.", "Switch on again. If it happens again, run `lidguard status` in Terminal and include it in a report."),
            "timer": ("Timer ended", "The {length} you asked for ended at {at}.", "Closing the lid sleeps the Mac again. Switch on again if you need more time."),
            "asked": (nil, "You switched it off at {at}.", nil),
            "restarted": (nil, "The Mac restarted at {at}, which ends \"until you switch it off\".", "Switch on again if you still need it."),
            "sleep-enabled-outside": ("Sleep turned back on outside lidguard", "Something outside lidguard turned sleep back on, so lidguard is off.", "Use lidguard to switch on again."),
            "reset": ("Sleep turned back on", "Sleep was off without lidguard asking for it, so the guard turned it back on.", "If you used `pmset` yourself, use lidguard instead."),
            "reaped": ("Guard stopped answering", "The guard stopped answering for {seconds}, so the reaper switched off.", "Repair the guard, then switch on again."),
        ]
        XCTAssertEqual(Set(Copy.reasons.keys), Set(design.keys))
        for (key, words) in design {
            let e = Copy.reasons[key]!
            XCTAssertEqual(e.short, words.0, key)
            XCTAssertEqual(e.reason, words.1, key)
            XCTAssertEqual(e.todo, words.2, key)
        }
        XCTAssertEqual(Copy.offTitle, "lidguard switched off")
    }

    func testNotificationLevels() {
        for key in Copy.tripReasons {
            XCTAssertEqual(Copy.reasons[key]?.notify, .timeSensitive, key)
            XCTAssertEqual(Copy.reasons[key]?.trip, true, key)
        }
        XCTAssertEqual(Copy.reasons["timer"]?.notify, .passive)
        for key in ["asked", "restarted", "sleep-enabled-outside"] { XCTAssertEqual(Copy.reasons[key]?.notify, Copy.NotifyLevel.none, key) }
        for key in ["reset", "reaped"] { XCTAssertEqual(Copy.reasons[key]?.notify, .active, key) }
        XCTAssertEqual(Copy.reasons.values.filter(\.trip).count, 7)
    }

    func testRefusals() {
        let design: [String: (String, String, String?)] = [
            "not-installed": ("The guard is not installed.", "Install it once with your admin password.", "Install guard…"),
            "lock-delay": ("The screen locks {delay} after the display turns off, so the Mac would stay unlocked that long with the lid closed.", "Set the screen lock to Immediately.", "Open Lock Screen settings"),
            "lock-off": ("The screen lock is off, so anyone opening the lid would find your session unlocked.", "Turn on \u{201C}Require password\u{201D} and set it to Immediately.", "Open Lock Screen settings"),
            "lock-unknown": ("The screen lock setting could not be read.", "Check Lock Screen settings, then try again.", "Open Lock Screen settings"),
            "thermal-heavy": ("Thermal pressure is {level}.", "Wait until it is Nominal or Moderate, then try again.", nil),
            "battery-warm": ("The battery is at {temp} (warm mark {BATTERY_WARM_C} °C).", "Let it cool under {BATTERY_WARM_C} °C, then try again.", nil),
            "battery-low": ("The charge is {pct} on battery (floor {BATTERY_LOW_PCT}%).", "Plug in the charger, then try again.", nil),
            "unread": ("lidguard cannot read {missing}.", "Try again in a minute. If it persists, run `lidguard status` in Terminal.", nil),
            "too-long": ("The longest time is {MAX_HOURS} h.", "Choose a shorter time, or raise the limit in Settings.", "Settings…"),
            "no-boot-session": ("The Mac's boot session could not be read, so \"until you switch it off\" could outlast a restart.", "Choose a length instead.", nil),
        ]
        XCTAssertEqual(Set(Copy.refusals.keys), Set(design.keys))
        for (key, words) in design {
            XCTAssertEqual(Copy.refusals[key], Copy.Refusal(reason: words.0, todo: words.1, action: words.2), key)
        }
        XCTAssertEqual(Copy.refusedHeader, "Did not switch on")
    }

    func testCommandsAndSections() {
        XCTAssertEqual([Copy.Command.on1h, Copy.Command.on2h, Copy.Command.on8h, Copy.Command.onUntilOff, Copy.Command.off,
                        Copy.Command.openLog, Copy.Command.settings, Copy.Command.installGuard, Copy.Command.repairGuard,
                        Copy.Command.turnOnPasswordless, Copy.Command.uninstall, Copy.Command.quit],
                       ["Switch on for 1 h", "Switch on for 2 h", "Switch on for 8 h", "Switch on until I switch it off", "Switch off",
                        "Open log", "Settings…", "Install guard…", "Repair guard", "Turn on passwordless…", "Uninstall lidguard…",
                        "Quit lidguard"])
        XCTAssertEqual([Copy.Section.readings, Copy.Section.keepRunning, Copy.Section.lastSwitchOff],
                       ["Readings", "Keep running with the lid closed", "Last switch-off"])
        XCTAssertEqual(Copy.safetyLine, "Never put the Mac in a bag or a closed space while lidguard is on.")
    }

    /// The copy rules: no em dash, no exclamation mark, every switch-off with a do line, every placeholder known,
    /// the one-character ellipsis.
    func testCopyRules() {
        var all: [String] = [Copy.safetyLine, Copy.offFailedTodo, Copy.quitHelpWhileOn, Copy.refusedHeader, Copy.offTitle,
                             Copy.Fans.unsupported, Copy.Fans.noFans, Copy.Fans.controlOff, Copy.Fans.returnsNote, Copy.Fans.oneControl,
                             Copy.Fans.controlSwitch, Copy.Fans.controlWarning, Copy.Fans.controlDone, Copy.Fans.controlUndone, Copy.Fans.turnOn,
                             Copy.History.empty, Copy.History.unavailable]
        for (_, v) in Copy.states { all += [v.header, v.second] }
        for (_, e) in Copy.reasons { all += [e.short, e.reason, e.todo].compactMap { $0 } }
        for (_, r) in Copy.refusals { all += [r.reason, r.todo, r.action].compactMap { $0 } }
        let known: Set<String> = ["until", "left", "age", "reason", "tap", "refusal", "level", "temp", "pct", "seconds", "rise", "minutes",
                                  "missing", "length", "at", "delay", "BATTERY_HOT_C", "BATTERY_WARM_C", "BATTERY_LOW_PCT", "MAX_HOURS"]
        let placeholder = try! NSRegularExpression(pattern: #"\{([A-Za-z_]+)\}"#)
        for s in all {
            XCTAssertFalse(s.contains("\u{2014}"), "em dash in: \(s)")
            XCTAssertFalse(s.contains("!"), "exclamation mark in: \(s)")
            XCTAssertFalse(s.contains("..."), "three dots for an ellipsis in: \(s)")
            for m in placeholder.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                let name = String(s[Range(m.range(at: 1), in: s)!])
                XCTAssertTrue(known.contains(name), "unknown placeholder {\(name)} in: \(s)")
            }
            for word in ["danger", "warning", "oops", "critical error", "enable", "activate", "disarm"] {
                XCTAssertNil(s.lowercased().range(of: "\\b\(word)\\b", options: .regularExpression), "\(word) in: \(s)")
            }
        }
        for key in Copy.tripReasons { XCTAssertNotNil(Copy.reasons[key]?.todo, key) }
    }

    func testFillAndMissing() {
        XCTAssertEqual(Copy.fill("The battery reached {temp} (limit {BATTERY_HOT_C} °C).", ["temp": "45.3 °C", "BATTERY_HOT_C": "45"]),
                       "The battery reached 45.3 °C (limit 45 °C).")
        XCTAssertEqual(Copy.fill("Left {nope}", [:]), "Left {nope}", "a missing value stays visible")
        XCTAssertEqual(Copy.missingWords(["battery-temperature"]), "the battery temperature")
        XCTAssertEqual(Copy.missingWords(["thermal-pressure", "lid"]), "the thermal pressure and the lid")
        XCTAssertEqual(Copy.missingWords(["charge", "lid", "power-source"]), "the charge, the lid and the power source")
    }

    func testUnits() {
        XCTAssertEqual(Format.temperature(45.3), "45.3 °C")
        XCTAssertEqual(Format.temperature(29.84), "29.8 °C")
        XCTAssertEqual(Format.limit(45), "45 °C")
        XCTAssertEqual(Format.percent(15), "15%")
        XCTAssertEqual(Format.duration(seconds: 90), "90 s")
        XCTAssertEqual(Format.duration(seconds: 480), "8 min")
        XCTAssertEqual(Format.duration(seconds: 6120), "1 h 42 min")
        XCTAssertEqual(Format.left(6120), "1 h 42 min")
        XCTAssertEqual(Format.left(7200), "2 h")
        XCTAssertEqual(Format.left(61), "2 min")
        XCTAssertEqual(Format.countdown(6120), "1:42")
        XCTAssertEqual(Format.countdown(59), "0:01")
        XCTAssertEqual(Format.clock(at("2026-12-07T16:40:00Z"), zone: utc), "16:40")
        XCTAssertEqual(Format.day(at("2026-12-07T16:40:00Z"), zone: utc), "7 Dec")
        XCTAssertEqual(Format.spokenLeft(6120), "1 hour 42 minutes")
        XCTAssertEqual(Format.spoken("39.8 °C"), "39.8 degrees Celsius")
        XCTAssertEqual(Format.plain("run `lidguard status` in Terminal"), "run lidguard status in Terminal")
    }
}
