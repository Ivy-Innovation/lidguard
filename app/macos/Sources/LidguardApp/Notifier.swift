import AppKit
import LidguardKit
import UserNotifications

/// Local notifications from NotificationPlanner's specs: time-sensitive with a sound for a trip, passive for the timer,
/// active for faults. Permission is asked at the end of first run, not at launch.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    enum Action { case showDetails, dismiss, oneHourMore }

    var onAction: ((Action) -> Void)?

    private var center: UNUserNotificationCenter? {
        // a bare executable (swift run) has no bundle identifier, and the notification centre needs one
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    func setUp() {
        guard let center else { return }
        center.delegate = self
        let details = UNNotificationAction(identifier: "details", title: "Show details", options: [.foreground])
        let dismiss = UNNotificationAction(identifier: "dismiss", title: "Dismiss", options: [])
        let more = UNNotificationAction(identifier: "more", title: "Switch on for 1 h more", options: [])
        let add = UNNotificationAction(identifier: "more", title: "Add 1 h", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: NotificationSpec.Category.trip.rawValue, actions: [details, dismiss], intentIdentifiers: []),
            UNNotificationCategory(identifier: NotificationSpec.Category.timer.rawValue, actions: [more], intentIdentifiers: []),
            UNNotificationCategory(identifier: NotificationSpec.Category.fault.rawValue, actions: [details], intentIdentifiers: []),
            UNNotificationCategory(identifier: NotificationSpec.Category.fiveMinutes.rawValue, actions: [add], intentIdentifiers: []),
        ])
    }

    func requestPermission() {
        center?.requestAuthorization(options: [.alert, .sound, .timeSensitive]) { _, _ in }
    }

    func send(_ spec: NotificationSpec) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = spec.title
        content.subtitle = spec.subtitle
        content.body = spec.body
        content.categoryIdentifier = spec.category.rawValue
        content.sound = spec.sound ? .default : nil
        switch spec.level {
        case .timeSensitive: content.interruptionLevel = .timeSensitive
        case .active: content.interruptionLevel = .active
        case .passive, .none: content.interruptionLevel = .passive
        }
        center.add(UNNotificationRequest(identifier: spec.id, content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let action: Action?
        switch response.actionIdentifier {
        case "details", UNNotificationDefaultActionIdentifier: action = .showDetails
        case "dismiss": action = .dismiss
        case "more": action = .oneHourMore
        default: action = nil
        }
        if let action {
            DispatchQueue.main.async { self.onAction?(action) }
        }
        completionHandler()
    }
}

/// The NSStatusItem behind SwiftUI's MenuBarExtra: its VoiceOver label ("lidguard, on until 16:40, 1 hour 42 minutes
/// left"), and opening the menu from a notification's Show details.
@MainActor
final class StatusItemBridge {
    static let shared = StatusItemBridge()
    private var label = "lidguard"

    private var button: NSStatusBarButton? {
        for window in NSApp.windows where window.className.contains("NSStatusBarWindow") {
            if let button = window.contentView?.subviews.compactMap({ $0 as? NSStatusBarButton }).first ?? window.contentView as? NSStatusBarButton {
                return button
            }
            if let found = window.contentView.flatMap(findButton) { return found }
        }
        return nil
    }

    private func findButton(_ view: NSView) -> NSStatusBarButton? {
        if let b = view as? NSStatusBarButton { return b }
        for sub in view.subviews { if let b = findButton(sub) { return b } }
        return nil
    }

    func update(label: String) {
        self.label = label
        button?.setAccessibilityLabel(label)
        button?.toolTip = nil
    }

    func open() {
        guard let button else { return }
        button.setAccessibilityLabel(label)
        button.performClick(nil)
    }

    /// The status item's frame on screen, for screenshots.
    var frame: NSRect? {
        guard let button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }
}
