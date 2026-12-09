import AppKit
import LidguardKit
import ServiceManagement
import SwiftUI

/// The entry point. Two arguments run without drawing the app: `--unregister-login-item` (the cask's uninstall step)
/// and `--render-states DIR` (every menu state as PNGs, for review against the mockup).
@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--unregister-login-item") {
            try? SMAppService.mainApp.unregister()
            exit(0)
        }
        if let i = args.firstIndex(of: "--render-states"), i + 1 < args.count {
            MainActor.assumeIsolated { Gallery.render(to: URL(fileURLWithPath: args[i + 1])) }
            exit(0)
        }
        LidguardApp.main()
    }
}

struct LidguardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuPanel().environment(delegate.model)
        } label: {
            StatusLabel().environment(delegate.model)
        }
        .menuBarExtraStyle(.window)

        Window("History", id: "history") {
            HistoryWindow().environment(delegate.model)
        }
        .defaultSize(width: 720, height: 660)

        Settings {
            SettingsView().environment(delegate.model)
        }
    }
}

/// The status item: one template image (the glyph, and the time left in the timed state).
private struct StatusLabel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let v = model.view
        Image(nsImage: Images.statusItem(model.shownGlyph(v.glyph), text: v.barText))
            .accessibilityLabel(v.accessibilityLabel)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.openWindow = { [weak self] id in
            guard let self else { return }
            switch id {
            case "first-run": FirstRunWindow.show(self.model)
            case "settings": SettingsOpener.open()
            default: break
            }
        }
        model.start()
        if !model.firstRunDone, model.fixturePath == nil {
            FirstRunWindow.show(model)
        }
        // For checks, with a fixture only: open Settings on a tab (general, thresholds, guard, about) and, with
        // LIDGUARD_APP_SNAPSHOT, draw it into a PNG.
        if model.fixturePath != nil, let tab = ProcessInfo.processInfo.environment["LIDGUARD_APP_OPEN_SETTINGS"],
           ["general", "thresholds", "guard", "about"].contains(tab) {
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                model.openSettings(tab: tab)
                if let dir = ProcessInfo.processInfo.environment["LIDGUARD_APP_SNAPSHOT"] {
                    try? await Task.sleep(for: .milliseconds(1500))
                    LiveSnapshot.write(to: URL(fileURLWithPath: dir))
                }
            }
        }
        if ProcessInfo.processInfo.environment["LIDGUARD_APP_OPEN_MENU"] == "1" {
            Task {
                try? await Task.sleep(for: .seconds(2))
                StatusItemBridge.shared.open()
                if let dir = ProcessInfo.processInfo.environment["LIDGUARD_APP_SNAPSHOT"] {
                    // before the 2 s acknowledgement, so a trip is still on screen
                    try? await Task.sleep(for: .milliseconds(1200))
                    LiveSnapshot.write(to: URL(fileURLWithPath: dir))
                }
            }
        }
    }

    /// Quitting leaves lidguard as it is (the guard keeps watching); only a fan hold this app set is given back.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await model.prepareToQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { StatusItemBridge.shared.open() }
        return true
    }
}

/// Opens the Settings scene from outside a SwiftUI view (a notification, the fans' link, a check). macOS 14 no longer
/// answers showSettingsWindow:, so it goes through the app menu's own Settings item, which the scene puts there.
@MainActor
enum SettingsOpener {
    @discardableResult
    static func open() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let items = NSApp.mainMenu?.items.first?.submenu?.items ?? []
        if let item = items.first(where: { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command }), let action = item.action {
            return NSApp.sendAction(action, to: item.target, from: item)
        }
        return NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }
}

/// First run lives in an AppKit window so it can open at launch, before any SwiftUI scene has drawn.
@MainActor
enum FirstRunWindow {
    private static var window: NSWindow?

    static func show(_ model: AppModel) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let host = NSHostingController(rootView: FirstRunView(close: { close() }).environment(model))
        let w = NSWindow(contentViewController: host)
        w.title = "Welcome to lidguard"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        window = w
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated { window = nil }
        }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func close() { window?.close() }
}

/// For checks on a desk with no screen-recording grant: the running app draws its own live windows (the status item,
/// the open menu, any other window) into PNGs. Set LIDGUARD_APP_OPEN_MENU=1 and LIDGUARD_APP_SNAPSHOT=DIR.
@MainActor
enum LiveSnapshot {
    static func write(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var n = 0
        for window in NSApp.windows where window.isVisible {
            guard let view = window.contentView?.superview ?? window.contentView, view.bounds.width > 4 else { continue }
            let kind = window.className.contains("StatusBar") ? "status-item" : (window.title.isEmpty ? "panel" : window.title.lowercased().replacingOccurrences(of: " ", with: "-"))
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            n += 1
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("live-\(kind)-\(n).png"))
        }
        FileHandle.standardError.write(Data("live snapshot: \(n) windows into \(dir.path)\n".utf8))
    }
}
