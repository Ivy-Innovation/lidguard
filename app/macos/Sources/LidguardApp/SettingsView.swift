import AppKit
import LidguardKit
import ServiceManagement
import SwiftUI

/// Settings: General, Thresholds, Guard and About (lidguard-menubar.md, "Settings").
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            GeneralTab().tabItem { TabLabel(title: "General", sprite: "chip-app", scale: 3) }.tag("general")
            ThresholdsTab().tabItem { TabLabel(title: "Thresholds", sprite: "rule-heat", scale: 2) }.tag("thresholds")
            GuardTab().tabItem { TabLabel(title: "Guard", sprite: "chip-guard", scale: 3) }.tag("guard")
            AboutTab().tabItem { TabLabel(title: "About", sprite: "mascot-small", scale: 2) }.tag("about")
        }
        .frame(width: 560)
        .onAppear { WindowTracker.shared.open += 1; model.updateActivationPolicy() }
        .onDisappear { WindowTracker.shared.open -= 1; model.updateActivationPolicy() }
    }
}

/// A Settings tab's label: its pixel icon, 24 pt on whole points, and its title.
private struct TabLabel: View {
    let title: String
    let sprite: String
    let scale: Int
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Label {
            Text(title)
        } icon: {
            let palette = scheme == .dark ? PixelPalette.dark : PixelPalette.light
            Image(nsImage: Images.sprite(sprite, scale: scale, palette: palette, paletteName: scheme == .dark ? "dark" : "light"))
                .interpolation(.none)
        }
    }
}

private struct GeneralTab: View {
    @Environment(AppModel.self) private var model
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var model = model
        Form {
            Toggle("Open at login", isOn: $openAtLogin)
                .onChange(of: openAtLogin) { _, on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {
                        openAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            Picker("Default length", selection: $model.defaultLengthHours) {
                ForEach([1, 2, 4, 8], id: \.self) { Text("\($0) h").tag($0) }
            }
            Text("Used by the switch at the top of the menu.").font(.caption).foregroundStyle(.secondary)
            Toggle("Show time left in the menu bar", isOn: $model.showTimeInMenuBar)
            Picker("Animate the menu-bar icon", selection: $model.glyphAnimation) {
                Text("Always").tag(GlyphAnimation.Policy.always)
                Text("Warnings only").tag(GlyphAnimation.Policy.warningsOnly)
                Text("Never").tag(GlyphAnimation.Policy.never)
            }
            Text("Warnings only: the heat and battery badges and cooling move; Always adds the guard's blink. Never with Reduce Motion on.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Show in Dock", isOn: $model.showInDock)
            Text("Off: lidguard lives in the menu bar only.").font(.caption).foregroundStyle(.secondary)
            Toggle("Five minutes left notification", isOn: $model.fiveMinutesNotice)
            FanControlRow()
            LabeledContent("Notifications") {
                Button("Open Notifications settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            LabeledContent("lidguard command") {
                VStack(alignment: .trailing, spacing: 4) {
                    Text(model.cliPath.map { "\($0), version \(model.cliVersion ?? "unknown")" } ?? "not found")
                        .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    HStack {
                        if !model.customCLIPath.isEmpty { Button("Use the default") { model.customCLIPath = "" } }
                        Button("Choose…") { choose() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the lidguard command"
        if panel.runModal() == .OK, let path = panel.url?.path {
            if CLILocation.acceptable(path) {
                model.customCLIPath = path
            } else {
                model.actionNote = "That is not an executable file at a plain path."
            }
        }
    }
}

/// Fan control: off by default, the README's warning in one line, and `lidguard config FAN_CONTROL 1|0` behind the
/// switch (no prompt with passwordless on, one administrator dialog otherwise).
private struct FanControlRow: View {
    @Environment(AppModel.self) private var model
    @State private var busy = false

    var body: some View {
        let fans = model.snapshot?.fans
        let installed = model.snapshot?.guardInfo.installed == true
        let possible = installed && (fans?.supported ?? false) && !(fans?.fans.isEmpty ?? true)
        VStack(alignment: .leading, spacing: 4) {
            Toggle(Copy.Fans.controlSwitch, isOn: Binding(get: { model.fanControlOn }, set: { on in
                busy = true
                Task {
                    await model.setFanControl(on)
                    busy = false
                }
            }))
            .disabled(!possible || busy || model.fixturePath != nil)
            Text(Copy.Fans.controlWarning).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !installed {
                Text("Install the guard first: it is the guard that holds and returns the fans.").font(.caption).foregroundStyle(.secondary)
            } else if !possible {
                Text(fans?.fans.isEmpty ?? true ? Copy.Fans.noFans : Copy.Fans.unsupported).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Every key `lidguard status` reports under `thresholds`, with its value in force, its default and its range, as a
/// stepper. The ranges are the guard's, read from status, never copied into the app.
private struct ThresholdsTab: View {
    @Environment(AppModel.self) private var model
    @State private var edits: [String: Int] = [:]
    @State private var applying = false

    static let labels: [String: (String, (Int) -> String)] = [
        "MAX_HOURS": ("Longest time", { "Lengths up to \($0) h are offered." }),
        "BATTERY_HOT_C": ("Battery hot", { "Switches off at once at \($0) °C." }),
        "BATTERY_WARM_C": ("Battery warm mark", { _ in "Must stay below the hot mark." }),
        "BATTERY_WARM_SECONDS": ("Battery warm for", { "Switches off after \($0) s at or over the warm mark." }),
        "BATTERY_LOW_PCT": ("Charge floor on battery", { "Switches off on battery at or under \($0)%." }),
        "THERMAL_HEAVY_SECONDS": ("Thermal pressure Heavy for", { "Switches off after \($0) s at Heavy." }),
        "LID_RISE_C": ("Lid warming rise", { "A rise of \($0) °C, lid closed on battery, counts as a bag." }),
        "LID_RISE_SECONDS": ("Lid warming window", { "Over the last \(max(1, $0 / 60)) min." }),
        "UNREAD_SECONDS": ("Unread for", { "Switches off after \($0) s without a reading it needs." }),
        "INTEL_SPEED_HEAVY_PCT": ("Intel speed limit for Heavy", { "A CPU speed limit at or below \($0)% counts as Heavy." }),
        "REQUIRE_IMMEDIATE_LOCK": ("Require immediate screen lock", { $0 == 1 ? "Refuses to switch on otherwise." : "Warns only." }),
        "NOTIFY": ("Notify on switch-off", { $0 == 1 ? "On (the guard leaves it to this app while it runs)." : "Log only." }),
        "INTERVAL_SECONDS": ("Time between passes", { "The guard makes a pass every \($0) s." }),
        "FAN_CONTROL": ("Fan control", { $0 == 1 ? "lidguard may hold the fans at a speed you choose." : "lidguard never writes a fan." }),
        "FAN_HOLD_MINUTES": ("Fan hold", { "A fan hold ends after \($0) min unless renewed." }),
        "HISTORY": ("Record history", { $0 == 1 ? "The guard records its readings on every pass." : "No history is recorded." }),
        "HISTORY_DAYS": ("Keep history for", { "\($0) days." }),
    ]

    var body: some View {
        let t = model.snapshot?.thresholds ?? Thresholds()
        let keys = orderedKeys(t)
        let passwordless = (model.snapshot?.guardInfo.passwordless ?? false) && (model.snapshot?.passwordlessWorking ?? false)
        VStack(alignment: .leading, spacing: 8) {
            Form {
                ForEach(keys, id: \.self) { key in
                    if let e = t.entry(key) { row(key, e) }
                }
            }
            .formStyle(.grouped)
            .frame(height: 380)
            ForEach(t.notes, id: \.self) { Text($0).font(.system(size: 11, design: .monospaced)).foregroundStyle(Band.warm.colour) }
            copyText("Values and ranges come from the guard (`lidguard status --json`). The guard reads `/etc/lidguard.conf` on every pass, so a change applies within one interval.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if let note = model.actionNote { copyText(note).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Restore defaults…") {
                    for k in keys { if let e = t.entry(k) { edits[k] = e.defaultValue } }
                }
                Button(passwordless ? "Apply" : "Apply…") {
                    let changes = edits.filter { t.entry($0.key)?.value != $0.value }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
                    guard !changes.isEmpty else { return }
                    applying = true
                    Task {
                        await model.applyThresholds(changes)
                        edits = [:]
                        applying = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(applying || edits.allSatisfy { t.entry($0.key)?.value == $0.value })
            }
        }
        .padding(16)
    }

    private func orderedKeys(_ t: Thresholds) -> [String] {
        let present = Set(t.entries.keys)
        var keys = Thresholds.order.filter { present.isEmpty || present.contains($0) }
        keys += present.subtracting(keys).sorted()
        if !(model.snapshot?.intel ?? false) { keys.removeAll { $0 == "INTEL_SPEED_HEAVY_PCT" } }
        return keys
    }

    @ViewBuilder private func row(_ key: String, _ e: Threshold) -> some View {
        let value = edits[key] ?? e.value
        let label = Self.labels[key]
        let unit = key.hasSuffix("_C") ? " °C" : key.hasSuffix("_PCT") ? "%" : key.hasSuffix("_SECONDS") ? " s" : key.hasSuffix("_HOURS") ? " h" : key.hasSuffix("_MINUTES") ? " min" : key.hasSuffix("_DAYS") ? " d" : ""
        let binary = e.min == 0 && e.max == 1
        LabeledContent {
            if binary {
                Toggle("", isOn: Binding(get: { value == 1 }, set: { edits[key] = $0 ? 1 : 0 })).labelsHidden().toggleStyle(.switch).controlSize(.small)
            } else {
                Stepper(value: Binding(get: { value }, set: { edits[key] = $0 }), in: e.min...e.max, step: e.max - e.min >= 600 ? 30 : 1) {
                    Text("\(value)\(unit)").monospacedDigit().foregroundStyle(value != e.value ? Color.accentColor : .primary)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(label?.0 ?? key)
                    Text(key).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                }
                Text("\(label?.1(value) ?? "") Default \(e.defaultValue)\(unit), range \(e.min) to \(e.max)\(unit).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct GuardTab: View {
    @Environment(AppModel.self) private var model
    @State private var confirmUninstall = false

    var body: some View {
        let s = model.snapshot
        let g = s?.guardInfo
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                let installed = g?.installed == true
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color("night", bundle: .main))
                    .frame(width: 56, height: 56)
                    .overlay(PixelImage(name: installed ? "mascot" : "mascot-blink", scale: 3, night: true,
                                        grey: !installed || model.view.key == .stale))
                VStack(alignment: .leading, spacing: 2) {
                    Text(installed ? "The guard is watching" : "The guard is not installed").font(Fonts.heading(15))
                    Text(installed ? "It makes a pass every \(s?.thresholds["INTERVAL_SECONDS"] ?? 30) s, on or off, and puts sleep back at every boot."
                         : "Install it from first run or with lidguard install.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Form {
                LabeledContent("Guard") {
                    status(g?.installed == true ? "installed" : "not installed", ok: g?.installed == true)
                }
                Text("At \(g?.path ?? "/usr/local/libexec/lidguard-guard"), version \(s?.version ?? "unknown")")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Last pass") {
                    Text(s?.heartbeat.map { Format.clock($0) + " (" + Format.age(Date().timeIntervalSince($0)) + " ago)" } ?? "none recorded")
                        .monospacedDigit()
                }
                LabeledContent("Reset job") { status(g?.resetJob == true ? "loaded" : "not loaded", ok: g?.resetJob == true) }
                Text("io.ivy.lidguard.reset, at boot and every 5 min").font(.caption).foregroundStyle(.secondary)
                LabeledContent("Passwordless") {
                    HStack {
                        let on = g?.passwordless == true && s?.passwordlessWorking == true
                        status(on ? "on" : (g?.passwordless == true ? "not working" : "off"), ok: on)
                        if on {
                            Button("Turn off passwordless") { Task { await model.turnOffPasswordless() } }
                        } else {
                            Button(Copy.Command.turnOnPasswordless) { Task { await model.turnOnPasswordless() } }
                        }
                    }
                }
                copyText("Your account may run the lidguard guard as root through `sudo -n`, nothing else (`/etc/sudoers.d/lidguard`).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            if let note = model.actionNote { copyText(note).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button(Copy.Command.openLog) { model.openLog() }
                Spacer()
                Button(Copy.Command.repairGuard) { Task { await model.upkeep(Argv.repair, done: "Guard repaired.") } }
                Button(Copy.Command.uninstall) { confirmUninstall = true }
            }
        }
        .padding(16)
        .confirmationDialog("Uninstall lidguard?", isPresented: $confirmUninstall) {
            Button("Uninstall", role: .destructive) { Task { await model.uninstall() } }
        } message: {
            Text("This switches lid-closed running off, unloads both LaunchDaemons, and removes the guard, both plists, the state directory and the sudoers file. It leaves the log and /etc/lidguard.conf.")
        }
    }

    private func status(_ word: String, ok: Bool) -> some View {
        HStack(spacing: 4) {
            BandMark(band: ok ? .normal : .unread)
            Text(word).fontWeight(.semibold).foregroundStyle(ok ? Band.normal.colour : Band.unread.colour)
        }
    }
}

private struct AboutTab: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: Images.appIcon(pixels: 256)).resizable().frame(width: 84, height: 84).accessibilityHidden(true)
            Text("lidguard").font(Fonts.heading(17))
            Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.1") (MIT licence)")
                .foregroundStyle(.secondary)
            Text(Copy.safetyLine).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            Link("github.com/Ivy-Innovation/lidguard", destination: URL(string: Copy.tapURL)!)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}
