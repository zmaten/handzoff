import Foundation
import HandzoffCore

/// The README demo (`HANDZOFF_DEMO=story`, see `app/demo.sh`): one made-up
/// ticket, WEB-420, walked from new to merged while two others run beside it.
/// Each step is a board state and the caption shown under it.
extension Store {
    static let demoStoryCaptions = [
        "A new Jira ticket shows up on the board",
        "Analyze: an agent reads the ticket and the code",
        "The brief is ready. No code has changed yet",
        "Implement: the agent works in the ticket's own git worktree",
        "It asks instead of guessing. The Inbox counts what waits on you",
        "You answer and it carries on. Other tickets run beside it",
        "Test: unit tests, browser screenshots, API calls",
        "Verified. Read the summary and the test report",
        "One click opens a draft pull request",
        "Reviewed and green",
        "Merged: the ticket moves to the archive",
    ]

    func demoStory(step: Int) {
        demoInject(calm: true)
        let hero = "WEB-420"
        let sprint = TicketSection(name: "Sprint 42", jql: "")
        let board = [
            Ticket(key: hero, summary: "Keyboard shortcuts for the ticket list", status: "To Do"),
            Ticket(key: "WEB-412", summary: "Checkout total ignores the discount code on mobile", status: "To Do"),
            Ticket(key: "API-240", summary: "Webhook retries stop after the first timeout", status: "To Do"),
            Ticket(key: "WEB-421", summary: "Upgrade the date picker component", status: "To Do"),
            Ticket(key: "API-244", summary: "Flaky login test on CI", status: "To Do"),
        ]
        func entry(_ mode: String, exit: Int? = nil, test: String? = nil) -> AgentEntry {
            AgentEntry(pid: 0, exit: exit, files: 0, mode: mode, testResult: test)
        }

        var entries: [String: AgentEntry] = [:]
        var active: Set<String> = []
        var waiting: Set<String> = []
        var review: Set<String> = []
        var prs: [String: [PullRequest]] = [:]
        var merged = false

        switch step {
        case 0: break
        case 1: entries[hero] = entry("analyze"); active.insert(hero)
        case 2: demoStoryBrief(hero)
        case 3, 5: entries[hero] = entry("implement"); active.insert(hero)
        case 4: entries[hero] = entry("implement"); waiting.insert(hero)
        case 6: entries[hero] = entry("test"); active.insert(hero)
        case 7: entries[hero] = entry("test", exit: 0, test: "pass")
        case 8:
            entries[hero] = entry("test", exit: 0, test: "pass")
            prs[hero] = [PullRequest(repo: "web", number: 215, draft: true, checks: .pending, review: .reviewRequired)]
        case 9:
            entries[hero] = entry("test", exit: 0, test: "pass")
            prs[hero] = [PullRequest(repo: "web", number: 215, checks: .pass, review: .approved,
                                     mergeable: .mergeable)]
        default: merged = true
        }

        // the two tickets beside it: one is implemented and then waits for
        // review, the other goes from analysis to implementation to tests
        if step < 5 {
            entries["WEB-412"] = entry("implement"); active.insert("WEB-412")
        } else {
            review.insert("WEB-412")
        }
        entries["API-240"] = entry(step < 3 ? "analyze" : step < 8 ? "implement" : "test")
        active.insert("API-240")

        agentStates.entries = entries
        activeAgents = active
        waitingAgents = waiting
        needsReviewKeys = review
        failedAgents = []
        pausedAgents = []
        newKeys = step == 0 ? [hero] : []
        pullRequests = PullRequestsFile(entries: prs)

        var archived = settledTickets
        if merged {
            archived.insert(Ticket(key: hero, summary: board[0].summary, status: "Done", statusCategory: "Done"), at: 0)
        }
        settledTickets = archived
        settledKeys = Set(archived.map(\.key))
        tickets = board
        sectionResults = [SectionResult(section: sprint, tickets: board, error: nil)]
    }

    /// The analyzed state is read from the brief on disk. Written only into a
    /// context directory the caller named, never into a configured one.
    private func demoStoryBrief(_ key: String) {
        guard let dir = ProcessInfo.processInfo.environment["HANDZOFF_CONTEXT_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let brief = "# \(key): analysis\n\nMade-up brief for the README demo.\n"
        try? brief.write(toFile: dir + "/" + TicketArtifact.analysis.fileName(for: key),
                         atomically: true, encoding: .utf8)
    }
}
