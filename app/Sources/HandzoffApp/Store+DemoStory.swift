import Foundation
import HandzoffCore

/// One made-up ticket, WEB-420, walked from new to merged while two others
/// run beside it. Each step is a board state and its caption. Rendered into the
/// README demo (`HANDZOFF_DEMO=story`, see `app/demo.sh`) and stepped through by
/// hand in `handzoff demo` (`HANDZOFF_DEMO=live`, see `DemoBanner`).
extension Store {
    /// `handzoff demo`: the panel stays up on the made-up board. Nothing is
    /// refreshed and no agent starts, so the board is only what a step put there.
    static let liveDemo = ProcessInfo.processInfo.environment["HANDZOFF_DEMO"] == "live"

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
        case 0, 2: break
        case 1: entries[hero] = entry("analyze"); active.insert(hero)
        case 3, 5: entries[hero] = entry("implement"); active.insert(hero)
        case 4: entries[hero] = entry("implement"); waiting.insert(hero)
        case 6: entries[hero] = entry("test"); active.insert(hero)
        case 7: entries[hero] = entry("test", exit: 0, test: "pass")
        case 8:
            entries[hero] = entry("test", exit: 0, test: "pass")
            prs[hero] = [PullRequest(repo: "web", number: 215, title: "WEB-420: Keyboard shortcuts for the ticket list",
                                     draft: true, checks: .pending, review: .reviewRequired)]
        case 9:
            entries[hero] = entry("test", exit: 0, test: "pass")
            prs[hero] = [PullRequest(repo: "web", number: 215, title: "WEB-420: Keyboard shortcuts for the ticket list",
                                     checks: .pass, review: .approved, mergeable: .mergeable)]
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

        // what the rows and sheets read from disk: the brief makes a ticket
        // "analyzed", the others fill the question and review sheets
        demoStoryFile(.analysis, hero, step >= 2 ? Self.demoBrief : nil)
        demoStoryFile(.question, hero, step == 4 ? Self.demoQuestion : nil)
        demoStoryFile(.summary, hero, step >= 6 ? Self.demoSummary : nil)
        demoStoryFile(.testReport, hero, step >= 7 ? Self.demoTestReport : nil)
        demoStoryFile(.summary, "WEB-412", step >= 5 ? Self.demoOtherSummary : nil)
        // the agent's pull request draft, so the review sheet offers no redraft
        demoStoryFile(.pullRequestBody, hero, step >= 6 ? Self.demoSummary : nil)
        demoStoryFile(.pullRequestBody, "WEB-412", step >= 5 ? Self.demoOtherSummary : nil)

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

    /// Writes or removes one generated file of the story. Only into a context
    /// directory the caller named, never into a configured one.
    private func demoStoryFile(_ artifact: TicketArtifact, _ key: String, _ content: String?) {
        guard let directory = ProcessInfo.processInfo.environment["HANDZOFF_CONTEXT_DIR"] else { return }
        let path = directory + "/" + artifact.fileName(for: key)
        guard let content else {
            try? FileManager.default.removeItem(atPath: path)
            return
        }
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try? content.write(toFile: path, atomically: true, encoding: .utf8)
    }

    private static let demoBrief = """
    # WEB-420: Keyboard shortcuts for the ticket list

    *A made-up brief for the Handzoff demo.*

    ## What is asked
    Move through the ticket list and open a ticket without the mouse.

    ## Where it lands
    - `web/src/tickets/TicketList.tsx` renders the rows and owns the selection.
    - `web/src/shortcuts/useShortcuts.ts` already registers `/` for search.

    ## Plan
    1. Add `j` and `k` to move the selection, `Enter` to open the selected ticket.
    2. Ignore the keys while a text field has the focus.
    3. List the shortcuts in the existing help popover.

    ## Open question
    The ticket does not say whether the shortcuts should work while a filter is open.
    """

    private static let demoQuestion = """
    {
      "header": "Shortcuts and the filter",
      "question": "The filter popover takes the keyboard focus. Should `j` and `k` still move the selection while it is open?",
      "options": [
        {"label": "Only when it is closed", "description": "Typing in the filter never moves the list. Smallest change."},
        {"label": "Also while it is open", "description": "The popover gives up the letter keys, so a filter cannot start with j or k."}
      ],
      "multiple": false,
      "custom": true
    }
    """

    private static let demoSummary = """
    # WEB-420: implementation summary

    *A made-up summary for the Handzoff demo.*

    ## What changed
    - `TicketList.tsx`: the selection follows `j` and `k`, `Enter` opens the selected ticket.
    - `useShortcuts.ts`: keys are ignored while a text field or the filter popover has the focus.
    - `HelpPopover.tsx`: the three shortcuts are listed.

    ## Decided with you
    The shortcuts work only while the filter is closed.

    ## Not done
    No shortcut for bulk selection; the ticket does not ask for one.
    """

    private static let demoTestReport = """
    # WEB-420: test report

    *A made-up report for the Handzoff demo.*

    - Unit tests: 214 passed, 0 failed (6 new in `TicketList.test.tsx`).
    - Browser: moved through the list with `j` and `k`, opened a ticket with `Enter`, typed `j` into the filter.

    Verdict: PASS
    """

    private static let demoOtherSummary = """
    # WEB-412: implementation summary

    *A made-up summary for the Handzoff demo.*

    ## What changed
    - `CheckoutTotal.tsx`: the discount is applied before tax on every breakpoint.
    - `checkout.spec.ts`: a case for the mobile layout.
    """
}
