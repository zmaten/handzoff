import Foundation
import HandzoffCore
import UserNotifications

/// Posts "new ticket assigned" notifications with an Analyze action.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    /// One instance app-wide: the delegate must stay alive for actions to fire.
    static let shared = Notifier()

    var onAnalyze: ((String) -> Void)?
    var onFinish: ((String) -> Void)?
    var onPullRequest: ((String) -> Void)?
    /// A notification about a page of the forge was opened; called with its address.
    var onOpenPage: ((String) -> Void)?
    /// A finished agent review's "Show review" was clicked; called with its key.
    var onShowReview: ((String) -> Void)?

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
            UNNotificationCategory(identifier: "PULLREQUEST",
                                   actions: [UNNotificationAction(identifier: "OPEN", title: "Open")],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: "REVIEW",
                                   actions: [UNNotificationAction(identifier: "OPEN", title: "Open")],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: "AGENTREVIEW",
                                   actions: [UNNotificationAction(identifier: "SHOW", title: "Show review"),
                                             UNNotificationAction(identifier: "OPEN", title: "Open PR")],
                                   intentIdentifiers: []),
        ])
        center.requestAuthorization(options: [.alert]) { _, _ in }
    }

    func postFinished(key: String, files: Int, exit: Int) {
        guard Bundle.main.bundleIdentifier != nil, NotificationKind.agentFinished.isEnabled() else { return }
        let content = UNMutableNotificationContent()
        content.title = exit == 0 ? "\(key) finished" : "\(key) FAILED"
        content.body = exit == 0 ? "\(files) file(s) changed — review the worktree" : "exit code \(exit)"
        content.categoryIdentifier = "FINISH"
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: key, content: content, trigger: nil))
    }

    /// A pull request changed in a way that concerns the user: checks failed,
    /// a reviewer answered, it merged. One notification per ticket; a newer
    /// one replaces it.
    func postPullRequest(key: String, title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil, NotificationKind.ticketPullRequest.isEnabled() else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = "PULLREQUEST"
        content.userInfo = ["key": key]
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "pr-" + key, content: content, trigger: nil))
    }

    /// A pull request page worth opening: a review request, feedback on the
    /// user's own pull request, a finished agent review (`kind`). One
    /// notification per pull request; a newer one replaces it.
    func postReview(_ kind: NotificationKind, id: String, title: String, body: String, url: String) {
        guard Bundle.main.bundleIdentifier != nil, kind.isEnabled() else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = "REVIEW"
        content.userInfo = ["url": url]
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "review-" + id, content: content, trigger: nil))
    }

    /// An agent review finished. "Show review" opens its findings in the
    /// panel, "Open PR" the pull request. One notification per pull request.
    func postAgentReview(key: String, target: String, title: String, body: String, url: String) {
        guard Bundle.main.bundleIdentifier != nil, NotificationKind.agentReview.isEnabled() else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = "AGENTREVIEW"
        content.userInfo = ["key": key, "url": url]
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "review-agent-" + target, content: content, trigger: nil))
    }

    func postNewTicket(_ ticket: Ticket) {
        guard Bundle.main.bundleIdentifier != nil, NotificationKind.newTicket.isEnabled() else { return }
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
        let content = response.notification.request.content
        let key = content.userInfo["key"] as? String ?? response.notification.request.identifier
        let category = content.categoryIdentifier
        switch (category, response.actionIdentifier) {
        case ("PULLREQUEST", "OPEN"), ("PULLREQUEST", UNNotificationDefaultActionIdentifier):
            Task { @MainActor in self.onPullRequest?(key) }
        case ("REVIEW", "OPEN"), ("REVIEW", UNNotificationDefaultActionIdentifier):
            let url = content.userInfo["url"] as? String ?? ""
            Task { @MainActor in self.onOpenPage?(url) }
        case ("AGENTREVIEW", "SHOW"), ("AGENTREVIEW", UNNotificationDefaultActionIdentifier):
            Task { @MainActor in self.onShowReview?(key) }
        case ("AGENTREVIEW", "OPEN"):
            let url = content.userInfo["url"] as? String ?? ""
            Task { @MainActor in self.onOpenPage?(url) }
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
