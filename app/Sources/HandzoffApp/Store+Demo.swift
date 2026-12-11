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
        activeAgents = calm ? [] : ["API-240", "WEB-417", "API-236", "rv_acme_api-102"]
        inconclusiveAgents = []
        newKeys = ["WEB-420"]
        pullRequests = PullRequestsFile(entries: [
            "WEB-389": [PullRequest(repo: "web", number: 214, checks: .pass, review: .reviewRequired)],
            "API-244": [PullRequest(repo: "api", number: 98, review: .changesRequested, threads: 2)],
        ])
        unpublishedKeys = []
        pullRequestList = Self.demoPullRequestList()
        reviews = Self.demoReviews(running: !calm)
        if !calm {
            agentStates.entries["rv_acme_api-102"] = entry("review")
            logTails["rv_acme_api-102"] = "reading src/search/cache.ts"
        }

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

        selectedModel = "opencode/deepseek-v4.1-flash-free"
        availableModels = [selectedModel]
        sections = [sprint]
        collapsedSections = []
        self.tickets = tickets
        sectionResults = [SectionResult(section: sprint, tickets: tickets, error: nil)]
        lastError = nil
        isOffline = false
        lastRefresh = Date()
    }

    /// Agent reviews on the made-up PRs tab: one with findings, one that the
    /// lively board shows running.
    static func demoReviews(running: Bool) -> ReviewsFile {
        let findings = ReviewFindings(
            verdict: .requestChanges,
            summary: "The estimate is computed per cart line and summed, so a cart with two items from one "
                + "warehouse promises a later date than either item alone. The rest reads well.",
            comments: [
                .init(path: "src/cart/estimate.ts", line: 48, severity: .blocker,
                      body: "Summing the per-line estimates double-counts transit: take the latest date instead."),
                .init(path: "src/cart/estimate.ts", line: 71, severity: .minor,
                      body: "`warehouse` can be undefined for digital goods; the lookup then throws."),
                .init(path: "src/cart/Cart.test.tsx", line: 112, severity: .major,
                      body: "No test covers a cart with more than one line, which is where the estimate goes wrong."),
            ],
            head: "demo", finishedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-1500)),
            model: "opencode/deepseek-v4.1-flash-free")
        var reviews = ReviewsFile(entries: [
            "rv_acme_web-221": ReviewRecord(repository: "acme/web", number: 221,
                                            title: "Show the delivery estimate in the cart", author: "mira",
                                            ticket: "WEB-430", head: "demo", findings: findings),
        ])
        if running {
            reviews.entries["rv_acme_api-102"] = ReviewRecord(
                repository: "acme/api", number: 102, title: "Cache the product search results",
                author: "jonas", ticket: "API-251", head: "demo")
        }
        return reviews
    }

    /// The PRs tab of the made-up board: as fictional as its tickets.
    static func demoPullRequestList() -> PullRequestList {
        func ago(_ hours: Double) -> String {
            ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hours * 3600))
        }
        func listed(_ repository: String, _ number: Int, _ title: String, hours: Double, author: String = "",
                    ticket: String = "", files: Int = 4, lines: (Int, Int) = (86, 12), draft: Bool = false,
                    checks: PullRequest.Checks = .pass, review: PullRequest.Review = .reviewRequired,
                    threads: Int = 0, requested: Bool = false,
                    reviewed: ListedPullRequest.Reviewed = .none, reviewedHead: Bool = false,
                    labels: [PullRequestLabel] = []) -> ListedPullRequest {
            ListedPullRequest(
                PullRequest(repo: String(repository.split(separator: "/").last ?? ""), number: number,
                            title: title, draft: draft, head: "demo", checks: checks, review: review,
                            threads: threads),
                repository: repository, author: author, updatedAt: ago(hours), additions: lines.0,
                deletions: lines.1, files: files, ticket: ticket, requested: requested, reviewed: reviewed,
                reviewedHead: reviewedHead, labels: labels)
        }
        var list = PullRequestList(
            mine: [
                listed("acme/web", 214, "Password reset links expire too early", hours: 5, ticket: "WEB-389"),
                listed("acme/api", 98, "Flaky login test on CI", hours: 26, ticket: "API-244",
                       review: .changesRequested, threads: 2),
                listed("acme/tools", 31, "Move the deploy scripts to Node 22", hours: 70, files: 9,
                       lines: (140, 96), draft: true, checks: PullRequest.Checks.none, review: PullRequest.Review.none),
            ],
            review: [
                listed("acme/web", 221, "Show the delivery estimate in the cart", hours: 2, author: "mira",
                       ticket: "WEB-430", files: 18, lines: (412, 57), requested: true,
                       labels: [PullRequestLabel("ready", color: "0e8a16")]),
                listed("acme/api", 102, "Cache the product search results", hours: 7, author: "jonas",
                       ticket: "API-251", files: 6, lines: (133, 20), requested: true,
                       reviewed: .changesRequested),
                listed("acme/web", 209, "Lazy-load the order history", hours: 30, author: "ana",
                       ticket: "WEB-402", files: 11, lines: (240, 88), reviewed: .commented,
                       labels: [PullRequestLabel("work-in-progress", color: "0052cc"),
                                PullRequestLabel("needs-design", color: "be3dc3")]),
                listed("acme/api", 97, "Trim whitespace in coupon codes", hours: 52, author: "jonas",
                       files: 2, lines: (9, 3), review: .approved, reviewed: .approved, reviewedHead: true),
            ])
        list.syncedAt = ago(0)
        return list
    }
}
