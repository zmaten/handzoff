import Foundation
import HandzoffCore

/// Synthetic board state for the churn harness (`HANDZOFF_AUTOTEST=1`).
extension Store {
    /// Harness-only: churns state like a fetch completion would.
    func testInject(round: Int) {
        // real tickets stay in the list across rounds so the type-dependent
        // rendering (Analysis badge/wash) is exercised against normal rows
        if autotestOriginals.isEmpty {
            autotestOriginals = Array(tickets.prefix(3))
        }
        var injected = autotestOriginals + (0..<(10 + round % 12)).map {
            Ticket(key: "TST-\($0)", summary: "round \(round) ticket \($0)", status: "Backlog")
        }
        // keep one real Analysis workitem in the list so that path is rendered
        if let key = analysisTicketKey() {
            injected.insert(Ticket(key: key, summary: "analysis workitem \(key)", status: "Backlog"),
                            at: 0)
        }
        let palette = paletteTickets()
        let all = injected + palette
        tickets = all
        // one synthetic section so the snapshot renders every row tone
        sectionResults = [
            SectionResult(section: TicketSection(name: "Autotest", jql: ""),
                          tickets: all, error: nil)
        ]
        lastRefresh = Date()
        pullRequestList = autotestPullRequestList(round: round)
        autotestReviews(round: round)
    }

    /// One row per state of an agent review, on the pull requests the churn
    /// lists for review: running, findings, findings on an older commit,
    /// failed, an approval. A review also starts and is dropped between
    /// rounds, so the chip and the button come and go under the cursor.
    private func autotestReviews(round: Int) {
        func record(_ number: Int, _ findings: ReviewFindings? = nil) -> (String, ReviewRecord) {
            let repo = number % 2 == 0 ? "web" : "api"
            return ("rv_acme_\(repo)-\(number)",
                    ReviewRecord(repository: "acme/\(repo)", number: number,
                                 url: "https://github.com/acme/\(repo)/pull/\(number)",
                                 title: "round \(round) pull request \(number)", author: "author",
                                 worktree: "/nonexistent", head: "head", findings: findings))
        }
        let blocking = ReviewFindings(
            verdict: .requestChanges, summary: "Paging drops the last page; the retry has no upper bound.",
            comments: [
                .init(path: "src/list/page.ts", line: 42, severity: .blocker,
                      body: "Off by one: `<` skips the last page when the count is a multiple of the page size."),
                .init(path: "src/list/page.ts", line: 77, severity: .minor, body: "This shadows `total` from line 12."),
                .init(path: "src/net/retry.ts", line: 9, severity: .major,
                      body: "Retries without a cap: a dead host keeps the request alive forever."),
                .init(path: "README.md", severity: .nit, body: "The new flag is not documented."),
            ], head: "head", finishedAt: "2026-01-01T00:00:00Z", model: "acme/model")
        var entries = Dictionary(uniqueKeysWithValues: [
            record(12),
            record(13, blocking),
            record(14, ReviewFindings(verdict: .comment, summary: "Fine, with one doubt.",
                                      comments: [.init(path: "a.swift", line: 3, body: "Is this nil on first launch?")],
                                      head: "older", finishedAt: "2026-01-01T00:00:00Z")),
            record(15),
            record(16, ReviewFindings(verdict: .approve, summary: "Small and correct.", head: "head")),
        ])
        // the approval went to the forge as a draft: the sheet's posted state
        if let approved = entries["rv_acme_web-16"] {
            entries["rv_acme_web-16"] = ReviewRecord(
                repository: approved.repository, number: approved.number, url: approved.url,
                title: approved.title, head: approved.head, findings: approved.findings,
                posted: ReviewPosted(at: "2026-01-01T00:00:00Z", comments: 0, inBody: 0, url: approved.url))
        }
        if round % 3 == 1 { entries.removeValue(forKey: "rv_acme_api-13") }
        reviews = ReviewsFile(entries: entries)
        activeAgents.insert("rv_acme_web-12")
        agentStates.entries["rv_acme_web-12"] = AgentEntry(pid: 0, exit: nil, files: 0, mode: "review")
        logTails["rv_acme_web-12"] = "reading src/list/page.ts"
        agentStates.entries["rv_acme_api-15"] = AgentEntry(
            pid: 0, exit: 1, files: 0, mode: "review", errorPhase: .review,
            errorMessage: "review completed without writing a readable rv_acme_api-15-findings.json")
        pendingReviews = round % 2 == 0 ? ["acme/api#11": false] : [:]
    }

    /// One row per pull request state in the PRs tab, so the churn renders
    /// every row style; the lists grow, shrink and trade states between rounds.
    private func autotestPullRequestList(round: Int) -> PullRequestList {
        func listed(_ number: Int, _ pr: PullRequest, requested: Bool = false,
                    reviewed: ListedPullRequest.Reviewed = .none, reviewedHead: Bool = false,
                    ticket: String = "") -> ListedPullRequest {
            ListedPullRequest(pr, repository: "acme/\(pr.repo)", author: "author\(number % 3)",
                              updatedAt: "2026-01-0\(1 + number % 9)T00:00:00Z", additions: number * 7,
                              deletions: number, files: 1 + number % 5, ticket: ticket,
                              requested: requested, reviewed: reviewed, reviewedHead: reviewedHead,
                              labels: Array([PullRequestLabel("work-in-progress", color: "0052cc"),
                                             PullRequestLabel("waiting-for-E2E", color: "be3dc3"),
                                             PullRequestLabel("ready", color: "0e8a16")]
                                  .prefix((number + round) % 4)))
        }
        func pr(_ number: Int, draft: Bool = false, checks: PullRequest.Checks = .pass,
                review: PullRequest.Review = .reviewRequired, mergeable: PullRequest.Mergeable = .mergeable,
                threads: Int = 0, answered: Bool = false) -> PullRequest {
            PullRequest(repo: number % 2 == 0 ? "web" : "api", number: number,
                        title: "round \(round) pull request \(number)", draft: draft, head: "head", checks: checks,
                        review: review, mergeable: mergeable, threads: threads, answered: answered)
        }
        let mine = [
            listed(1, pr(1, checks: .fail), ticket: "TST-PR-BLOCKED"),
            listed(2, pr(2, mergeable: .conflicting)),
            listed(3, pr(3, review: .changesRequested), ticket: "TST-PR-FEEDBACK"),
            listed(4, pr(4, threads: 3)),
            listed(5, pr(5, review: .approved)),
            listed(6, pr(6, checks: .pending)),
            listed(7, pr(7), ticket: "TST-PR-OPEN"),
            listed(8, pr(8, review: .changesRequested, answered: true)),
            listed(9, pr(9, draft: true, checks: PullRequest.Checks.none, review: PullRequest.Review.none),
                   ticket: "TST-99"),
        ]
        let review = [
            listed(11, pr(11), reviewed: .pending),
            listed(12, pr(12), requested: true, reviewed: .changesRequested),
            listed(13, pr(13, draft: true), requested: true),
            listed(14, pr(14), reviewed: .changesRequested),
            listed(15, pr(15), reviewed: .commented, reviewedHead: true, ticket: "TST-IDLE"),
            listed(16, pr(16, review: .approved), reviewed: .approved, reviewedHead: true),
        ]
        // drop a different row each round and turn the lists around, so rows
        // are inserted, removed and re-ordered while the tab is on screen
        var list = PullRequestList(
            mine: mine.enumerated().filter { $0.offset != round % mine.count }.map(\.element),
            review: review.enumerated().filter { $0.offset != round % review.count }.map(\.element))
        if round % 2 == 1 { list.mine.reverse(); list.review.reverse() }
        list.syncedAt = "2026-01-01T00:00:00Z"
        list.truncated = round % 3 == 0
        list.error = round % 5 == 0 ? "gh: could not connect" : ""
        return list
    }

    /// One row per tone, so the autotest renders and churn-tests every row
    /// style (hue, icon, meter) and not just the default one.
    private func paletteTickets() -> [Ticket] {
        let running = ["TST-RUN-A", "TST-RUN-I", "TST-RUN-T"]
        let paused = "TST-PAUSED"
        failedAgents.insert("TST-FAILED")
        waitingAgents.insert("TST-INPUT")
        pausedAgents.insert(paused)
        needsReviewKeys.insert("TST-REVIEW")
        newKeys.insert("TST-NEW")
        agentStates.entries["TST-TESTED"] = AgentEntry(pid: 0, exit: 0, files: 0,
                                                       mode: "test", testResult: "pass")
        // parked outside the sprint: belongs to the "Started" group, never the fold
        agentStates.entries["TST-PARKED"] = AgentEntry(pid: 0, exit: 0, files: 0,
                                                       mode: "test", testResult: "pass")
        agentStates.entries[paused] = AgentEntry(pid: 0, exit: nil, files: 0, mode: "analyze")
        // one row per pull request state: waiting on others, feedback, blocked
        pullRequests.entries["TST-PR-OPEN"] = [PullRequest(repo: "web", number: 12, checks: .pending)]
        pullRequests.entries["TST-PR-FEEDBACK"] = [
            PullRequest(repo: "web", number: 13, review: .changesRequested, threads: 2),
        ]
        pullRequests.entries["TST-PR-BLOCKED"] = [
            PullRequest(repo: "web", number: 14, checks: .fail),
            PullRequest(repo: "api", number: 7, checks: .pass, review: .approved),
        ]
        for (index, key) in running.enumerated() {
            activeAgents.insert(key)
            agentStates.entries[key] = AgentEntry(pid: 0, exit: nil, files: 0,
                                                  mode: ["analyze", "implement", "test"][index])
        }
        return [
            Ticket(key: "TST-FAILED", summary: "failed run", status: "Backlog"),
            Ticket(key: "TST-INPUT", summary: "waiting on a question", status: "Backlog"),
            Ticket(key: "TST-REVIEW", summary: "ready for review", status: "Backlog"),
            Ticket(key: "TST-PR-BLOCKED", summary: "pull request with failing checks", status: "Backlog"),
            Ticket(key: "TST-PR-FEEDBACK", summary: "pull request with review feedback", status: "Backlog"),
            Ticket(key: "TST-PR-OPEN", summary: "pull request waiting for review", status: "Backlog"),
            Ticket(key: "TST-RUN-A", summary: "analysing", status: "Backlog"),
            Ticket(key: "TST-RUN-I", summary: "implementing", status: "Backlog"),
            Ticket(key: "TST-RUN-T", summary: "testing", status: "Backlog"),
            Ticket(key: "TST-TESTED", summary: "verified, tests pass", status: "Backlog"),
            Ticket(key: paused, summary: "paused mid-analysis", status: "Backlog"),
            Ticket(key: "TST-NEW", summary: "newly fetched", status: "Backlog"),
            Ticket(key: "TST-IDLE", summary: "nothing started", status: "Backlog"),
            Ticket(key: "TST-PARKED", summary: "verified outside the sprint", status: "Backlog"),
        ]
    }

    /// Any real Analysis workitem in the ticket context, for the autotest.
    private func analysisTicketKey() -> String? {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: contextDir)) ?? []
        for file in files.sorted() where file.hasSuffix(".type") {
            let key = (file as NSString).deletingPathExtension
            if isAnalysisTicket(key) { return key }
        }
        return nil
    }
}
