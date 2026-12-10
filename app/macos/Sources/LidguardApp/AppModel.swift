import AppKit
import IOKit.ps
import LidguardKit
import Observation
import SwiftUI

/// The app's state: the last status read, what is in flight, and the person's preferences. It runs the CLI, keeps the
/// polling cadence, and hands everything to `Fold.fold`; it decides nothing about lidguard itself.
@MainActor
@Observable
final class AppModel {
    // MARK: what the CLI said

    private(set) var cliPath: String?
    private(set) var cliVersion: String?
    private(set) var read: StatusRead = .none
    private(set) var snapshot: Snapshot?
    private(set) var hourHistory: HistorySeries?
    private(set) var historyError: String?

    // MARK: the app's own state

    private(set) var working: WorkingAction?
    private(set) var refusal: RefusalEvent?
    private(set) var passwordlessLost = false
    /// A one-line result of the last upkeep action (Apply, Repair, a fan change), shown where it was asked.
    var actionNote: String?
    var menuOpen = false { didSet { menuOpenChanged() } }
    private(set) var now = Date()
    private(set) var fanBusy = false
    /// True only when this app set the current fan hold, so quitting returns the fans to Automatic only then.
    private(set) var fansHeldByApp = false

    // MARK: preferences (the app's own, never lidguard's)

    /// A fixture run keeps its preferences apart, so it never acknowledges or notifies anything in the real ones.
    @ObservationIgnored let defaults = ProcessInfo.processInfo.environment["LIDGUARD_APP_FIXTURE"] == nil
        ? UserDefaults.standard : UserDefaults(suiteName: "io.ivy.lidguard.app.fixture")!
    var acknowledgedOffAt: Date? {
        get { access(keyPath: \.acknowledgedOffAt); return defaults.object(forKey: "lastAcknowledgedOffAt") as? Date }
        set { withMutation(keyPath: \.acknowledgedOffAt) { defaults.set(newValue, forKey: "lastAcknowledgedOffAt") } }
    }
    var showTimeInMenuBar: Bool {
        get { access(keyPath: \.showTimeInMenuBar); return defaults.object(forKey: "showTimeInMenuBar") as? Bool ?? true }
        set { withMutation(keyPath: \.showTimeInMenuBar) { defaults.set(newValue, forKey: "showTimeInMenuBar") } }
    }
    var showInDock: Bool {
        get { access(keyPath: \.showInDock); return defaults.bool(forKey: "showInDock") }
        set { withMutation(keyPath: \.showInDock) { defaults.set(newValue, forKey: "showInDock") }; updateActivationPolicy() }
    }
    var defaultLengthHours: Int {
        get { access(keyPath: \.defaultLengthHours); return defaults.object(forKey: "defaultLengthHours") as? Int ?? 2 }
        set { withMutation(keyPath: \.defaultLengthHours) { defaults.set(newValue, forKey: "defaultLengthHours") } }
    }
    /// How the menu-bar glyph moves: warnings only by default.
    var glyphAnimation: GlyphAnimation.Policy {
        get {
            access(keyPath: \.glyphAnimation)
            return defaults.string(forKey: "glyphAnimation").flatMap(GlyphAnimation.Policy.init(rawValue:)) ?? .warningsOnly
        }
        set { withMutation(keyPath: \.glyphAnimation) { defaults.set(newValue.rawValue, forKey: "glyphAnimation") } }
    }
    var fiveMinutesNotice: Bool {
        get { access(keyPath: \.fiveMinutesNotice); return defaults.bool(forKey: "fiveMinutesNotice") }
        set { withMutation(keyPath: \.fiveMinutesNotice) { defaults.set(newValue, forKey: "fiveMinutesNotice") } }
    }
    var customCLIPath: String {
        get { access(keyPath: \.customCLIPath); return defaults.string(forKey: "cliPath") ?? "" }
        set { withMutation(keyPath: \.customCLIPath) { defaults.set(newValue, forKey: "cliPath") }; cliVersion = nil; refreshSoon() }
    }
    var firstRunDone: Bool {
        get { access(keyPath: \.firstRunDone); return defaults.bool(forKey: "firstRunDone") }
        set { withMutation(keyPath: \.firstRunDone) { defaults.set(newValue, forKey: "firstRunDone") } }
    }
    @ObservationIgnored var askedLength: TimeInterval? {
        get { defaults.object(forKey: "askedLength") as? TimeInterval }
        set { defaults.set(newValue, forKey: "askedLength") }
    }
    @ObservationIgnored private var lastNotifiedOffAt: Date? {
        get { defaults.object(forKey: "lastNotifiedOffAt") as? Date }
        set { defaults.set(newValue, forKey: "lastNotifiedOffAt") }
    }

    /// Shows the menu's state for screenshots and checks without lidguard (a document from a file, actions off).
    @ObservationIgnored let fixturePath: String? = ProcessInfo.processInfo.environment["LIDGUARD_APP_FIXTURE"]

    // MARK: the fold

    var view: MenuView {
        Fold.fold(FoldInput(read: read, now: now, acknowledgedOffAt: acknowledgedOffAt, working: working, refusal: refusal,
                            passwordlessLost: passwordlessLost, askedLength: askedLength, showTimeInMenuBar: showTimeInMenuBar))
    }

    // MARK: life

    // MARK: the glyph's frame clock

    /// The beat of the menu-bar animation; it only advances while the glyph moves and the display is awake.
    private(set) var beat = 0
    @ObservationIgnored private var frameTask: Task<Void, Never>?
    @ObservationIgnored private var displayAsleep = false

    /// The glyph to draw now: its still frame, or the frame of this beat when it moves.
    func shownGlyph(_ g: GlyphSpec) -> GlyphSpec {
        GlyphAnimation.frame(g, beat: beat, policy: glyphAnimation,
                             reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    private var glyphMoves: Bool {
        GlyphAnimation.animates(view.glyph.kind, policy: glyphAnimation,
                                reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) && view.glyph.opacity == 1
    }

    /// Swaps whole frames at two a second while the glyph moves; otherwise it checks once a second and changes nothing,
    /// and while the display sleeps (the lid closed, or the screen off) it draws nothing at all.
    private func startFrameClock() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displayAsleep = true }
        }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displayAsleep = false }
        }
        frameTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let moving = !self.displayAsleep && self.glyphMoves
                try? await Task.sleep(for: .seconds(moving ? GlyphAnimation.beat : 1))
                if moving { self.beat &+= 1 } else if self.beat != 0 { self.beat = 0 }
            }
        }
    }

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var fastUntil: Date?
    @ObservationIgnored private var fastFrom: MenuStateKey?
    @ObservationIgnored private var timeouts = 0
    @ObservationIgnored private var previousView: MenuView?
    @ObservationIgnored private var lastFileTrigger = Date.distantPast
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var powerSource: CFRunLoopSource?
    @ObservationIgnored private var tripSeenAt: Date?
    @ObservationIgnored private var fiveMinutesSentFor: Date?
    @ObservationIgnored let notifier = Notifier()
    @ObservationIgnored var openWindow: ((String) -> Void)?

    init() {}

    func start() {
        updateActivationPolicy()
        refreshSoon()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.tick()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSoon() }
        }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedulePoll() }
        }
        watchPowerSource()
        watchStateDirectory()
        startFrameClock()
        notifier.onAction = { [weak self] action in
            MainActor.assumeIsolated { self?.notificationAction(action) }
        }
        notifier.setUp()
    }

    private func tick() {
        // the countdown and "checked N s ago" tick locally between reads
        if menuOpen || view.key == .timed || view.key == .tripped { now = Date() }
        let v = view
        if menuOpen, v.key == .tripped || v.key == .timerEnded {
            if tripSeenAt == nil { tripSeenAt = Date() }
            if let seen = tripSeenAt, Date().timeIntervalSince(seen) >= 2, let off = snapshot?.lastOff {
                acknowledgedOffAt = off.at
                tripSeenAt = nil
            }
        } else {
            tripSeenAt = nil
        }
        if fiveMinutesNotice, let s = snapshot, s.on, s.mode == .timed, let until = s.until,
           until.timeIntervalSinceNow <= 300, until.timeIntervalSinceNow > 0, fiveMinutesSentFor != until {
            fiveMinutesSentFor = until
            notifier.send(NotificationPlanner.fiveMinutesLeft(until: until))
        }
        renewFanHoldIfDue()
    }

    private func menuOpenChanged() {
        now = Date()
        if menuOpen {
            refreshSoon()
            Task { await loadHourHistory() }
        } else {
            schedulePoll()
        }
    }

    // MARK: polling

    /// The cadence table: 5 s with the menu open, 15 s while on, 60 s otherwise (doubled in Low Power Mode), every 2 s
    /// for up to 90 s after an action.
    var pollInterval: TimeInterval {
        if let until = fastUntil, until > Date() { return 2 }
        if menuOpen { return 5 }
        let base: TimeInterval = (snapshot?.on ?? false) ? 15 : 60
        return ProcessInfo.processInfo.isLowPowerModeEnabled ? base * 2 : base
    }

    func refreshSoon() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            await self?.refresh()
            self?.schedulePoll()
        }
    }

    private func schedulePoll() {
        pollTask?.cancel()
        let interval = pollInterval
        pollTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { return }
            await self?.refresh()
            self?.schedulePoll()
        }
    }

    private func pollFastAfterAction() {
        fastUntil = Date().addingTimeInterval(90)
        fastFrom = view.key
        refreshSoon()
    }

    func refresh() async {
        now = Date()
        if let fixturePath {
            readFixture(fixturePath)
            return
        }
        guard let path = CLILocation.find(custom: customCLIPath.isEmpty ? nil : customCLIPath) else {
            cliPath = nil
            setRead(.cliMissing, nil)
            return
        }
        if path != cliPath || cliVersion == nil {
            cliPath = path
            let v = await ProcessRunner.run(path, Argv.version, timeout: 10)
            guard let version = CLILocation.parseVersion(v.stdoutText) else {
                setRead(.unreadable("`\(path) version` did not print a lidguard version."), nil)
                return
            }
            cliVersion = version
        }
        if let version = cliVersion, !CLILocation.atLeast(version, CLILocation.minimumVersion) {
            setRead(.unreadable("This app reads lidguard-status/1; lidguard \(version) has no status --json."), nil)
            return
        }
        let r = await ProcessRunner.run(path, Argv.status, timeout: 10)
        if r.timedOut {
            timeouts += 1
            if timeouts >= 2 { setRead(.timeout, nil) }
            return
        }
        timeouts = 0
        guard r.exit == 0 || r.exit == 2 else {
            setRead(.unreadable("`lidguard status --json` exited \(r.exit). \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"), nil)
            return
        }
        do {
            let s = Snapshot(status: try Contract.decodeStatus(r.stdout))
            setRead(r.exit == 2 || !s.guardInfo.installed ? .notInstalled(s) : .document(s), s)
        } catch {
            setRead(.unreadable("This app reads lidguard-status/1, and the output did not match: \(error)."), nil)
        }
    }

    /// The gallery's way in: a status shown without running anything, no notifications, no Dock.
    func injectForGallery(_ s: Snapshot) {
        snapshot = s
        read = .document(s)
    }

    private func readFixture(_ path: String) {
        guard let data = FileManager.default.contents(atPath: path) else { setRead(.cliMissing, nil); return }
        do {
            let s = Snapshot(status: try Contract.decodeStatus(data))
            cliPath = path
            cliVersion = s.version
            setRead(s.guardInfo.installed ? .document(s) : .notInstalled(s), s)
        } catch {
            setRead(.unreadable("This app reads lidguard-status/1, and the output did not match: \(error)."), nil)
        }
    }

    private func setRead(_ new: StatusRead, _ s: Snapshot?) {
        read = new
        snapshot = s
        if s?.heldFans == nil { fansHeldByApp = false }
        let v = view
        if let from = fastFrom, from != v.key || (fastUntil ?? .distantPast) < Date() {
            fastUntil = nil
            fastFrom = nil
        }
        if working != nil, let s {
            // the action is done once the status shows it, or the read after a failed call cleared it
            if case .on = working!, s.on { working = nil }
            if case .off = working!, !s.on { working = nil }
        }
        let decision = NotificationPlanner.plan(previous: previousView, current: v, snapshot: s, lastNotifiedOffAt: lastNotifiedOffAt,
                                                now: Date(), askedLength: askedLength)
        lastNotifiedOffAt = decision.lastNotifiedOffAt
        if fixturePath == nil { decision.notifications.forEach { notifier.send($0) } }
        previousView = v
        DockTileView.update(v.tile)
        StatusItemBridge.shared.update(label: v.accessibilityLabel)
        if case .notInstalled = new, firstRunDone {
            // the guard went missing (an uninstall from Terminal): first run comes back at step 2
            FirstRunState.shared.step = 2
        }
    }

    // MARK: triggers

    private func watchStateDirectory() {
        let fd = open("/var/db/lidguard", O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // a trigger only: the app never reads these files. At most one early read every 10 s.
                if Date().timeIntervalSince(self.lastFileTrigger) > 10 {
                    self.lastFileTrigger = Date()
                    self.refreshSoon()
                }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    private func watchPowerSource() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let model = Unmanaged<AppModel>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { model.refreshSoon() }
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        powerSource = source
    }

    // MARK: history

    func loadHourHistory() async {
        guard let s = snapshot, s.historyEnabled, let path = cliPath, fixturePath == nil else { return }
        guard let argv = try? Argv.history(since: "1h", step: "raw") else { return }
        let r = await ProcessRunner.run(path, argv, timeout: 10)
        if r.exit == 0, let h = try? Contract.decodeHistory(r.stdout) {
            hourHistory = HistorySeries(history: h)
        }
    }

    func loadHistory(_ range: HistorySeries.Range) async -> Result<HistorySeries, HistoryLoadError> {
        if let fixturePath {
            let url = URL(fileURLWithPath: fixturePath).deletingLastPathComponent().appendingPathComponent("history.json")
            if let data = try? Data(contentsOf: url), let h = try? Contract.decodeHistory(data) { return .success(HistorySeries(history: h)) }
            return .failure(.unavailable)
        }
        guard let path = cliPath, let argv = try? Argv.history(since: range.arguments.since, step: range.arguments.step) else {
            return .failure(.unavailable)
        }
        let r = await ProcessRunner.run(path, argv, timeout: 20)
        guard r.exit == 0 else { return .failure(.unavailable) }
        do {
            return .success(HistorySeries(history: try Contract.decodeHistory(r.stdout)))
        } catch {
            return .failure(.unreadable("\(error)"))
        }
    }

    enum HistoryLoadError: Error, Equatable { case unavailable, unreadable(String) }

    // MARK: actions

    func perform(_ action: MenuAction) {
        switch action {
        case .switchOn(let length):
            switchOn(Argv.on(length), working: .on(length), length: length.minutes.map { TimeInterval($0 * 60) })
        case .switchOff:
            Task { await runRootAction(Argv.off, working: .off) }
        case .dismiss:
            if let off = snapshot?.lastOff { acknowledgedOffAt = max(off.at, acknowledgedOffAt ?? .distantPast) }
            if let r = snapshot?.refused?.at { acknowledgedOffAt = max(r, acknowledgedOffAt ?? .distantPast) }
            refusal = nil
            passwordlessLost = false
        case .installGuard:
            FirstRunState.shared.step = 2
            openWindow?("first-run")
        case .repairGuard:
            Task { await upkeep(Argv.repair, done: "Guard repaired.") }
        case .updateGuard:
            Task { await updateGuard() }
        case .turnOnPasswordless:
            Task { await turnOnPasswordless() }
        case .openLockScreen:
            if let url = URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension") { NSWorkspace.shared.open(url) }
        case .openSettings:
            openSettings()
        case .openLog:
            openLog()
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    /// The switch at the top: on for the default length, or off.
    func toggle(_ on: Bool) {
        if on {
            guard let argv = try? Argv.on(minutes: defaultLengthHours * 60) else { return }
            let length: Length = [1, 2, 8].contains(defaultLengthHours) ? .hours(defaultLengthHours) : .hours(defaultLengthHours)
            switchOn(argv, working: .on(length), length: TimeInterval(defaultLengthHours * 3600))
        } else {
            perform(.switchOff)
        }
    }

    private func switchOn(_ argv: [String], working w: WorkingAction, length: TimeInterval?) {
        refusal = nil
        askedLength = length
        Task {
            let started = Date()
            let r = await runRootAction(argv, working: w)
            guard let r, r.exit != 0 else { return }
            // a refusal: the guard's (status.refused, fresh) or the CLI's own over the screen lock
            await refresh()
            if let g = snapshot?.refused, let at = g.at, at >= started.addingTimeInterval(-5) {
                refusal = RefusalEvent(reason: g.reason, detail: g.detail, at: at)
            } else if r.exit == 2 {
                refusal = RefusalEvent(reason: "not-installed", at: Date())
            } else if let lock = snapshot?.lock, lock != .immediate {
                let key: String
                switch lock {
                case .off: key = "lock-off"
                case .delay: key = "lock-delay"
                default: key = "lock-unknown"
                }
                refusal = RefusalEvent(reason: key, at: Date())
            } else if !AdminDialog.cancelled(r) {
                refusal = RefusalEvent(reason: "cli", detail: r.stderr.trimmingCharacters(in: .whitespacesAndNewlines), at: Date(),
                                       values: ["detail": r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)])
            }
        }
    }

    /// Runs a root action through the CLI: `sudo -n` guard subcommands with passwordless on (no prompt), the
    /// administrator dialog only when it is off or `sudo -n` asks for a password.
    @discardableResult
    func runRootAction(_ argv: [String], working w: WorkingAction? = nil) async -> CLIResult? {
        guard fixturePath == nil, let path = cliPath else { return nil }
        working = w
        defer {
            if working == w { working = nil }
            pollFastAfterAction()
        }
        let passwordless = (snapshot?.guardInfo.passwordless ?? false) && (snapshot?.passwordlessWorking ?? false) && !passwordlessLost
        if passwordless {
            let r = await ProcessRunner.run(path, argv, timeout: 90)
            if r.passwordRequired {
                passwordlessLost = true
                return await AdminDialog.run(cli: path, argv)
            }
            return r
        }
        return await AdminDialog.run(cli: path, argv)
    }

    /// Repair, thresholds and the like: one line of result beside the button.
    func upkeep(_ argv: [String], done: String) async {
        guard let r = await runRootAction(argv) else { return }
        if r.exit == 0 {
            actionNote = done
        } else if r.exit == 64 {
            actionNote = "This lidguard does not have `\(argv.prefix(2).joined(separator: " "))` yet. Update lidguard."
        } else if AdminDialog.cancelled(r) {
            actionNote = nil
        } else {
            actionNote = r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func applyThresholds(_ changes: [(String, Int)]) async {
        guard let calls = try? Argv.configSet(changes, hotNow: snapshot?.thresholds.entries["BATTERY_HOT_C"]?.value) else {
            actionNote = "A value is outside what lidguard accepts."
            return
        }
        // one call per setting; the first that fails stops the rest and says why
        for (i, argv) in calls.enumerated() {
            let last = i == calls.count - 1
            await upkeep(argv, done: last ? "Applied. The guard reads them at its next pass." : "")
            if !last, actionNote != "" { return }
        }
    }

    /// Fan control is on when the config in force says FAN_CONTROL=1.
    var fanControlOn: Bool { snapshot?.thresholds.entries["FAN_CONTROL"]?.value == 1 }

    /// `lidguard config FAN_CONTROL 1|0`: no prompt with passwordless on, one administrator dialog otherwise.
    func setFanControl(_ on: Bool) async {
        await upkeep(Argv.fanControl(on), done: on ? Copy.Fans.controlDone : Copy.Fans.controlUndone)
    }

    func turnOnPasswordless() async {
        guard fixturePath == nil, let path = cliPath else { return }
        let r = await AdminDialog.run(cli: path, Argv.passwordless(true))
        if r.exit == 0 { passwordlessLost = false }
        pollFastAfterAction()
    }

    func turnOffPasswordless() async {
        await upkeep(Argv.passwordless(false), done: "Passwordless is off. macOS asks for your password for each change.")
    }

    func install(passwordless: Bool) async -> Bool {
        guard fixturePath == nil, let path = cliPath else { return false }
        let r = await AdminDialog.run(cli: path, Argv.install(passwordless: passwordless))
        await refresh()
        return r.exit == 0
    }

    /// `lidguard install` over an older guard, through the administrator dialog (one password), keeping passwordless
    /// as it was.
    func updateGuard() async {
        let passwordless = snapshot?.guardInfo.passwordless ?? false
        if await install(passwordless: passwordless) {
            actionNote = "The guard is updated."
        } else {
            actionNote = "The guard was not updated. Run `sudo lidguard install` in Terminal."
        }
    }

    func uninstall() async {
        await upkeep(Argv.uninstall, done: "lidguard is removed. The log and /etc/lidguard.conf are left in place.")
    }

    // MARK: fans

    func holdFans(rpm: Int) async {
        guard let argv = try? Argv.fan(rpm: rpm) else { return }
        fanBusy = true
        defer { fanBusy = false }
        guard let r = await runRootAction(argv) else { return }
        if r.exit == 0 {
            fansHeldByApp = true
            actionNote = nil
        } else if !AdminDialog.cancelled(r) {
            actionNote = r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func fansAutomatic() async {
        fanBusy = true
        defer { fanBusy = false }
        guard let r = await runRootAction(Argv.fanAuto) else { return }
        if r.exit == 0 { fansHeldByApp = false; actionNote = nil } else if !AdminDialog.cancelled(r) {
            actionNote = r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @ObservationIgnored private var renewing = false
    /// A hold ends by itself after FAN_HOLD_MINUTES unless asked again; the app renews only a hold it set, while it runs.
    private func renewFanHoldIfDue() {
        guard fansHeldByApp, !renewing, let held = snapshot?.heldFans, held.until.timeIntervalSinceNow < 300 else { return }
        renewing = true
        Task {
            await holdFans(rpm: held.rpm)
            renewing = false
        }
    }

    /// On quit: give the fans back to the Mac if this app holds them. lidguard itself stays as it is.
    func prepareToQuit() async {
        if fansHeldByApp, snapshot?.heldFans != nil, let path = cliPath,
           (snapshot?.guardInfo.passwordless ?? false) && (snapshot?.passwordlessWorking ?? false) {
            _ = await ProcessRunner.run(path, Argv.fanAuto, timeout: 15)
        }
    }

    // MARK: windows and system panes

    /// The Settings tab shown: General, Thresholds, Guard or About.
    var settingsTab = "general"

    func openSettings(tab: String) {
        settingsTab = tab
        openSettings()
    }

    func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        if #available(macOS 14, *) {
            openWindow?("settings")
        }
    }

    func openLog() {
        let log = snapshot?.logPath ?? "/var/log/lidguard.log"
        let console = URL(fileURLWithPath: "/System/Applications/Utilities/Console.app")
        NSWorkspace.shared.open([URL(fileURLWithPath: log)], withApplicationAt: console, configuration: NSWorkspace.OpenConfiguration())
    }

    func updateActivationPolicy(windowOpen: Bool = false) {
        let regular = showInDock || windowOpen || WindowTracker.shared.open > 0
        let policy: NSApplication.ActivationPolicy = regular ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            DockTileView.reset()
            if regular { DockTileView.update(view.tile) }
        }
    }

    private func notificationAction(_ action: Notifier.Action) {
        switch action {
        case .showDetails:
            StatusItemBridge.shared.open()
        case .dismiss:
            perform(.dismiss)
        case .oneHourMore:
            perform(.switchOn(.hours(1)))
        }
    }
}

/// Counts open windows (first run, Settings, History), so the app shows in the Dock and the app switcher while one is
/// open, and leaves both when the last closes.
@MainActor
final class WindowTracker {
    static let shared = WindowTracker()
    var open = 0
}

/// Which first-run step to show; shared so the menu's Install guard… can open it at step 2.
@MainActor
@Observable
final class FirstRunState {
    static let shared = FirstRunState()
    var step = 1
}
