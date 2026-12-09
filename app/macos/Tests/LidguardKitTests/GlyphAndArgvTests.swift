import CoreGraphics
import XCTest
@testable import LidguardKit

final class GlyphTests: XCTestCase {
    /// The timer's drain in eighths: a step every eighth of the length, never below 1/8 while time is left.
    func testEighths() {
        let length: TimeInterval = 8 * 3600
        XCTAssertEqual(Glyph.eighths(left: length, length: length), 8)
        XCTAssertEqual(Glyph.eighths(left: 7 * 3600 + 1, length: length), 8)
        XCTAssertEqual(Glyph.eighths(left: 7 * 3600, length: length), 7)
        XCTAssertEqual(Glyph.eighths(left: 3600 + 1, length: length), 2)
        XCTAssertEqual(Glyph.eighths(left: 3600, length: length), 1)
        XCTAssertEqual(Glyph.eighths(left: 1, length: length), 1)
        XCTAssertEqual(Glyph.eighths(left: 0, length: length), 1, "never an empty shield while on")
        XCTAssertEqual(Glyph.eighths(left: 2 * length, length: length), 8)
        XCTAssertEqual(Glyph.eighths(left: 10, length: 0), 8)
        // the mockup's 2 h timer at 14:58, 1 h 42 min left: 7/8
        XCTAssertEqual(Glyph.drainFraction(left: 6120, length: 7200), 7.0 / 8)
        // the drain moves at most once every eighth of the length
        var changes = 0, last = 8
        for left in stride(from: 7200.0, through: 0, by: -30) {
            let e = Glyph.eighths(left: left, length: 7200)
            if e != last { changes += 1; last = e }
        }
        XCTAssertEqual(changes, 7)
    }

    func testFillTopRow() {
        XCTAssertEqual(Glyph.fillTopRow(fraction: 1), 1, "full: the whole shield")
        XCTAssertEqual(Glyph.fillTopRow(fraction: 1.0 / 8), 14, "one eighth: the last two rows")
        // every eighth moves the line by whole rows, always downwards
        let rows = (1...8).map { Glyph.fillTopRow(fraction: Double($0) / 8) }
        XCTAssertEqual(rows, rows.sorted(by: >))
        XCTAssertEqual(Set(rows).count, 8)
    }

    /// Draw each glyph and count its ink: the fill grows with each eighth, and the five glyphs differ.
    func testDrawing() {
        func ink(_ spec: GlyphSpec) -> Int {
            let size = 72
            let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)!
            ctx.translateBy(x: 0, y: CGFloat(size))
            ctx.scaleBy(x: 4, y: -4)
            Glyph.draw(spec, in: ctx, color: CGColor(gray: 0, alpha: 1))
            let p = ctx.data!.bindMemory(to: UInt8.self, capacity: size * size)
            return (0..<(size * size)).reduce(0) { $0 + Int(p[$1]) }
        }
        var previous = 0
        for e in 1...8 {
            let amount = ink(GlyphSpec(kind: .timer, fill: Double(e) / 8))
            XCTAssertGreaterThan(amount, previous, "eighth \(e)")
            previous = amount
        }
        XCTAssertEqual(ink(GlyphSpec(kind: .timer, fill: 1)), ink(GlyphSpec(kind: .on)))
        let kinds = GlyphKind.allCases.filter { $0 != .timer }.map { ink(GlyphSpec(kind: $0)) }
        XCTAssertEqual(Set(kinds).count, kinds.count)
        XCTAssertLessThan(ink(GlyphSpec(kind: .off, opacity: 0.5)), ink(GlyphSpec(kind: .off)))
        XCTAssertLessThan(ink(GlyphSpec(kind: .off)), ink(GlyphSpec(kind: .on)), "the outline is lighter than the solid shield")
    }

    func testSVGSources() {
        let svg = Glyph.svg(GlyphSpec(kind: .unhealthy))
        XCTAssertTrue(svg.contains("shape-rendering=\"crispEdges\""))
        XCTAssertTrue(svg.contains("viewBox=\"0 0 18 18\""))
        // every rect sits on whole points
        let numbers = try! NSRegularExpression(pattern: " (x|y|width|height)=\"([^\"]*)\"")
        let values = numbers.matches(in: svg, range: NSRange(svg.startIndex..., in: svg)).map { String(svg[Range($0.range(at: 2), in: svg)!]) }
        XCTAssertFalse(values.isEmpty)
        XCTAssertTrue(values.allSatisfy { Int($0) != nil }, "\(values.filter { Int($0) == nil })")
    }

    func testAppIconRendersEverySize() {
        for px in [16, 32, 64, 128, 256, 512, 1024] {
            XCTAssertNotNil(AppIconDrawing.png(pixels: px, options: AppIconDrawing.Options(hinted: px <= 32)), "\(px)")
        }
        for tile in [DockTile.off, .on, .timed("1:42"), .tripped, .unhealthy] {
            XCTAssertNotNil(AppIconDrawing.png(pixels: 128, options: AppIconDrawing.dockOptions(for: tile)))
        }
    }
}

final class ArgvTests: XCTestCase {
    func testEachActionsArgv() throws {
        XCTAssertEqual(Argv.status, ["status", "--json"])
        XCTAssertEqual(Argv.on(.hours(1)), ["on", "1h"])
        XCTAssertEqual(Argv.on(.hours(8)), ["on", "8h"])
        XCTAssertEqual(Argv.on(.untilOff), ["on"])
        XCTAssertEqual(try Argv.on(minutes: 240), ["on", "4h"])
        XCTAssertEqual(try Argv.on(minutes: 90), ["on", "90m"])
        XCTAssertEqual(Argv.off, ["off"])
        XCTAssertEqual(try Argv.fan(rpm: 3000), ["fan", "3000"])
        XCTAssertEqual(Argv.fanAuto, ["fan", "auto"])
        XCTAssertEqual(try Argv.history(since: "24h", step: "5m"), ["history", "--json", "--since", "24h", "--step", "5m"])
        XCTAssertEqual(try Argv.configSet([("MAX_HOURS", 8), ("BATTERY_HOT_C", 44)]),
                       [["config", "BATTERY_HOT_C", "44"], ["config", "MAX_HOURS", "8"]])
        XCTAssertEqual(try Argv.config("FAN_CONTROL", 1), ["config", "FAN_CONTROL", "1"])
        XCTAssertEqual(Argv.fanControl(true), ["config", "FAN_CONTROL", "1"])
        XCTAssertEqual(Argv.fanControl(false), ["config", "FAN_CONTROL", "0"])
        // the warm mark stays below the hot one at every step: the hot mark first when it rises, last when it falls
        XCTAssertEqual(try Argv.configSet([("BATTERY_WARM_C", 46), ("BATTERY_HOT_C", 48)], hotNow: 45).map { $0[1] },
                       ["BATTERY_HOT_C", "BATTERY_WARM_C"])
        XCTAssertEqual(try Argv.configSet([("BATTERY_WARM_C", 38), ("BATTERY_HOT_C", 40)], hotNow: 45).map { $0[1] },
                       ["BATTERY_WARM_C", "BATTERY_HOT_C"])
        XCTAssertEqual(Argv.install(passwordless: true), ["install", "--passwordless"])
        XCTAssertEqual(Argv.passwordless(false), ["passwordless", "off"])
    }

    func testHostileArgumentsAreRefusedBeforeAnyCall() {
        XCTAssertThrowsError(try Argv.fan(rpm: -1))
        XCTAssertThrowsError(try Argv.fan(rpm: 100_000))
        XCTAssertThrowsError(try Argv.on(minutes: 0))
        XCTAssertThrowsError(try Argv.history(since: "1h; rm", step: "raw"))
        XCTAssertThrowsError(try Argv.history(since: "1h", step: "2m"))
        XCTAssertThrowsError(try Argv.configSet([]))
        XCTAssertThrowsError(try Argv.configSet(Array(repeating: ("NOTIFY", 1), count: 21)))
        XCTAssertThrowsError(try Argv.config("FAN_CONTROL", 100_000))
        XCTAssertThrowsError(try Argv.config("FAN CONTROL", 1))
        XCTAssertThrowsError(try Argv.config("", 1))
        XCTAssertThrowsError(try Argv.configSet([("battery_hot_c", 44)]))
        XCTAssertThrowsError(try Argv.configSet([("A=B", 1)]))
        XCTAssertThrowsError(try Argv.configSet([("NOTIFY", -1)]))
        XCTAssertThrowsError(try Argv.configSet([("NOTIFY\nX", 1)]))
    }

    func testTheAdministratorDialogKeepsArgumentsOutOfTheScript() {
        let argv = AdminDialog.osascriptArguments(cli: "/usr/local/bin/lidguard", ["install", "--passwordless"])
        XCTAssertEqual(argv, ["-e", AdminDialog.script, "/usr/local/bin/lidguard", "install", "--passwordless"])
        XCTAssertFalse(AdminDialog.script.contains("lidguard"))
        XCTAssertTrue(AdminDialog.script.contains("quoted form of"))
    }

    func testCLILocation() {
        XCTAssertFalse(CLILocation.acceptable("lidguard"))
        XCTAssertFalse(CLILocation.acceptable("/usr/local/bin/lid guard"))
        XCTAssertFalse(CLILocation.acceptable("/usr/local/bin/../bin/lidguard"))
        XCTAssertFalse(CLILocation.acceptable("/usr/local/bin"), "a directory")
        XCTAssertTrue(CLILocation.acceptable("/bin/ls"))
        XCTAssertNil(CLILocation.find(custom: "/no/such/lidguard"), "a bad custom path is not silently replaced")
        XCTAssertEqual(CLILocation.parseVersion("lidguard 0.2.0\n"), "0.2.0")
        XCTAssertNil(CLILocation.parseVersion("lidguard 0.2"))
        XCTAssertNil(CLILocation.parseVersion("something else 0.2.0"))
        XCTAssertTrue(CLILocation.atLeast("0.2.0", "0.2.0"))
        XCTAssertTrue(CLILocation.atLeast("0.10.0", "0.2.0"))
        XCTAssertFalse(CLILocation.atLeast("0.1.0", "0.2.0"))
    }

    func testPasswordRequired() {
        XCTAssertTrue(CLIResult(stdout: Data(), stderr: "sudo: a password is required", exit: 1, timedOut: false).passwordRequired)
        XCTAssertFalse(CLIResult(stdout: Data(), stderr: "lidguard: refused", exit: 1, timedOut: false).passwordRequired)
    }

    func testTheRunnerTimesOut() async {
        let r = await ProcessRunner.run("/bin/sleep", ["5"], timeout: 0.3)
        XCTAssertTrue(r.timedOut)
        let ok = await ProcessRunner.run("/bin/echo", ["lidguard 0.2.0"], timeout: 5)
        XCTAssertEqual(ok.exit, 0)
        XCTAssertEqual(CLILocation.parseVersion(ok.stdoutText), "0.2.0")
        XCTAssertEqual(ProcessRunner.environment["PATH"], "/usr/bin:/bin:/usr/sbin:/sbin")
    }
}

final class NotificationTests: XCTestCase {
    func testOneNotificationPerSwitchOff() {
        let off = OffEvent(reason: "battery-hot", at: mockNow.addingTimeInterval(-20))
        var s = snapshot { s in s.readings.batteryTemp = .ok(45.3) }
        s.lastOff = off
        let view = fold(s)
        let first = NotificationPlanner.plan(previous: nil, current: view, snapshot: s, lastNotifiedOffAt: mockNow.addingTimeInterval(-3600), now: mockNow, zone: utc)
        XCTAssertEqual(first.notifications.count, 1)
        let n = first.notifications[0]
        XCTAssertEqual(n.title, "lidguard switched off")
        XCTAssertEqual(n.subtitle, "Battery at 45.3 °C")
        XCTAssertEqual(n.body, "Open the lid and move the Mac somewhere cooler. Switch on again once the battery is under 42 °C.")
        XCTAssertEqual(n.level, .timeSensitive)
        XCTAssertEqual(n.category, .trip)
        // the next read of the same switch-off sends nothing
        let again = NotificationPlanner.plan(previous: view, current: view, snapshot: s, lastNotifiedOffAt: first.lastNotifiedOffAt, now: mockNow, zone: utc)
        XCTAssertEqual(again.notifications, [])
    }

    func testTheFirstReadDoesNotRepeatThePast() {
        var s = snapshot()
        s.lastOff = OffEvent(reason: "battery-hot", at: mockNow.addingTimeInterval(-3600))
        let d = NotificationPlanner.plan(previous: nil, current: fold(s), snapshot: s, lastNotifiedOffAt: nil, now: mockNow, zone: utc)
        XCTAssertEqual(d.notifications, [])
        XCTAssertEqual(d.lastNotifiedOffAt, s.lastOff?.at)
    }

    func testTimerIsPassiveAndAskedIsSilent() {
        var s = snapshot()
        s.since = mockNow.addingTimeInterval(-7200)
        s.lastOff = OffEvent(reason: "timer", at: mockNow)
        let timer = NotificationPlanner.plan(previous: nil, current: fold(s), snapshot: s, lastNotifiedOffAt: mockNow.addingTimeInterval(-60), now: mockNow, zone: utc)
        XCTAssertEqual(timer.notifications.first?.level, .passive)
        XCTAssertEqual(timer.notifications.first?.subtitle, "Timer ended")
        XCTAssertEqual(timer.notifications.first?.sound, false)
        s.lastOff = OffEvent(reason: "asked", at: mockNow)
        let asked = NotificationPlanner.plan(previous: nil, current: fold(s), snapshot: s, lastNotifiedOffAt: mockNow.addingTimeInterval(-60), now: mockNow, zone: utc)
        XCTAssertEqual(asked.notifications, [])
    }

    func testAFaultWhileOnNotifiesOnce() {
        let on = fold(snapshot { s in s.on = true; s.mode = .indefinite; s.sleepDisabled = true })
        let stale = fold(snapshot { s in s.on = true; s.mode = .indefinite; s.sleepDisabled = true; s.heartbeat = mockNow.addingTimeInterval(-200) })
        let d = NotificationPlanner.plan(previous: on, current: stale, snapshot: nil, lastNotifiedOffAt: nil, now: mockNow, zone: utc)
        XCTAssertEqual(d.notifications.map(\.title), ["Guard not responding"])
        let d2 = NotificationPlanner.plan(previous: stale, current: stale, snapshot: nil, lastNotifiedOffAt: nil, now: mockNow, zone: utc)
        XCTAssertEqual(d2.notifications, [])
    }
}
