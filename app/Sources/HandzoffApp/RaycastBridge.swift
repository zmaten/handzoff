import Foundation
import HandzoffCore

/// Exposes the board to external launchers (Raycast): a JSON snapshot of every
/// ticket with the actions currently available for it, and a `handzoff://` URL
/// handler that runs those actions through the Store.
@MainActor
enum RaycastBridge {
    static let snapshotURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Handzoff/tickets.json")
    }()

    struct Snapshot: Encodable {
        let updatedAt: Date
        let promptTemplates: [String]
        let tickets: [Item]
    }

    struct Item: Encodable {
        let key: String
        let summary: String
        let status: String
        let view: String
        let state: String
        let progress: Double
        let url: String
        let question: Question?
        let actions: [String]
    }

    struct Question: Encodable {
        let header: String
        let question: String
        let options: [String]
        let multiple: Bool
        let custom: Bool
    }

    static func writeSnapshot(_ store: Store) {
        let inbox = Set(store.inboxTickets.map(\.key))
        let groups: [(String, [Ticket])] = [
            ("board", store.visibleTickets),
            ("snoozed", store.snoozedTickets),
            ("archive", store.settledArchiveTickets.filter { !store.hiddenKeys.contains($0.key) })
        ]
        let items = groups.flatMap { view, tickets in
            tickets.map { ticket in
                item(ticket, view: view == "board" && inbox.contains(ticket.key) ? "inbox" : view,
                     store: store)
            }
        }
        let snapshot = Snapshot(updatedAt: Date(), promptTemplates: store.promptTemplates, tickets: items)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: snapshotURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: snapshotURL, options: .atomic)
    }

    /// Mirrors the row context menu in Panel.swift.
    static func actions(_ ticket: Ticket, store: Store) -> [String] {
        let state = store.state(for: ticket)
        let settled = store.settledKeys.contains(ticket.key)
        let working = state == .implementing || state == .analyzing || state == .testing
        var result = ["analyze", "prompt"]
        if !store.isAnalysisTicket(ticket.key) { result += ["implement", "test"] }
        if state == .needsInput, store.pendingQuestion(ticket.key) != nil { result.append("answer") }
        if working { result.append("pause") }
        if state == .paused { result.append("resume") }
        if state == .failed { result += ["retry", "open-log"] }
        // publishing needs the review sheet, so it is not offered here
        if let pullRequest = store.pullRequestStatus(ticket.key) {
            if pullRequest.isOpen || pullRequest.allMerged { result.append("open-pr") }
            if !working, pullRequest.hasFailingChecks { result.append("fix-checks") }
            if !working, pullRequest.hasFeedback { result.append("address-review") }
        }
        if store.path(.analysis, ticket.key) != nil { result += ["open-analysis", "copy-analysis"] }
        if store.path(.summary, ticket.key) != nil { result.append("open-summary") }
        if store.path(.testReport, ticket.key) != nil { result.append("open-test-report") }
        let hasWorktree = !store.worktreeOptions(ticket).isEmpty
        if hasWorktree { result += ["open-worktree", "open-t3"] }
        result += ["refetch", "open-opencode"]
        if store.sessionExists(ticket.key) { result += ["continue-session", "view-transcript"] }
        result.append(settled ? "unsettle" : "settle")
        if !settled { result.append(store.isSnoozed(ticket.key) ? "unsnooze" : "snooze") }
        if hasWorktree { result.append("delete-worktrees") }
        result.append("delete-row")
        return result
    }

    private static func item(_ ticket: Ticket, view: String, store: Store) -> Item {
        let question = store.pendingQuestion(ticket.key).map {
            Question(header: $0.header, question: $0.question, options: $0.options.map(\.label),
                     multiple: $0.allowsMultiple, custom: $0.allowsCustom)
        }
        return Item(key: ticket.key, summary: ticket.summary, status: ticket.status, view: view,
                    state: store.state(for: ticket).label, progress: Double(store.progress(for: ticket)),
                    url: "https://\(store.config.site)/browse/\(ticket.key)",
                    question: question, actions: actions(ticket, store: store))
    }

    /// Handles `handzoff://<action>?key=ABC-1[&text=…][&hours=…]`. Returns false
    /// when the URL is not a ticket action, so the caller can fall back.
    @discardableResult
    static func handle(_ url: URL, store: Store) -> Bool {
        guard url.scheme == "handzoff", let action = url.host else { return false }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        guard let key = value("key"),
              let ticket = (store.visibleTickets + store.snoozedTickets + store.settledArchiveTickets)
                .first(where: { $0.key == key }),
              actions(ticket, store: store).contains(action) else { return false }
        switch action {
        case "analyze": store.startAnalyze(ticket)
        case "implement": store.startImplement(ticket)
        case "test": store.startTest(ticket)
        case "prompt":
            guard let text = value("text"), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return false }
            store.startPrompt(ticket, prompt: text)
        case "answer":
            guard let text = value("text"), !text.isEmpty else { return false }
            store.answerQuestion(ticket, answer: text)
        case "pause": store.pauseAgent(ticket)
        case "resume": store.resumeAgent(ticket)
        case "retry": store.retryFailingPhase(ticket)
        case "open-log": store.openLog(ticket)
        case "open-pr": store.openPullRequests(ticket)
        case "fix-checks": store.fixFailingChecks(ticket)
        case "address-review": store.addressReviewComments(ticket)
        case "open-analysis": store.openAnalysis(ticket)
        case "copy-analysis": store.copyAnalysisForJira(ticket)
        case "open-summary": store.openSummary(ticket)
        case "open-test-report": store.openTestReport(ticket)
        case "open-worktree": store.openWorktree(ticket)
        case "open-t3": store.openInT3(ticket)
        case "refetch": store.refetchContext(ticket)
        case "open-opencode": store.openInOpenCode(ticket)
        case "continue-session": store.continueSession(ticket)
        case "view-transcript": store.viewTranscript(ticket)
        case "settle", "unsettle": store.toggleSettled(ticket)
        case "snooze": store.snooze(ticket, hours: Double(value("hours") ?? "") ?? 24)
        case "unsnooze": store.unsnooze(ticket.key)
        case "delete-worktrees": store.deleteWorktrees(ticket)
        case "delete-row": store.deleteRow(ticket)
        default: return false
        }
        writeSnapshot(store)
        return true
    }
}
