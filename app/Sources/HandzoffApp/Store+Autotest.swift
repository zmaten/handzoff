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
