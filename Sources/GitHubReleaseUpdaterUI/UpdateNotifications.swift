import Foundation
import UserNotifications

/// Posts the "update available" and "updated" notifications and reports clicks on the first one.
/// `onOpenUpdate` and `log` are set once by `UpdateController.init`, before any callback can run.
final class UpdateNotifications: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let availableID = "GitHubReleaseUpdater.available"
    static let updatedID = "GitHubReleaseUpdater.updated"

    var onOpenUpdate: (@Sendable () -> Void)?
    var log: @Sendable (String) -> Void = { _ in }

    /// `UNUserNotificationCenter.current()` crashes in a process that is not an app bundle (`swift run`, tests).
    static var isAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func becomeDelegate() {
        guard Self.isAvailable else { return }
        UNUserNotificationCenter.current().delegate = self
    }

    /// Background events only post when permission was already granted, so the system prompt never
    /// appears while the user is busy with something else.
    func postIfAuthorized(id: String, title: String, body: String, onSent: (@Sendable () -> Void)? = nil) {
        guard Self.isAvailable else {
            log("notification not sent (not running from an app bundle): \(title)")
            return
        }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                self.log("notification not sent (no permission): \(title)")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
                if let error {
                    self.log("notification failed: \(error.localizedDescription)")
                    return
                }
                onSent?()
            }
        }
    }

    /// Asked only after the user chose to update, so they know where the prompt comes from.
    func requestPermission() {
        guard Self.isAvailable else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error { self.log("notification permission error: \(error.localizedDescription)") }
        }
    }

    func remove(_ id: String) {
        guard Self.isAvailable else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }

    /// Returns true when the response was one of ours. Call this from your own delegate if your app sets one.
    @discardableResult
    func handle(_ response: UNNotificationResponse) -> Bool {
        let id = response.notification.request.identifier
        guard id == Self.availableID || id == Self.updatedID else { return false }
        if id == Self.availableID { onOpenUpdate?() }
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        handle(response)
        completionHandler()
    }
}
