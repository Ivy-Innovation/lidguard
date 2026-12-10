import AppKit
import LidguardKit
import SwiftUI

/// `lidguard --render-states DIR`: every menu state of the mockup's gallery, in light and dark, drawn by the app's own
/// views from fixture statuses (the mockup's: 14:58 on 7 Dec, a 2 h timer switched on at 14:40), plus the glyphs, the
/// app icon, the Dock tiles and the History window. For review against the mockup; it runs nothing.
@MainActor
enum Gallery {
    static let utc = TimeZone(identifier: "UTC")!
    static let now = ISO8601DateFormatter().date(from: "2026-12-07T14:58:00Z")!

    static func base(_ build: (inout Snapshot) -> Void = { _ in }) -> Snapshot {
        var s = Snapshot(version: "0.2.0", heartbeat: now.addingTimeInterval(-4))
        s.readings.at = now.addingTimeInterval(-4)
        s.fans = FanReport(supported: true, enabled: false,
                           fans: [Fan(id: 0, name: "Left", rpm: 1499, min: 1499, max: 5348), Fan(id: 1, name: "Right", rpm: 1502, min: 1499, max: 5776)])
        build(&s)
        return s
    }

    static func timer(_ s: inout Snapshot) {
        s.on = true
        s.mode = .timed
        s.since = now.addingTimeInterval(-18 * 60)
        s.until = now.addingTimeInterval(102 * 60)
        s.sleepDisabled = true
        s.readings.batteryTemp = .ok(33.2)
        s.readings.charge = .ok(76)
    }

    static var states: [(String, FoldInput)] {
        func doc(_ s: Snapshot, ack: Date? = nil, working: WorkingAction? = nil, refusal: RefusalEvent? = nil, lost: Bool = false) -> FoldInput {
            FoldInput(read: .document(s), now: now, acknowledgedOffAt: ack, working: working, refusal: refusal, passwordlessLost: lost, zone: utc)
        }
        let at1432 = now.addingTimeInterval(-26 * 60)
        return [
            ("01-off", doc(base { $0.lastOff = OffEvent(reason: "timer", at: now.addingTimeInterval(-138 * 60)) }, ack: now)),
            ("02-on-until-off", doc(base { s in s.on = true; s.mode = .indefinite; s.since = now.addingTimeInterval(-1080); s.sleepDisabled = true; s.readings.batteryTemp = .ok(33.2); s.readings.charge = .ok(76) })),
            ("03-on-timer", doc(base(timer))),
            ("04-on-warm", doc(base { s in
                timer(&s)
                s.readings = Readings(at: now.addingTimeInterval(-4), thermal: .ok(.moderate), batteryTemp: .ok(40.6), charge: .ok(22),
                                      power: .ok(.battery), lid: .ok(.open), lidRise: nil)
            })),
            ("05-tripped", doc(base { s in
                s.lastOff = OffEvent(reason: "battery-hot", at: at1432)
                s.readings = Readings(at: now.addingTimeInterval(-4), thermal: .ok(.moderate), batteryTemp: .ok(45.3), charge: .ok(71))
            })),
            ("06-timer-ended", doc(base { s in s.since = now.addingTimeInterval(-7200); s.lastOff = OffEvent(reason: "timer", at: now) })),
            ("07-refused", doc(base { $0.lock = .delay(seconds: 300) }, refusal: RefusalEvent(reason: "lock-delay"))),
            ("08-switching-on", doc(base(), working: .on(.hours(2)))),
            ("09-reading-status", FoldInput(read: .none, now: now, zone: utc)),
            ("10-not-installed", FoldInput(read: .notInstalled(nil), now: now, zone: utc)),
            ("11-stale", doc(base { s in timer(&s); s.heartbeat = now.addingTimeInterval(-180); s.readings.at = s.heartbeat })),
            ("12-off-failed", doc(base { s in
                s.sleepDisabled = true
                s.lastOff = OffEvent(reason: "battery-hot", at: now.addingTimeInterval(-30))
                s.readings = Readings(at: now.addingTimeInterval(-4), thermal: .ok(.moderate), batteryTemp: .ok(45.3), charge: .ok(71))
            })),
            ("13-password-needed", doc(base(), lost: true)),
            ("14-cli-missing", FoldInput(read: .cliMissing, now: now, zone: utc)),
            ("15-cli-unreadable", FoldInput(read: .unreadable("This app reads lidguard-status/1; lidguard 0.1.0 has no status --json."), now: now, zone: utc)),
            ("17-on-battery-warm", doc(base { s in
                timer(&s)
                s.readings.batteryTemp = .ok(39.5)
            })),
            ("18-cooling", doc(base { s in
                s.lastOff = OffEvent(reason: "battery-hot", at: at1432)
                s.readings = Readings(at: now.addingTimeInterval(-4), thermal: .ok(.nominal), batteryTemp: .ok(43.1), charge: .ok(58),
                                      power: .ok(.mains), lid: .ok(.open))
            }, ack: now)),
            ("19-guard-older", doc(base { s in s.version = "0.3.1"; s.guardInfo.version = "0.3.0" })),
            ("16-fans-held", doc(base { s in
                timer(&s)
                s.fans = FanReport(supported: true, enabled: true,
                                   fans: [Fan(id: 0, name: "Left", rpm: 3012, min: 1499, max: 5348, target: 3000),
                                          Fan(id: 1, name: "Right", rpm: 2994, min: 1499, max: 5776, target: 3000)])
                s.heldFans = HeldFans(rpm: 3000, until: now.addingTimeInterval(1500))
            })),
        ]
    }

    static func render(to dir: URL) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let hour = hourSeries()
        for (name, input) in states {
            let view = Fold.fold(input)
            let model = AppModel()
            if case .document(let s) = input.read { model.inject(s) }
            for dark in [false, true] {
                let panel = MenuPanel(fixed: view, fixedHistory: view.readings == nil ? nil : hour)
                    .environment(model)
                    .background(dark ? Color(white: 0.17) : Color(white: 0.965))
                write(panel, dark: dark, to: dir.appendingPathComponent("menu-\(name)-\(dark ? "dark" : "light").png"))
            }
        }
        // the status item in each glyph, light and dark
        let strip = HStack(spacing: 18) {
            ForEach(Array(glyphStates.enumerated()), id: \.offset) { _, g in
                VStack(spacing: 6) {
                    Image(nsImage: Images.statusItem(g.0, text: g.1)).renderingMode(.template)
                    Text(g.2).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        for dark in [false, true] {
            write(strip.background(dark ? Color(white: 0.12) : Color(white: 0.93)), dark: dark,
                  to: dir.appendingPathComponent("glyphs-\(dark ? "dark" : "light").png"))
        }
        let drain = HStack(spacing: 10) {
            ForEach((1...8).reversed(), id: \.self) { e in
                VStack(spacing: 4) {
                    Image(nsImage: Images.glyph(GlyphSpec(kind: .timer, fill: Double(e) / 8), points: 36)).renderingMode(.template)
                    Text("\(e)/8").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        write(drain.background(Color.white), dark: false, to: dir.appendingPathComponent("glyph-drain-eighths.png"))
        // every frame of every glyph, magnified on whole pixels, in light and dark
        let frames = VStack(alignment: .leading, spacing: 10) {
            ForEach(GlyphKind.allCases, id: \.self) { kind in
                HStack(spacing: 10) {
                    Text(kind.rawValue).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 150, alignment: .leading)
                    ForEach(0..<Glyph.frameCount(kind), id: \.self) { f in
                        Image(nsImage: Images.glyph(GlyphSpec(kind: kind, fill: kind == .timer ? 5.0 / 8 : 1, frame: f), points: 54))
                            .renderingMode(.template)
                    }
                }
            }
        }
        .padding(14)
        for dark in [false, true] {
            write(frames.background(dark ? Color(white: 0.12) : Color(white: 0.96)), dark: dark,
                  to: dir.appendingPathComponent("glyph-frames-\(dark ? "dark" : "light").png"))
        }
        let tiles = HStack(spacing: 16) {
            ForEach(Array([DockTile.off, .on, .timed("1:42"), .tripped, .unhealthy].enumerated()), id: \.offset) { _, t in
                Image(nsImage: Images.appIcon(AppIconDrawing.dockOptions(for: t), pixels: 256)).resizable().frame(width: 96, height: 96)
            }
        }
        .padding(14)
        write(tiles.background(Color(white: 0.85)), dark: false, to: dir.appendingPathComponent("dock-tiles.png"))
        if let png = AppIconDrawing.png(pixels: 1024) { try? png.write(to: dir.appendingPathComponent("app-icon-1024.png")) }
        // the notifications' pixel art
        let art = HStack(spacing: 12) {
            ForEach(NotificationArt.allCases, id: \.self) { a in
                VStack(spacing: 4) {
                    if let png = a.png(), let image = NSImage(data: png) {
                        Image(nsImage: image).resizable().interpolation(.none).frame(width: 64, height: 64)
                    }
                    Text(a.rawValue).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        write(art.background(Color(white: 0.93)), dark: false, to: dir.appendingPathComponent("notification-art.png"))
        // first run, each step, from the off fixture with the guard installed
        let firstModel = AppModel()
        firstModel.inject(base())
        for step in 1...4 {
            FirstRunState.shared.step = step
            for dark in [false, true] {
                write(FirstRunView(close: {}).environment(firstModel).background(dark ? Color(white: 0.16) : Color(white: 0.95)), dark: dark,
                      to: dir.appendingPathComponent("first-run-\(step)-\(dark ? "dark" : "light").png"))
            }
        }
        FirstRunState.shared.step = 1
        // Settings, each tab, from the timed fixture (fan control off in the config, on a Mac that supports it)
        let settingsModel = AppModel()
        settingsModel.inject(base(timer))
        for tab in ["general", "thresholds", "guard", "about"] {
            settingsModel.settingsTab = tab
            for dark in [false, true] {
                write(SettingsView().environment(settingsModel).background(dark ? Color(white: 0.16) : Color(white: 0.95)), dark: dark,
                      to: dir.appendingPathComponent("settings-\(tab)-\(dark ? "dark" : "light").png"))
            }
        }
        if let h = weekSeries() {
            let model = AppModel()
            model.inject(base())
            for dark in [false, true] {
                write(HistoryWindow(fixed: h).environment(model).frame(width: 720, height: 660)
                    .background(dark ? Color(white: 0.15) : Color.white), dark: dark,
                      to: dir.appendingPathComponent("history-\(dark ? "dark" : "light").png"))
            }
        }
        print("rendered into \(dir.path)")
    }

    static let glyphStates: [(GlyphSpec, String?, String)] = [
        (GlyphSpec(kind: .off), nil, "off"), (GlyphSpec(kind: .on), nil, "guarding"), (GlyphSpec(kind: .timer, fill: 7.0 / 8), "1:42", "timer"),
        (GlyphSpec(kind: .heatWarning), "1:42", "heat"), (GlyphSpec(kind: .batteryWarning), "1:42", "battery"),
        (GlyphSpec(kind: .tripped), nil, "tripped"), (GlyphSpec(kind: .cooling), nil, "cooling"), (GlyphSpec(kind: .unhealthy), nil, "unhealthy"),
        (GlyphSpec(kind: .off, opacity: 0.5), nil, "working"),
    ]

    static func write<V: View>(_ view: V, dark: Bool, to url: URL) {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// A last hour shaped like the mockup's: warming slowly, a trip at the end of the warm state.
    static func hourSeries() -> HistorySeries {
        let from = now.addingTimeInterval(-3600)
        var points: [HistorySeries.Point] = []
        for i in 0..<120 {
            let t = from.addingTimeInterval(Double(i) * 30)
            let c = 31 + 2.2 * sin(Double(i) / 30) + Double(i) / 90
            let level: ThermalLevel = i > 70 && i < 95 ? .moderate : .nominal
            points.append(.init(date: t, on: i > 36, thermal: level, batteryC: c, chargePct: 90 - i / 10, fanRPM: 1499 + (level == .moderate ? 900 : 0), fans: []))
        }
        let events = [HistorySeries.Event(date: from.addingTimeInterval(36 * 30), kind: .on, reason: "timed", label: "Switched on with a timer")]
        return HistorySeries(from: from, to: now, stepSeconds: 0, points: points, events: events, trips: 0, batteryMax: points.compactMap(\.batteryC).max(), fanCount: 2)
    }

    static func weekSeries() -> HistorySeries? {
        let to = now, from = now.addingTimeInterval(-86400)
        var points: [HistorySeries.Point] = []
        var events: [HistorySeries.Event] = []
        for i in 0..<288 {
            let t = from.addingTimeInterval(Double(i) * 300)
            let on = (60..<140).contains(i) || (200..<246).contains(i)
            let warmth = on ? Double(i % 80) / 10 : 0
            let level: ThermalLevel = warmth > 6 ? .heavy : warmth > 3.5 ? .moderate : .nominal
            let c = 30 + warmth + 1.5 * sin(Double(i) / 20)
            points.append(.init(date: t, on: on, thermal: i == 150 ? nil : level, batteryC: c, chargePct: max(20, 100 - (on ? (i % 80) : 0)),
                                fanRPM: 1499 + Int(warmth * 450), fans: []))
        }
        events.append(.init(date: from.addingTimeInterval(60 * 300), kind: .on, reason: "timed", label: "Switched on with a timer"))
        events.append(.init(date: from.addingTimeInterval(140 * 300), kind: .trip, reason: "battery-hot", label: "Switched off by the guard: battery at 45.30 C (limit 45 C)"))
        events.append(.init(date: from.addingTimeInterval(200 * 300), kind: .on, reason: "indefinite", label: "Switched on until switched off"))
        events.append(.init(date: from.addingTimeInterval(246 * 300), kind: .off, reason: "asked", label: "Switched off"))
        return HistorySeries(from: from, to: to, stepSeconds: 300, points: points, events: events, trips: 1,
                             batteryMax: points.compactMap(\.batteryC).max(), fanCount: 2)
    }
}

extension AppModel {
    /// For the gallery only: a status shown without running anything.
    func inject(_ s: Snapshot) {
        injectForGallery(s)
    }
}
