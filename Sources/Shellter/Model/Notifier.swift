import AppKit
import Combine
import UserNotifications

/// macOS notifications for tabs that need the user while Shellter is in the background.
/// Each tab has at most one notification: a new one replaces the old one. A click opens
/// the tab. Settings → Window → Notifications.
final class Notifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private static let key = "SystemNotifications"

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.key) }
    }

    /// Opens the tab with this ID (set by the app delegate).
    var onOpen: ((UUID) -> Void)?

    private override init() {
        enabled = UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true
        super.init()
    }

    /// Notifications and the Dock badge need the same permission: macOS hides the badge
    /// of an app that asked for notifications without `.badge`.
    private static let options: UNAuthorizationOptions = [.alert, .sound, .badge]

    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // A user who allowed notifications before Shellter asked for badges: ask again
        // with `.badge` (no prompt once the user decided), so System Settings shows the
        // badge switch. A new user sees the prompt with the first notification, not at launch.
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus != .notDetermined,
                  settings.badgeSetting != .enabled else { return }
            center.requestAuthorization(options: Self.options) { _, _ in }
        }
    }

    /// Shows a notification for the tab `tab`, but only while Shellter is not the active app:
    /// else the sidebar shows the same.
    func post(tab: UUID, title: String, subtitle: String, body: String) {
        guard enabled, !NSApp.isActive else { return }
        let center = UNUserNotificationCenter.current()
        // Asks for permission the first time only.
        center.requestAuthorization(options: Self.options) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.subtitle = subtitle
            content.body = body
            content.sound = .default
            content.threadIdentifier = tab.uuidString
            content.userInfo = ["tab": tab.uuidString]
            center.add(UNNotificationRequest(identifier: tab.uuidString, content: content, trigger: nil))
        }
    }

    /// The user looked at the tab: its notification is old news.
    func remove(tab: UUID) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [tab.uuidString])
    }

    // MARK: UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let id = (response.notification.request.content.userInfo["tab"] as? String).flatMap(UUID.init)
        DispatchQueue.main.async { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            if let id { self?.onOpen?(id) }
            done()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([])   // Shellter is in front: the sidebar shows it.
    }
}
