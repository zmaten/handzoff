import Foundation
import HandzoffCore
import UserNotifications

/// Posts "new ticket assigned" notifications with an Analyze action.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    /// One instance app-wide: the delegate must stay alive for actions to fire.
    static let shared = Notifier()

    var onAnalyze: ((String) -> Void)?
    var onFinish: ((String) -> Void)?

    func activate() {
        // UNUserNotificationCenter aborts without a proper app bundle
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "NEWTICKET",
                                   actions: [UNNotificationAction(identifier: "ANALYZE", title: "Analyze")],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: "FINISH",
                                   actions: [UNNotificationAction(identifier: "SHOW", title: "Show")],
                                   intentIdentifiers: []),
        ])
        center.requestAuthorization(options: [.alert]) { _, _ in }
    }

    func postFinished(key: String, files: Int, exit: Int) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = exit == 0 ? "\(key) finished" : "\(key) FAILED"
        content.body = exit == 0 ? "\(files) file(s) changed — review the worktree" : "exit code \(exit)"
        content.categoryIdentifier = "FINISH"
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: key, content: content, trigger: nil))
    }

    func postNewTicket(_ ticket: Ticket) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "New ticket \(ticket.key)"
        content.body = ticket.summary
        content.categoryIdentifier = "NEWTICKET"
        content.sound = .default
        let request = UNNotificationRequest(identifier: ticket.key, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let key = response.notification.request.identifier
        let category = response.notification.request.content.categoryIdentifier
        switch (category, response.actionIdentifier) {
        case ("NEWTICKET", "ANALYZE"):
            Task { @MainActor in self.onAnalyze?(key) }
        case ("FINISH", "SHOW"), ("FINISH", UNNotificationDefaultActionIdentifier):
            Task { @MainActor in self.onFinish?(key) }
        default:
            break
        }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
