import XCTest
@testable import LidguardKit

/// The fold from a status to the menu: each of the fourteen states the mockup draws, with the mockup's own words.
final class FoldTests: XCTestCase {
    let twoHourTimer: (inout Snapshot) -> Void = { s in
        s.on = true
        s.mode = .timed
        s.since = at("2026-12-07T14:40:00Z")
        s.until = at("2026-12-07T16:40:00Z")
        s.sleepDisabled = true
        s.readings.batteryTemp = .ok(33.2)
        s.readings.charge = .ok(76)
    }

    func testOff() {
        let v = fold(snapshot { s in
            s.lastOff = OffEvent(reason: "timer", at: at("2026-12-07T12:40:00Z"))
        }, ack: at("2026-12-07T12:41:00Z"))
        XCTAssertEqual(v.key, .off)
        XCTAssertEqual(v.glyph, GlyphSpec(kind: .off))
        XCTAssertEqual(v.header, "Off")
        XCTAssertEqual(v.second, "Closing the lid sleeps the Mac.")
        XCTAssertEqual(v.quiet, "Timer ended at 12:40.")
        XCTAssertEqual(v.toggle, Toggle(on: false, disabled: false, hint: nil))
        XCTAssertEqual(v.checked, "Checked 4 s ago by the guard")
        XCTAssertEqual(v.readings?.map(\.value), ["Nominal", "31.4 °C", "82%", "mains", "open"])
        XCTAssertEqual(v.readings?.map(\.band), [.normal, .normal, .normal, nil, nil])
        XCTAssertEqual(v.lengths.map(\.label), ["Switch on for 1 h", "Switch on for 2 h", "Switch on for 8 h", "Switch on until I switch it off"])
        XCTAssertFalse(v.lengths.contains { $0.disabled || $0.active })
        XCTAssertFalse(v.offRow)
        XCTAssertFalse(v.safety)
        XCTAssertEqual(v.tile, .off)
        XCTAssertEqual(v.accessibilityLabel, "lidguard, off")
    }

    func testOnUntilOff() {
        let v = fold(snapshot { s in
            s.on = true
            s.mode = .indefinite
            s.since = at("2026-12-07T14:40:00Z")
            s.sleepDisabled = true
        })
        XCTAssertEqual(v.key, .indefinite)
        XCTAssertEqual(v.glyph, GlyphSpec(kind: .on))
        XCTAssertEqual(v.header, "On until you switch it off")
        XCTAssertEqual(v.second, "Closing the lid keeps the Mac running. It ends at the next restart.")
        XCTAssertEqual(v.toggle, Toggle(on: true, disabled: false, hint: nil))
        XCTAssertEqual(v.lengths.first { $0.active }?.length, .untilOff)
        XCTAssertTrue(v.offRow)
        XCTAssertTrue(v.safety)
        XCTAssertNil(v.barText)
        XCTAssertEqual(v.tile, .on)
        XCTAssertEqual(v.tileTint, .accent)
    }

    func testOnWithATimer() {
        let v = fold(snapshot(twoHourTimer))
        XCTAssertEqual(v.key, .timed)
        XCTAssertEqual(v.header, "On until 16:40")
        XCTAssertEqual(v.second, "1 h 42 min left. Closing the lid keeps the Mac running.")
        XCTAssertEqual(v.barText, "1:42")
        XCTAssertEqual(v.glyph, GlyphSpec(kind: .timer, fill: 7.0 / 8))
        XCTAssertEqual(v.lengths.first { $0.active }?.length, .hours(2))
        XCTAssertEqual(v.tile, .timed("1:42"))
        XCTAssertEqual(v.accessibilityLabel, "lidguard, on until 16:40, 1 hour 42 minutes left")
    }

    func testTimeLeftInTheMenuBarIsAPreference() {
        var input = FoldInput(read: .document(snapshot(twoHourTimer)), now: mockNow, zone: utc)
        input.showTimeInMenuBar = false
        XCTAssertNil(Fold.fold(input).barText)
    }

    func testOnWithWarmReadings() {
        let v = fold(snapshot { s in
            self.twoHourTimer(&s)
            s.readings = Readings(at: mockNow.addingTimeInterval(-4), thermal: .ok(.moderate), batteryTemp: .ok(40.6), charge: .ok(22),
                                  power: .ok(.battery), lid: .ok(.closed), lidRise: LidRise(rise: 2.8, seconds: 360))
        })
        XCTAssertEqual(v.readings?.map(\.value), ["Moderate", "40.6 °C", "22%", "battery", "closed", "+2.8 °C in 6 min"])
        XCTAssertEqual(v.readings?.map(\.band), [.warm, .warm, .warm, nil, nil, .warm])
        XCTAssertEqual(v.readings?.last?.label, "Lid warming")
        // seen with the lid closed (an external display): the lid-closed header, running warm, and in place of the
        // lid-closed line what the guard will do about the warmest reading (thermal pressure first)
        XCTAssertEqual(v.header, "On, lid closed, running warm")
        XCTAssertEqual(v.second, "Thermal pressure is Moderate. The guard switches off if it stays Heavy for 60 s.")
        XCTAssertEqual(v.glyph.kind, .heatWarning)
    }

    func testSwitchedOffByTheGuard() {
        let s = snapshot { s in
            s.lastOff = OffEvent(reason: "battery-hot", at: at("2026-12-07T14:32:00Z"))
            s.readings = Readings(at: mockNow.addingTimeInterval(-4), thermal: .ok(.moderate), batteryTemp: .ok(45.3), charge: .ok(71))
        }
        let v = fold(s)
        XCTAssertEqual(v.key, .tripped)
        XCTAssertEqual(v.glyph, GlyphSpec(kind: .tripped))
        XCTAssertEqual(v.header, "Switched off at 14:32")
        XCTAssertEqual(v.second, "Battery at 45.3 °C")
        XCTAssertEqual(v.alert?.title, "Last switch-off")
        XCTAssertEqual(v.alert?.reason, "The battery reached 45.3 °C (limit 45 °C).")
        XCTAssertEqual(v.alert?.todo, "Open the lid and move the Mac somewhere cooler. Switch on again once the battery is under 42 °C.")
        XCTAssertEqual(v.alert?.buttons.map(\.label), ["Dismiss"])
        // the arm gate would refuse on these readings, so the lengths say why
        XCTAssertEqual(v.blocked, "The battery is at 45.3 °C (warm mark 42 °C).")
        XCTAssertTrue(v.toggle.disabled)
        XCTAssertTrue(v.lengths.allSatisfy(\.disabled))
        XCTAssertEqual(v.tile, .tripped)
        XCTAssertEqual(v.tileTint, .amber)
        XCTAssertEqual(v.accessibilityLabel, "lidguard, switched off at 14:32, battery at 45.3 degrees celsius")
        // acknowledged: the exclamation mark goes, the event stays as a quiet line, and with the battery still over its
        // warm mark the guard shows it is cooling
        let acked = fold(s, ack: at("2026-12-07T14:33:00Z"))
        XCTAssertEqual(acked.key, .off)
        XCTAssertEqual(acked.glyph.kind, .cooling)
        XCTAssertEqual(acked.quiet, "Switched off at 14:32. Battery at 45.3 °C.")
    }

    func testEveryTripReasonHasItsWords() {
        let expected: [String: (String, String)] = [
            "thermal-critical": ("Thermal pressure Trapping", "Thermal pressure reached Trapping, so lidguard switched off at once."),
            "battery-hot": ("Battery at 45.3 °C", "The battery reached 45.3 °C (limit 45 °C)."),
            "battery-low": ("Charge 15% on battery", "The charge fell to 15% on battery (floor 15%)."),
            "thermal-heavy": ("Thermal pressure Heavy for 60 s", "Thermal pressure stayed Heavy for 60 s."),
            "battery-warm": ("Battery warm for 90 s", "The battery stayed at 42 °C or more for 90 s."),
            "lid-warming": ("Battery warmed 5.2 °C with the lid closed", "With the lid closed on battery, the battery warmed 5.2 °C in 8 min, as it does in a bag."),
            "unread": ("Could not read the battery temperature", "lidguard could not read the battery temperature for 60 s, so it switched off rather than run blind."),
        ]
        let readings: [String: Readings] = [
            "thermal-critical": Readings(thermal: .ok(.trapping), batteryTemp: .ok(41.2), charge: .ok(68)),
            "battery-hot": Readings(thermal: .ok(.moderate), batteryTemp: .ok(45.3), charge: .ok(71)),
            "battery-low": Readings(thermal: .ok(.nominal), batteryTemp: .ok(33.0), charge: .ok(15), power: .ok(.battery)),
            "thermal-heavy": Readings(thermal: .ok(.heavy), batteryTemp: .ok(39.1), charge: .ok(64)),
            "battery-warm": Readings(thermal: .ok(.moderate), batteryTemp: .ok(42.4), charge: .ok(58), power: .ok(.battery)),
            "lid-warming": Readings(thermal: .ok(.moderate), batteryTemp: .ok(37.9), charge: .ok(61), power: .ok(.battery), lid: .ok(.closed),
                                    lidRise: LidRise(rise: 5.2, seconds: 480)),
            "unread": Readings(thermal: .ok(.nominal), batteryTemp: .unread, charge: .ok(57), power: .ok(.battery)),
        ]
        XCTAssertEqual(Set(expected.keys), Copy.tripReasons)
        for (reason, words) in expected {
            let v = fold(snapshot { s in
                s.lastOff = OffEvent(reason: reason, at: at("2026-12-07T14:32:00Z"))
                s.readings = readings[reason]!
                s.readings.at = mockNow
            })
            XCTAssertEqual(v.key, .tripped, reason)
            XCTAssertEqual(v.second, words.0, reason)
            XCTAssertEqual(v.alert?.reason, words.1, reason)
            XCTAssertEqual(v.alert?.todo, Copy.fill(Copy.reasons[reason]!.todo!, ["BATTERY_WARM_C": "42"]), reason)
        }
    }

    func testOnlyTheSafetyRulesTrip() {
        for reason in ["timer", "asked", "restarted", "sleep-enabled-outside"] {
            let v = fold(snapshot { s in s.lastOff = OffEvent(reason: reason, at: at("2026-12-07T14:32:00Z")) }, ack: mockNow)
            XCTAssertEqual(v.key, .off, reason)
            XCTAssertNotEqual(v.glyph.kind, .tripped, reason)
        }
    }

    func testTimerEnded() {
        let v = fold(snapshot { s in
            s.since = at("2026-12-07T12:58:00Z")
            s.lastOff = OffEvent(reason: "timer", at: at("2026-12-07T14:58:00Z"))
        })
        XCTAssertEqual(v.key, .timerEnded)
        XCTAssertEqual(v.header, "Off")
        XCTAssertEqual(v.glyph.kind, .off)
        XCTAssertEqual(v.quiet, "The 2 h you asked for ended at 14:58.")
    }

    func testDidNotSwitchOn() {
        let v = fold(snapshot(), refusal: RefusalEvent(reason: "lock-delay"))
        XCTAssertEqual(v.key, .refused)
        XCTAssertEqual(v.header, "Off")
        XCTAssertEqual(v.alert?.title, "Did not switch on")
        XCTAssertEqual(v.alert?.buttons.map(\.label), ["Open Lock Screen settings", "Dismiss"])
        XCTAssertEqual(v.alert?.buttons.first?.action, .openLockScreen)
        // the lock reads immediate in this snapshot, so the delay comes from the refusal's own values when given
        let delayed = fold(snapshot { s in s.lock = .delay(seconds: 300) }, refusal: RefusalEvent(reason: "lock-delay"))
        XCTAssertEqual(delayed.alert?.reason, "The screen locks 5 min after the display turns off, so the Mac would stay unlocked that long with the lid closed.")
        XCTAssertEqual(delayed.alert?.todo, "Set the screen lock to Immediately.")
        XCTAssertTrue(delayed.toggle.disabled, "a lock that is not immediate is predicted as a refusal")
    }

    func testEveryRefusalHasItsWords() {
        let s = snapshot { s in
            s.readings = Readings(thermal: .ok(.heavy), batteryTemp: .ok(43.1), charge: .ok(14), power: .ok(.battery))
        }
        XCTAssertEqual(Fold.refusalLine("battery-warm", s).reason, "The battery is at 43.1 °C (warm mark 42 °C).")
        XCTAssertEqual(Fold.refusalLine("battery-warm", s).todo, "Let it cool under 42 °C, then try again.")
        XCTAssertEqual(Fold.refusalLine("battery-low", s).reason, "The charge is 14% on battery (floor 15%).")
        XCTAssertEqual(Fold.refusalLine("thermal-heavy", s).reason, "Thermal pressure is Heavy.")
        XCTAssertEqual(Fold.refusalLine("too-long", s).reason, "The longest time is 12 h.")
        XCTAssertEqual(Fold.refusalLine("too-long", s).action?.label, "Settings…")
        XCTAssertEqual(Fold.refusalLine("lock-off", s).reason, "The screen lock is off, so anyone opening the lid would find your session unlocked.")
        let unread = snapshot { s in s.readings.thermal = .unread }
        XCTAssertEqual(Fold.refusalLine("unread", unread).reason, "lidguard cannot read the thermal pressure.")
        for key in Copy.refusals.keys {
            XCTAssertFalse(Fold.refusalLine(key, s).todo.isEmpty, key)
        }
    }

    func testPredictedRefusalsFollowTheGuardsOrder() {
        XCTAssertNil(Fold.predictedRefusal(snapshot()))
        XCTAssertEqual(Fold.predictedRefusal(snapshot { $0.readings.batteryTemp = .unread }), "unread")
        XCTAssertEqual(Fold.predictedRefusal(snapshot { $0.readings.thermal = .ok(.heavy) }), "thermal-heavy")
        XCTAssertEqual(Fold.predictedRefusal(snapshot { $0.readings.batteryTemp = .ok(42.0) }), "battery-warm")
        XCTAssertNil(Fold.predictedRefusal(snapshot { $0.readings.batteryTemp = .ok(41.9) }))
        XCTAssertEqual(Fold.predictedRefusal(snapshot { s in s.readings.charge = .ok(15); s.readings.power = .ok(.battery) }), "battery-low")
        XCTAssertNil(Fold.predictedRefusal(snapshot { s in s.readings.charge = .ok(15); s.readings.power = .ok(.mains) }))
        XCTAssertEqual(Fold.predictedRefusal(snapshot { $0.lock = .off }), "lock-off")
        XCTAssertNil(Fold.predictedRefusal(snapshot { s in
            s.lock = .off
            s.thresholds.entries["REQUIRE_IMMEDIATE_LOCK"] = Threshold(value: 0, defaultValue: 1, min: 0, max: 1)
        }), "REQUIRE_IMMEDIATE_LOCK=0 warns only")
    }

    func testSwitchingOn() {
        let v = fold(snapshot(), working: .on(.hours(2)))
        XCTAssertEqual(v.key, .working)
        XCTAssertEqual(v.header, "Switching on…")
        XCTAssertEqual(v.second, "The guard takes it at its next pass, within 30 s.")
        XCTAssertEqual(v.glyph.opacity, 0.5)
        XCTAssertTrue(v.toggle.on)
        XCTAssertTrue(v.toggle.disabled)
        XCTAssertEqual(v.lengths.first { $0.working }?.length, .hours(2))
        XCTAssertTrue(v.lengths.filter { !$0.working }.allSatisfy(\.disabled))
    }

    func testReadingStatus() {
        let v = fold(.none)
        XCTAssertEqual(v.key, .unknown)
        XCTAssertEqual(v.header, "Reading status…")
        XCTAssertEqual(v.glyph, GlyphSpec(kind: .off, opacity: 0.5))
        XCTAssertNil(v.readings)
        XCTAssertEqual(v.readingsNote, "Readings appear with the first status.")
        XCTAssertTrue(v.toggle.disabled)
    }

    func testGuardNotInstalled() throws {
        let v = fold(.notInstalled(nil))
        XCTAssertEqual(v.key, .notInstalled)
        XCTAssertEqual(v.glyph.kind, .unhealthy)
        XCTAssertEqual(v.header, "Guard not installed")
        XCTAssertEqual(v.guardRow?.label, "Install guard…")
        XCTAssertEqual(v.guardRow?.action, .installGuard)
        XCTAssertTrue(v.lengths.allSatisfy(\.disabled))
        // the contract's own example folds the same way
        let example = fold(Snapshot(status: try Fixture.status("status-not-installed")))
        XCTAssertEqual(example.key, .notInstalled)
    }

    func testGuardNotResponding() {
        let s = snapshot { s in
            self.twoHourTimer(&s)
            s.heartbeat = mockNow.addingTimeInterval(-180)
            s.readings.at = s.heartbeat
        }
        let v = fold(s)
        XCTAssertEqual(v.key, .stale)
        XCTAssertEqual(v.glyph.kind, .unhealthy)
        XCTAssertEqual(v.header, "Guard not responding")
        XCTAssertEqual(v.second, "Its last check was 3 min ago. Repair the guard, and switch off if the lid will be closed.")
        XCTAssertEqual(v.checked, "Checked 3 min ago by the guard")
        XCTAssertTrue(v.stale)
        XCTAssertTrue(v.toggle.on)
        XCTAssertTrue(v.offRow)
        XCTAssertTrue(v.safety)
        XCTAssertEqual(v.guardRow?.label, "Repair guard")
    }

    func testStaleAfterNinetySeconds() {
        let at91 = fold(snapshot { $0.heartbeat = mockNow.addingTimeInterval(-91) })
        let at89 = fold(snapshot { $0.heartbeat = mockNow.addingTimeInterval(-89) })
        XCTAssertEqual(at91.key, .stale)
        XCTAssertEqual(at89.key, .off)
    }

    func testSwitchOffDidNotHold() {
        let v = fold(snapshot { s in
            s.sleepDisabled = true
            s.lastOff = OffEvent(reason: "battery-hot", at: at("2026-12-07T14:57:30Z"))
        })
        XCTAssertEqual(v.key, .offFailed)
        XCTAssertEqual(v.header, "Could not switch off")
        XCTAssertEqual(v.second, "The guard switched off for battery heat but sleep still reads disabled. It tries again every 30 s.")
        XCTAssertEqual(v.alert?.todo, "Open the lid, or run `sudo pmset -a disablesleep 0` in Terminal.")
        XCTAssertEqual(v.alert?.buttons.map(\.label), ["Copy command", "Open log"])
        XCTAssertEqual(v.alert?.buttons.first?.action, .copy("sudo pmset -a disablesleep 0"))
        XCTAssertTrue(v.toggle.on)
        XCTAssertTrue(v.toggle.disabled)
    }

    func testSleepOffOutsideLidguard() {
        let v = fold(snapshot { $0.sleepDisabled = true })
        XCTAssertEqual(v.key, .sleepOutside)
        XCTAssertEqual(v.header, "Sleep is off outside lidguard")
    }

    func testPasswordNeeded() {
        let v = fold(snapshot(), passwordlessLost: true)
        XCTAssertEqual(v.key, .passwordlessLost)
        XCTAssertEqual(v.header, "Off")
        XCTAssertEqual(v.alert?.title, "Password needed")
        XCTAssertEqual(v.alert?.reason, "Passwordless is on, but sudo asked for a password, so this time macOS asks instead.")
        XCTAssertEqual(v.alert?.todo, "Turn passwordless on again in Settings.")
        XCTAssertEqual(v.alert?.buttons.map(\.label), ["Turn on passwordless…", "Dismiss"])
        // the contract's own signal: the sudoers file is there but sudo -n does not take it
        let fromStatus = fold(snapshot { s in s.passwordlessWorking = false })
        XCTAssertEqual(fromStatus.key, .passwordlessLost)
    }

    func testCommandNotFound() {
        let v = fold(.cliMissing)
        XCTAssertEqual(v.key, .cliMissing)
        XCTAssertEqual(v.header, "lidguard command not found")
        XCTAssertEqual(v.second, "Install it with Homebrew from the Ivy-Innovation/lidguard tap, then open this app again.")
        XCTAssertEqual(v.alert?.buttons.first?.action, .copy("brew tap Ivy-Innovation/lidguard https://github.com/Ivy-Innovation/lidguard && brew trust ivy-innovation/lidguard && brew install lidguard"))
    }

    func testStatusUnreadable() {
        let v = fold(.unreadable("This app reads lidguard-status/1; lidguard 0.1.0 has no status --json."))
        XCTAssertEqual(v.key, .cliUnreadable)
        XCTAssertEqual(v.header, "Status unreadable")
        XCTAssertEqual(v.alert?.title, "Versions do not match")
        XCTAssertEqual(v.alert?.reason, "This app reads lidguard-status/1; lidguard 0.1.0 has no status --json.")
    }

    func testTimeout() {
        let v = fold(.timeout)
        XCTAssertEqual(v.key, .cliTimeout)
        XCTAssertEqual(v.second, "`lidguard status` took longer than 10 s. The guard keeps working without the app.")
    }

    func testTheFourteenMockupStatesAreAllReached() {
        var reached = Set<MenuStateKey>()
        reached.insert(fold(snapshot()).key)
        reached.insert(fold(snapshot { s in s.on = true; s.mode = .indefinite; s.sleepDisabled = true }).key)
        reached.insert(fold(snapshot(twoHourTimer)).key)
        reached.insert(fold(snapshot { $0.lastOff = OffEvent(reason: "battery-low", at: mockNow) }).key)
        reached.insert(fold(snapshot { $0.lastOff = OffEvent(reason: "timer", at: mockNow) }).key)
        reached.insert(fold(snapshot(), refusal: RefusalEvent(reason: "too-long")).key)
        reached.insert(fold(snapshot(), working: .on(.untilOff)).key)
        reached.insert(fold(.none).key)
        reached.insert(fold(.notInstalled(nil)).key)
        reached.insert(fold(snapshot { $0.heartbeat = mockNow.addingTimeInterval(-300) }).key)
        reached.insert(fold(snapshot { s in s.sleepDisabled = true; s.lastOff = OffEvent(reason: "unread", at: mockNow) }).key)
        reached.insert(fold(snapshot(), passwordlessLost: true).key)
        reached.insert(fold(.cliMissing).key)
        reached.insert(fold(.unreadable("x")).key)
        XCTAssertEqual(reached, Set(MenuStateKey.mockup))
        XCTAssertEqual(MenuStateKey.mockup.count, 14)
    }

    func testAbsentAndUnreadReadDifferently() {
        let v = fold(snapshot { s in
            s.readings.batteryTemp = .absent
            s.readings.charge = .unread
        })
        let battery = v.readings![1], charge = v.readings![2]
        XCTAssertEqual(battery.value, "none")
        XCTAssertNil(battery.band)
        XCTAssertTrue(battery.absent)
        XCTAssertEqual(charge.value, "unread")
        XCTAssertEqual(charge.band, .unread)
        XCTAssertEqual(charge.accessibilityLabel, "Charge, unread, unread")
        XCTAssertEqual(v.readings![0].accessibilityLabel, "Thermal pressure, Nominal, normal")
    }

    func testBandsMoveWithTheThresholds() {
        var t = Thresholds()
        XCTAssertEqual(Bands.batteryTemp(.ok(37.9), t), .normal)
        XCTAssertEqual(Bands.batteryTemp(.ok(38.0), t), .warm)
        XCTAssertEqual(Bands.batteryTemp(.ok(41.9), t), .warm)
        XCTAssertEqual(Bands.batteryTemp(.ok(42.0), t), .hot)
        t.entries["BATTERY_WARM_C"] = Threshold(value: 44, defaultValue: 42, min: 30, max: 47)
        XCTAssertEqual(Bands.batteryTemp(.ok(38.0), t), .normal)
        XCTAssertEqual(Bands.batteryTemp(.ok(42.0), t), .warm)
        XCTAssertEqual(Bands.batteryTemp(.ok(44.0), t), .hot)

        let battery = Reading<PowerSource>.ok(.battery)
        XCTAssertEqual(Bands.charge(.ok(26), power: battery, t), .normal)
        XCTAssertEqual(Bands.charge(.ok(25), power: battery, t), .warm)
        XCTAssertEqual(Bands.charge(.ok(16), power: battery, t), .warm)
        XCTAssertEqual(Bands.charge(.ok(15), power: battery, t), .hot)
        XCTAssertEqual(Bands.charge(.ok(5), power: .ok(.mains), t), .normal, "on mains the charge is always normal")
        t.entries["BATTERY_LOW_PCT"] = Threshold(value: 30, defaultValue: 15, min: 5, max: 50)
        XCTAssertEqual(Bands.charge(.ok(30), power: battery, t), .hot)
        XCTAssertEqual(Bands.charge(.ok(40), power: battery, t), .warm)

        XCTAssertEqual(Bands.lidRise(LidRise(rise: 2.4, seconds: 60), t), .normal)
        XCTAssertEqual(Bands.lidRise(LidRise(rise: 2.5, seconds: 60), t), .warm)
        XCTAssertEqual(Bands.lidRise(LidRise(rise: 5.0, seconds: 60), t), .hot)

        XCTAssertEqual(Bands.thermal(.ok(.nominal)), .normal)
        XCTAssertEqual(Bands.thermal(.ok(.moderate)), .warm)
        XCTAssertEqual(Bands.thermal(.ok(.sleeping)), .hot)
        XCTAssertNil(Bands.thermal(.absent))
    }

    func testLengthsPastTheLongestTimeAreDisabled() {
        let v = fold(snapshot { s in s.thresholds.entries["MAX_HOURS"] = Threshold(value: 4, defaultValue: 12, min: 1, max: 24) })
        XCTAssertEqual(v.lengths.map(\.disabled), [false, false, true, false])
    }

    /// Fan control off in the config on a Mac that supports it: the menu offers the switch in Settings; unsupported
    /// or already on, it does not.
    func testFanControlOffLinksToTheSwitch() {
        let fans = [Fan(id: 0, name: "Left", rpm: 1499, min: 1499, max: 5348)]
        XCTAssertEqual(Fold.fansView(FanReport(supported: true, enabled: false, fans: fans))?.canTurnOn, true)
        XCTAssertEqual(Fold.fansView(FanReport(supported: true, enabled: false, fans: fans))?.note, Copy.Fans.controlOff)
        XCTAssertEqual(Fold.fansView(FanReport(supported: false, enabled: false, fans: fans))?.canTurnOn, false)
        XCTAssertEqual(Fold.fansView(FanReport(supported: true, enabled: true, fans: fans))?.canTurnOn, false)
        XCTAssertEqual(Fold.fansView(FanReport(supported: true, enabled: false, fans: []))?.canTurnOn, false)
    }

    func testFans() throws {
        let on = fold(Snapshot(status: try Fixture.status("status-on-timed")), now: at("2026-12-08T10:15:04Z"))
        let fans = try XCTUnwrap(on.fans)
        XCTAssertTrue(fans.controllable)
        XCTAssertEqual(fans.rows.map(\.value), ["3012 rpm", "2994 rpm"])
        XCTAssertEqual(fans.rows.map(\.range), ["1499 to 5348 rpm", "1499 to 5776 rpm"])
        XCTAssertEqual(fans.rows[0].accessibilityLabel, "Left fan, 3012 rpm, held at 3000 rpm, range 1499 to 5348 rpm")
        XCTAssertTrue(fans.note.hasPrefix("The guard returns the fans to Automatic"))

        let off = fold(Snapshot(status: try Fixture.status("status-off-after-trip")), now: at("2026-12-08T14:33:10Z"))
        XCTAssertEqual(off.fans?.controllable, false)
        XCTAssertEqual(off.fans?.note, Copy.Fans.controlOff)
        // manual with no lidguard hold: another fan tool holds them, and lidguard says so
        XCTAssertEqual(off.fans?.rows.map(\.mode), ["manual", "manual"])
        XCTAssertEqual(on.fans?.rows.map(\.mode), ["held", "held"])

        let unsupported = Fold.fansView(FanReport(supported: false, enabled: false, fans: [Fan(id: 0, name: "Fan", rpm: 1200, min: 1200, max: 6000)], note: nil))
        XCTAssertEqual(unsupported?.note, "Fan control is not available on this Mac. lidguard shows the fans' speeds only.")
        XCTAssertEqual(unsupported?.controllable, false)
        XCTAssertEqual(Fold.fansView(FanReport(supported: false, enabled: false, fans: []))?.note, "This Mac has no fans lidguard can read.")
    }

    func testTheContractsExamplesFold() throws {
        let trip = fold(Snapshot(status: try Fixture.status("status-off-after-trip")), now: at("2026-12-08T14:33:10Z"))
        XCTAssertEqual(trip.key, .tripped)
        XCTAssertEqual(trip.alert?.reason, "The battery reached 45.3 °C (limit 45 °C).")
        let timed = fold(Snapshot(status: try Fixture.status("status-on-timed")), now: at("2026-12-08T10:15:04Z"))
        XCTAssertEqual(timed.key, .timed)
        XCTAssertEqual(timed.barText, "0:45")
        XCTAssertEqual(timed.glyph.fill, 3.0 / 8)
    }
}
