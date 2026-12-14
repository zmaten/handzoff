import AppKit
import Foundation
import HandzoffCore

/// Pull requests: what the engine recorded in `state/prs.json`, and the
/// actions that publish a ticket or hand a pull request's feedback back to
/// the agent. Nothing here talks to the forge itself; the engine does.
extension Store {
    func pullRequestStatus(_ key: String) -> PullRequestStatus? {
        pullRequests.status(for: key)
    }

    /// The row state an open pull request gives a ticket. Local work the
    /// pull request does not have yet outranks it: that is reviewed and pushed
    /// first.
    func pullRequestState(_ key: String) -> TicketState? {
        guard !unpublishedKeys.contains(key) else { return nil }
        return pullRequestStatus(key)?.ticketState
    }

    /// Whether `handzoff pr` has something to do for the ticket: finished
    /// work with no pull request yet, or work an open pull request lacks.
    func canPublish(_ ticket: Ticket) -> Bool {
        let key = ticket.key
        guard !isAnalysisTicket(key), !activeAgents.contains(key), pendingActions[key] == nil,
              !publishingKeys.contains(key), !worktreeOptions(ticket).isEmpty else { return false }
        if pullRequestStatus(key)?.isOpen == true { return unpublishedKeys.contains(key) }
        // finished implementation work, whatever a later test run concluded:
        // the pull request opens as a draft, and the sheet shows the verdict
        return needsReviewKeys.contains(key) || agentStates.entries[key]?.testResult != nil
            || path(.summary, key) != nil
    }

    /// Commits the open work, pushes the ticket branch and opens a pull
    /// request — or pushes to the one that is open. `title` names a new pull
    /// request; empty leaves the choice to the engine.
    func publish(_ ticket: Ticket, title: String = "") {
        let key = ticket.key
        guard !publishingKeys.contains(key) else { return }
        publishingKeys.insert(key)
        acceptTestRun(key)
        var arguments = ["pr", key]
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { arguments.append(trimmed) }
        runScript(arguments) { [weak self] _ in
            self?.publishingKeys.remove(key)
            self?.refreshLocal()
        }
    }

    /// Remembers the test run on screen as the one the user published over,
    /// so its verdict gives way to the pull request.
    private func acceptTestRun(_ key: String) {
        if let entry = agentStates.entries[key], entry.mode == "test" {
            publishedTestRuns[key] = entry.pid
        } else {
            publishedTestRuns.removeValue(forKey: key)
        }
        defaults.set(publishedTestRuns, forKey: Self.publishedTestRunsKey)
    }

    /// The ticket's latest agent run is the test run the user published over.
    func isPublishedTestRun(_ key: String) -> Bool {
        guard let entry = agentStates.entries[key], entry.mode == "test" else { return false }
        return publishedTestRuns[key] == entry.pid
    }

    /// The title `handzoff pr` would give a new pull request.
    func proposedPullRequestTitle(_ key: String) async -> String {
        await Task.detached { [weak self] in self?.scriptOutput(["pr-title", key]) ?? "" }.value
    }

    /// The agent should draft the pull request's title and description, but
    /// the ticket was implemented without them.
    func lacksPullRequestText(_ key: String) -> Bool {
        config.pullRequestTextByAgent
            && (path(.pullRequestBody, key) == nil || path(.pullRequestTitle, key) == nil)
    }

    /// Has the agent draft them, changing no code.
    func draftPullRequestText(_ ticket: Ticket) {
        startFollowUp("pr-draft", for: ticket)
    }

    /// The description `handzoff pr` would give a new pull request.
    func proposedPullRequestBody(_ key: String) async -> String {
        await Task.detached { [weak self] in self?.scriptOutput(["pr-body", key]) ?? "" }.value
    }

    /// Hands the failing checks of the ticket's pull requests to the agent.
    /// The agent changes the worktree only; publishing stays a click.
    func fixFailingChecks(_ ticket: Ticket) {
        startFollowUp("pr-fix", for: ticket)
    }

    /// Hands the unresolved review comments to the agent, on the same terms.
    func addressReviewComments(_ ticket: Ticket) {
        startFollowUp("pr-review", for: ticket)
    }

    private func startFollowUp(_ command: String, for ticket: Ticket) {
        rememberFollowUp(command, for: ticket.key)
        beginAction("prompt", for: ticket.key, arguments: [command, ticket.key])
    }

    /// Records which follow-up a ticket's prompt-mode run is; nil when the
    /// next run is a typed prompt.
    func rememberFollowUp(_ command: String?, for key: String) {
        guard lastFollowUps[key] != command else { return }
        lastFollowUps[key] = command
        defaults.set(lastFollowUps, forKey: Self.lastFollowUpsKey)
    }

    /// The agent's notes on what it did about each review thread.
    func reviewReplyPath(_ key: String) -> String? {
        let path = contextDir + "/\(key)-review-reply.md"
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    func openPullRequests(_ ticket: Ticket) {
        guard let status = pullRequestStatus(ticket.key) else { return }
        for pr in status.isOpen ? status.open : status.merged {
            openPullRequest(pr)
        }
    }

    func openPullRequest(_ pr: PullRequest) {
        openWebPage(pr.url)
    }

    /// Opens a page of the forge in the browser; anything but a web address
    /// is ignored.
    func openWebPage(_ address: String) {
        guard let url = URL(string: address), url.scheme?.hasPrefix("http") == true else { return }
        NSWorkspace.shared.open(url)
    }

    /// The demo board and the churn harness show made-up data; the forge is
    /// not asked and nothing is announced.
    nonisolated static var usesMadeUpData: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["HANDZOFF_AUTOTEST"] != nil || environment["HANDZOFF_DEMO"] != nil
    }

    private var mayAskForge: Bool {
        !Self.usesMadeUpData && ProcessInfo.processInfo.environment["HANDZOFF_FORCE_OFFLINE"] == nil
    }

    /// Asks the engine to read every pull request's state again. Runs in the
    /// background on a timer; a run already under way is not doubled.
    func syncPullRequests() {
        guard !syncingPullRequests, mayAskForge else { return }
        syncingPullRequests = true
        runScript(["pr-sync"]) { [weak self] _ in
            self?.syncingPullRequests = false
            self?.refreshLocal()
        }
    }

    /// Asks the engine to read the user's pull request list again: on the
    /// same timer, and when the user looks at the list. `atMostEvery` keeps a
    /// tab switch from asking the forge again seconds after the last answer.
    func syncPullRequestList(atMostEvery interval: TimeInterval = 0) {
        guard !syncingPullRequestList, mayAskForge,
              Date().timeIntervalSince(lastPullRequestListSync) >= interval else { return }
        syncingPullRequestList = true
        lastPullRequestListSync = Date()
        runScript(["pr-list"]) { [weak self] _ in
            self?.syncingPullRequestList = false
            self?.refreshLocal()
        }
    }

    /// The ticket a listed pull request belongs to: the one handzoff follows
    /// it for, else the key its branch or title names.
    func ticketKey(for listed: ListedPullRequest) -> String? {
        let url = listed.pr.url
        if !url.isEmpty,
           let followed = pullRequests.entries.first(where: { $0.value.contains { $0.url == url } }) {
            return followed.key
        }
        return listed.ticket.isEmpty ? nil : listed.ticket
    }

    /// Announces pull requests that newly ask for the user's review: a
    /// request, a repeated request, or a push after their review. What was
    /// last seen is persisted, so a request that arrived while the app was
    /// not running is still news; the first list ever read only takes stock.
    /// A pull request that stops asking is forgotten, so its next request is
    /// announced again.
    func announceReviewRequests() {
        guard !pullRequestList.syncedAt.isEmpty, !Self.usesMadeUpData else { return }
        let stored = defaults.dictionary(forKey: Self.reviewMarksKey) as? [String: String]
        var marks: [String: String] = [:]
        for listed in pullRequestList.review {
            let state = listed.reviewState
            guard state == .reviewRequested || state == .reviewAgain || state == .updated else { continue }
            marks[listed.id] = state.label
            if let stored, stored[listed.id] != state.label {
                notifier.postReview(.reviewRequest, id: listed.id, title: "\(state.label): \(listed.reference)",
                                    body: listed.pr.title, url: listed.pr.url)
            }
        }
        if marks != stored { defaults.set(marks, forKey: Self.reviewMarksKey) }
    }

    static let reviewMarksKey = "reviewRequestMarks"

    /// Announces feedback on the user's own pull requests: a review of any
    /// kind, or a reviewer's comment on an open thread. One mark per pull
    /// request is persisted (the time of the newest feedback seen), so
    /// feedback that arrived while the app was not running is still news,
    /// and the first list ever read only takes stock. This is the one place
    /// that announces what reviewers say, for every pull request of the
    /// user's: `reviewPullRequests` leaves feedback on a ticket's pull
    /// request to it (`feedbackIsAnnouncedFromList`) and keeps what concerns
    /// the ticket as a whole: failing checks, conflicts, ready to merge,
    /// merged. Only an approval that makes a ticket's pull request ready to
    /// merge is left to that side, which says both.
    func announceOwnFeedback() {
        guard !pullRequestList.syncedAt.isEmpty, !Self.usesMadeUpData else { return }
        let stored = defaults.dictionary(forKey: Self.ownFeedbackMarksKey) as? [String: String]
        let (marks, news) = FeedbackNews.take(stored: stored, mine: pullRequestList.mine)
        let followed = Set(pullRequests.entries.values.flatMap { $0.map(\.url) }.filter { !$0.isEmpty })
        for listed in news where !(followed.contains(listed.pr.url) && listed.approvalMadeItReady) {
            notifier.postReview(.ownFeedback, id: "feedback-" + listed.id,
                                title: "\(listed.feedbackHeadline): \(listed.reference)",
                                body: listed.pr.title, url: listed.pr.url)
        }
        if marks != stored { defaults.set(marks, forKey: Self.ownFeedbackMarksKey) }
    }

    static let ownFeedbackMarksKey = "ownFeedbackMarks"

    /// What a ticket's pull requests need is a reviewer's feedback, and the
    /// user's list has every one of them: `announceOwnFeedback` says it, with
    /// the reviewer's name, so the ticket's notification would be a second one.
    /// Not while the list's last refresh failed: the feedback would wait for
    /// the next good one, or never come if the search keeps failing.
    func feedbackIsAnnouncedFromList(_ status: PullRequestStatus) -> Bool {
        switch status.need {
        case .changesRequested, .comments: break
        default: return false
        }
        // a list that failed to refresh keeps its last pull requests but sees
        // no new feedback, so the ticket's own notification has to say it
        guard !pullRequestList.syncedAt.isEmpty, pullRequestList.error.isEmpty else { return false }
        let listed = Set(pullRequestList.mine.map(\.pr.url))
        return !status.open.isEmpty && status.open.allSatisfy { listed.contains($0.url) }
    }

    /// Runs the engine and reports its exit status on the main actor.
    func runScript(_ arguments: [String], completion: @escaping @MainActor (Int32) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: AppPaths.script)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else {
            completion(-1)
            return
        }
        DispatchQueue.global(qos: .utility).async {
            process.waitUntilExit()
            let status = process.terminationStatus
            DispatchQueue.main.async { completion(status) }
        }
    }

    /// Tickets with pull requests and local work those do not have yet, in
    /// any of the ticket's worktrees: a repository a follow-up touched for
    /// the first time counts as much as one with a pull request. Runs off the
    /// main thread (git), and only for tickets on the board.
    nonisolated static func unpublishedKeys(in file: PullRequestsFile, visible: Set<String>,
                                            config: Config) -> Set<String> {
        var result = Set<String>()
        for (key, prs) in file.entries where visible.contains(key) {
            let base = prs.first(where: { !$0.base.isEmpty })?.base ?? ""
            for worktree in config.worktrees(for: key) {
                let repo = URL(fileURLWithPath: worktree.repo).lastPathComponent
                // a repository can have several on the branch: the open one wins, then a merged one
                let rank: [PullRequest.State: Int] = [.open: 0, .merged: 1, .closed: 2]
                let pr = prs.filter { $0.repo == repo }.min { rank[$0.state, default: 2] < rank[$1.state, default: 2] }
                let since = Git.publishedRevision(of: pr, base: base)
                if Git.hasUnpublishedWork(at: worktree.path, key: key, since: since) {
                    result.insert(key)
                    break
                }
            }
        }
        return result
    }

    /// After a poll of `prs.json`: announces what changed since the last time
    /// the app looked, pulls a settled ticket back onto the board while its
    /// pull request needs the user, and settles tickets whose pull requests
    /// merged. `checked` names the tickets whose worktrees this poll looked
    /// at; only those are settled.
    ///
    /// What was last seen is persisted per ticket, so a review that arrived
    /// while the app was not running is still news. The first sighting of a
    /// ticket's pull requests is not announced, but a settled ticket whose
    /// pull request already needs the user comes back to the board.
    func reviewPullRequests(checked: Set<String>) {
        let stored = defaults.dictionary(forKey: Self.pullRequestMarksKey) as? [String: String] ?? [:]
        var marks = stored
        var seen = Set<String>()
        let archive = settledArchiveTickets.filter { !hiddenKeys.contains($0.key) }
        for ticket in visibleTickets + snoozedTickets + archive where seen.insert(ticket.key).inserted {
            let key = ticket.key
            guard let status = pullRequestStatus(key) else { continue }
            let mark = status.mark
            let known = marks[key]
            if mark != known {
                marks[key] = mark
                // the first sighting only takes stock, and so does the switch
                // from marks that did not record when the feedback came
                let news = known != nil && known != mark.split(separator: "@").first.map(String.init)
                if news, status.allMerged {
                    notifier.postPullRequest(key: key, title: "\(key) merged", body: ticket.summary)
                } else if status.need != nil {
                    if news, !feedbackIsAnnouncedFromList(status) {
                        notifier.postPullRequest(key: key, title: "\(key): \(status.summary)", body: ticket.summary)
                    }
                    // settled meant "handed off"; the pull request just handed it back
                    if settledKeys.contains(key) {
                        toggleSettled(ticket)
                        reactivatedKeys.insert(key)
                    }
                }
            }
            guard checked.contains(key), !unpublishedKeys.contains(key), !activeAgents.contains(key),
                  pendingActions[key] == nil, !publishingKeys.contains(key),
                  !settledKeys.contains(key) else { continue }
            if reactivatedKeys.contains(key), status.need == nil {
                // nothing is asked of the user any more: back to where it was
                reactivatedKeys.remove(key)
                settleQuietly(ticket)
            } else if status.allMerged, !unsettledOverrides.contains(key) {
                settleQuietly(ticket)
            }
        }
        if marks != stored { defaults.set(marks, forKey: Self.pullRequestMarksKey) }
        let reactivated = Array(reactivatedKeys).sorted()
        if reactivated != defaults.stringArray(forKey: Self.reactivatedKey) ?? [] {
            defaults.set(reactivated, forKey: Self.reactivatedKey)
        }
    }

    static let pullRequestMarksKey = "pullRequestMarks"
    static let reactivatedKey = "pullRequestReactivated"
    static let publishedTestRunsKey = "pullRequestTestRuns"
    static let lastFollowUpsKey = "pullRequestFollowUps"

    /// Settles a ticket the way a Jira status does: no undo banner.
    private func settleQuietly(_ ticket: Ticket) {
        let key = ticket.key
        settledKeys.insert(key)
        unsettledOverrides.remove(key)
        settledAt[key] = Date()
        settledTickets.removeAll { $0.key == key }
        settledTickets.append(ticket)
        newKeys.remove(key)
        persistSettled()
        persistNew()
    }
}
