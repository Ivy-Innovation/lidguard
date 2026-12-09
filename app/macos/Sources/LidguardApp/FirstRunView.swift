import LidguardKit
import ServiceManagement
import SwiftUI

/// First run, four steps in a small window (lidguard-menubar.md, "First run"): before you start, install the guard with
/// passwordless as the recommended choice, the screen lock, ready.
struct FirstRunView: View {
    @Environment(AppModel.self) private var model
    let close: () -> Void
    @Bindable private var state = FirstRunState.shared
    @State private var agreed = false
    @State private var passwordless = true
    @State private var installing = false
    @State private var installFailed = false
    @State private var openAtLogin = true
    @State private var showInDock = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                ForEach(1...4, id: \.self) { i in
                    Capsule().fill(i <= state.step ? Color.accentColor : Color.primary.opacity(0.15)).frame(height: 4)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(state.step) of 4")
            switch state.step {
            case 1: before
            case 2: install
            case 3: lock
            default: ready
            }
        }
        .padding(24)
        .frame(width: 520)
        .onAppear { WindowTracker.shared.open += 1; model.updateActivationPolicy(); NSApp.activate(ignoringOtherApps: true) }
        .onDisappear { WindowTracker.shared.open -= 1; model.updateActivationPolicy() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refreshSoon() }
    }

    private var guardInstalled: Bool { model.snapshot?.guardInfo.installed ?? false }

    private var before: some View {
        VStack(alignment: .leading, spacing: 12) {
            NightHero()
            Text("Keep your Mac running with the lid closed").font(Fonts.heading(20))
            Text("lidguard keeps the Mac running with its lid closed, only when you ask and only for as long as you ask. A guard runs as root every 30 seconds and switches it off on heat, a low battery, a lid that keeps warming on battery (a bag), a sensor it cannot read, or the end of your time.")
                .fixedSize(horizontal: false, vertical: true)
            Text(Copy.safetyLine).fontWeight(.semibold)
            Toggle("I will keep the Mac on a hard, open surface while lidguard is on.", isOn: $agreed).toggleStyle(.checkbox)
            footer(back: false) {
                Button("Continue") { state.step = 2 }.keyboardShortcut(.defaultAction).disabled(!agreed)
            }
        }
    }

    private var install: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Install the guard").font(Fonts.heading(20))
            copyText("The guard switches lid-closed running off when it gets risky, and puts sleep back after a restart or a crash. It installs `/usr/local/libexec/lidguard-guard` (root, every 30 s and at boot), two LaunchDaemons and `/var/db/lidguard/`.")
                .fixedSize(horizontal: false, vertical: true)
            if model.cliPath == nil {
                let command = Copy.installCommand
                Text("lidguard command not found").fontWeight(.semibold)
                copyText("Install it with Homebrew from the \(Copy.tap) tap (Copy command puts it on the clipboard), then come back here. This step checks again each time the app becomes active.")
                Button(Copy.Command.copyCommand) { model.perform(.copy(command)) }
            } else {
                Choice(selected: passwordless, title: "Passwordless", recommended: true,
                       detail: "Your admin password once, now, and never again: lidguard switches on and off, changes thresholds and repairs itself with no prompt. Your account may run the lidguard guard as root without a password. Nothing else: not a shell, not `pmset`.") {
                    passwordless = true
                }
                Choice(selected: !passwordless, title: "Ask each time", recommended: false,
                       detail: "The admin password for every switch on or off, threshold change and repair.") {
                    passwordless = false
                }
                if guardInstalled {
                    let pw = model.snapshot?.guardInfo.passwordless == true
                    Label(pw ? "Guard installed, passwordless on. That was the last password prompt." : "Guard installed. macOS asks for your password for each change.",
                          systemImage: "checkmark.circle.fill").foregroundStyle(Band.normal.colour)
                }
                if installFailed { Text("The guard was not installed. Try again, or run `lidguard install` in Terminal.").foregroundStyle(.secondary) }
            }
            footer(back: true) {
                if guardInstalled {
                    if passwordless && model.snapshot?.guardInfo.passwordless == false {
                        Button(Copy.Command.turnOnPasswordless) { Task { await model.turnOnPasswordless() } }
                    }
                    Button("Continue") { state.step = 3 }.keyboardShortcut(.defaultAction)
                } else {
                    if installing { ProgressView().controlSize(.small) }
                    Button(Copy.Command.installGuard) {
                        installing = true
                        Task {
                            installFailed = !(await model.install(passwordless: passwordless))
                            installing = false
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(installing || model.cliPath == nil)
                }
            }
        }
    }

    private var lock: some View {
        let lockState = model.snapshot?.lock ?? .unknown
        let required = (model.snapshot?.thresholds["REQUIRE_IMMEDIATE_LOCK"] ?? 1) == 1
        return VStack(alignment: .leading, spacing: 12) {
            Text("Screen lock").font(Fonts.heading(20))
            Text("With the lid closed and sleep off, the Mac stays unlocked until the screen lock starts. lidguard turns the display off when the lid closes, so the lock must start at once.")
                .fixedSize(horizontal: false, vertical: true)
            if lockState == .immediate {
                Label("The screen locks immediately when the display turns off.", systemImage: "checkmark.circle.fill").foregroundStyle(Band.normal.colour)
            } else if let s = model.snapshot {
                let key = lockState == .off ? "lock-off" : (lockState == .unknown ? "lock-unknown" : "lock-delay")
                let line = Fold.refusalLine(key, s)
                HStack(alignment: .top, spacing: 8) {
                    BandMark(band: .warm).padding(.top, 4)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.reason).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                        Text("\(line.todo) lidguard refuses to switch on until it is.").foregroundStyle(.secondary)
                    }
                }
            }
            footer(back: true) {
                if lockState == .immediate {
                    Button("Continue") { state.step = 4 }.keyboardShortcut(.defaultAction)
                } else {
                    if !required { Button("Skip") { state.step = 4 } }
                    Button("Check again") { model.refreshSoon() }
                    Button(Copy.Command.openLockScreen) { model.perform(.openLockScreen) }.keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Spacer()
                Image(nsImage: Images.appIcon(AppIconDrawing.dockOptions(for: .on), pixels: 256)).resizable().frame(width: 96, height: 96)
                Spacer()
            }
            .accessibilityHidden(true)
            Text("lidguard is ready").font(Fonts.heading(20)).frame(maxWidth: .infinity)
            Text("It lives in the menu bar. Choose a length there when you want the Mac to keep running with the lid closed.")
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            if model.snapshot?.guardInfo.passwordless == true {
                Label("Passwordless is on. lidguard will not ask for your password again.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Band.normal.colour)
            }
            Toggle("Open lidguard at login", isOn: $openAtLogin).toggleStyle(.checkbox)
            Toggle("Show lidguard in the Dock", isOn: $showInDock).toggleStyle(.checkbox)
            footer(back: true) {
                Button("Done") {
                    if openAtLogin { try? SMAppService.mainApp.register() }
                    model.showInDock = showInDock
                    model.firstRunDone = true
                    model.notifier.requestPermission()
                    close()
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        StatusItemBridge.shared.open()
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func footer<Buttons: View>(back: Bool, @ViewBuilder _ buttons: () -> Buttons) -> some View {
        HStack {
            if back { Button("Back") { state.step = max(1, state.step - 1) } }
            Spacer()
            buttons()
        }
        .padding(.top, 6)
    }
}

/// First run's opening: the guard on the night ground with the landing page's line, the thermal rule, and the four
/// steps with the site's pixel icons.
struct NightHero: View {
    static let steps: [(String, String)] = [("icon-install", "Install"), ("icon-on", "Switch on"), ("icon-close", "Close the lid"),
                                            ("icon-watch", "The guard watches")]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 16) {
                PixelImage(name: "mascot", scale: 4, night: true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Close the lid.").font(Fonts.heading(19)).foregroundStyle(.white)
                    Text("Keep it running, under guard.").font(Fonts.heading(19)).foregroundStyle(Color("thermal-mint", bundle: .main))
                }
                Spacer(minLength: 0)
            }
            Capsule().fill(LinearGradient(colors: [Color("thermal-cool", bundle: .main), Color("thermal-mint", bundle: .main),
                                                   Color("thermal-warm", bundle: .main), Color("thermal-hot", bundle: .main)],
                                          startPoint: .leading, endPoint: .trailing))
                .frame(height: 3)
            HStack(spacing: 8) {
                ForEach(Self.steps, id: \.0) { step in
                    VStack(spacing: 6) {
                        PixelImage(name: step.0, scale: 2, night: true)
                        Text(step.1).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.white.opacity(0.85))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color("night", bundle: .main)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Install, switch on, close the lid, and the guard watches.")
    }
}

private struct Choice: View {
    let selected: Bool
    let title: String
    let recommended: Bool
    let detail: String
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle").foregroundStyle(selected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).fontWeight(.semibold)
                        if recommended {
                            Text("Recommended").font(.system(size: 10, weight: .semibold)).padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.15))).foregroundStyle(Color.accentColor)
                        }
                    }
                    copyText(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)\(recommended ? ", recommended" : "")")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
