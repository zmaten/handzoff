import Foundation
import HandzoffCore

/// Made-up board for README screenshots (`HANDZOFF_DEMO=1`, see
/// `app/screenshots.sh`). Every ticket is fictional, so a screenshot never
/// shows real Jira data. `calm` drops the failed run and every running
/// agent, so the status item shows plain hands with the needs-you glow.
extension Store {
    func demoInject(calm: Bool = false) {
        let sprint = TicketSection(name: "Sprint 42", jql: "")
        let tickets = [
            Ticket(key: "WEB-412", summary: "Checkout total ignores the discount code on mobile", status: "To Do"),
            Ticket(key: "WEB-398", summary: "Export invoices as CSV from the billing page", status: "To Do"),
            Ticket(key: "API-231", summary: "Rate-limit the public search endpoint", status: "To Do"),
            Ticket(key: "WEB-405", summary: "Remember the last used filter on the orders list", status: "To Do"),
            Ticket(key: "WEB-389", summary: "Password reset links expire too early", status: "To Do"),
            Ticket(key: "API-240", summary: "Webhook retries stop after the first timeout", status: "To Do"),
            Ticket(key: "WEB-417", summary: "Dark mode for the settings screen", status: "To Do"),
            Ticket(key: "API-236", summary: "Paginate the audit log API", status: "To Do"),
            Ticket(key: "WEB-420", summary: "Keyboard shortcuts for the ticket list", status: "To Do"),
            Ticket(key: "WEB-421", summary: "Upgrade the date picker component", status: "To Do"),
            Ticket(key: "API-244", summary: "Flaky login test on CI", status: "To Do"),
        ]
        func entry(_ mode: String, exit: Int? = nil, test: String? = nil,
                   phase: ErrorPhase? = nil, message: String? = nil) -> AgentEntry {
            AgentEntry(pid: 0, exit: exit, files: 0, mode: mode, testResult: test,
                       errorPhase: phase, errorMessage: message)
        }
        agentStates.entries = [
            "WEB-405": entry("analyze"),
            "WEB-389": entry("test", exit: 0, test: "pass"),
        ]
        if !calm {
            agentStates.entries["WEB-412"] = entry("implement", exit: 1, phase: .implementation,
                                                   message: "npm test: 2 failing (checkout.spec.ts)")
            agentStates.entries["API-240"] = entry("analyze")
            agentStates.entries["WEB-417"] = entry("implement")
            agentStates.entries["API-236"] = entry("test")
        }
        failedAgents = calm ? [] : ["WEB-412"]
        waitingAgents = ["WEB-398"]
        needsReviewKeys = ["API-231"]
        pausedAgents = ["WEB-405"]
        activeAgents = calm ? [] : ["API-240", "WEB-417", "API-236"]
        inconclusiveAgents = []
        newKeys = ["WEB-420"]
        pullRequests = PullRequestsFile(entries: [
            "WEB-389": [PullRequest(repo: "web", number: 214, checks: .pass, review: .reviewRequired)],
            "API-244": [PullRequest(repo: "api", number: 98, review: .changesRequested, threads: 2)],
        ])
        unpublishedKeys = []

        let archived = [
            Ticket(key: "WEB-377", summary: "Broken avatar upload on Safari", status: "Done", statusCategory: "Done"),
            Ticket(key: "API-219", summary: "Return 404 instead of 500 for unknown orders", status: "Done", statusCategory: "Done"),
            Ticket(key: "WEB-381", summary: "Sort the team list alphabetically", status: "Done", statusCategory: "Done"),
        ]
        settledTickets = archived
        settledKeys = Set(archived.map(\.key))
        hiddenKeys = []
        extraTickets = []
        snoozedUntil = [:]

        selectedModel = "opencode/x-preview-f-free"
        availableModels = [selectedModel]
        sections = [sprint]
        collapsedSections = []
        self.tickets = tickets
        sectionResults = [SectionResult(section: sprint, tickets: tickets, error: nil)]
        lastError = nil
        isOffline = false
        lastRefresh = Date()
    }
}
