import AppKit
import Foundation
import HandzoffCore

/// Agent reviews of other people's pull requests: what the engine recorded in
/// `state/reviews.json`, and the clicks that start one or throw it away. The
/// agent only reads and writes down what it finds; nothing here posts to the
/// forge.
extension Store {
    /// The engine's key of the review of a listed pull request, once one was
    /// started.
    func reviewKey(for listed: ListedPullRequest) -> String? {
        reviews.review(of: listed.repository, number: listed.pr.number)?.key
    }

    /// Where the agent review of a listed pull request stands.
    func agentReview(for listed: ListedPullRequest) -> AgentReview {
        let found = reviews.review(of: listed.repository, number: listed.pr.number)
        let key = found?.key ?? ""
        return AgentReview.state(record: found?.record, entry: agentStates.entries[key],
                                 live: activeAgents.contains(key),
                                 pending: pendingReviews[listed.id] != nil, head: listed.pr.head)
    }

    /// Whether an agent may be handed the pull request at all (see
    /// `ListedPullRequest.agentMayReview`).
    func agentMayReview(_ listed: ListedPullRequest) -> Bool {
        listed.agentMayReview(anyAuthor: config.reviewAnyAuthor)
    }

    /// Starts an agent review, or starts it over on the current head. The
    /// engine fetches the pull request first, which can take a while for a
    /// repository it has to clone: the row says "starting" until the agent runs.
    func startReview(_ listed: ListedPullRequest) {
        let id = listed.id
        guard !Self.liveDemo, pendingReviews[id] == nil, agentMayReview(listed),
              agentReview(for: listed).offersStart else { return }
        pendingReviews[id] = false
        runScript(["review", id]) { [weak self] status in
            guard let self else { return }
            guard status == 0 else {
                // the panel's banner says why (script-status.json)
                self.pendingReviews.removeValue(forKey: id)
                self.refreshLocal()
                return
            }
            // the agent records its pid a moment after the engine returns
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.pendingReviews[id] != nil else { return }
                self.pendingReviews[id] = true
                self.refreshLocal()
            }
        }
    }

    /// After a poll: a started review stops being "starting" once its agent
    /// runs, or once the engine has returned and the record is there.
    func settlePendingReviews(live: Set<String>) {
        for (id, returned) in pendingReviews {
            guard let key = reviews.entries.first(where: {
                $0.value.target.caseInsensitiveCompare(id) == .orderedSame
            })?.key else { continue }
            if live.contains(key) || returned { pendingReviews.removeValue(forKey: id) }
        }
    }

    /// Throws a review away: its worktree, its findings and its agent, which
    /// is stopped if it still runs.
    func discardReview(_ key: String) {
        guard !Self.liveDemo, ReviewKey.isReview(key) else { return }
        // a start still pending would settle only on a record, which is going:
        // the row would stay "starting" and refuse a new start
        if let target = reviews.entries[key]?.target {
            for id in pendingReviews.keys where id.caseInsensitiveCompare(target) == .orderedSame {
                pendingReviews.removeValue(forKey: id)
            }
        }
        runScript(["rm-worktrees", key]) { [weak self] _ in self?.refreshLocal() }
    }

    /// The directory the review agent worked in, in the editor.
    func openReviewWorktree(_ key: String) {
        guard let worktree = reviews.entries[key]?.worktree,
              FileManager.default.fileExists(atPath: worktree) else { return }
        openPath(worktree)
    }

    /// The review agent's log: why a review failed, or what it is doing.
    func openReviewLog(_ key: String) {
        guard let worktree = reviews.entries[key]?.worktree, !worktree.isEmpty else { return }
        let log = worktree + "/.agent.log"
        openPath(FileManager.default.fileExists(atPath: log) ? log : worktree)
    }

    /// Posts findings to the forge as a pending review: a draft only the
    /// user sees, which they submit there. `only` holds the indexes of the
    /// findings to post. The one thing here that writes to the forge, and it
    /// only ever runs from the button in the findings sheet.
    func postReview(_ key: String, only: Set<Int>, summary: Bool) {
        guard !Self.liveDemo, ReviewKey.isReview(key), !postingReviews.contains(key),
              let findings = reviews.entries[key]?.findings else { return }
        let chosen = only.filter { findings.comments.indices.contains($0) }.sorted()
        var arguments = ["review-post", key,
                         chosen.isEmpty ? "none" : chosen.map(String.init).joined(separator: ",")]
        if !summary { arguments.append("no-summary") }
        postingReviews.insert(key)
        runScript(arguments) { [weak self] _ in
            self?.postingReviews.remove(key)
            self?.refreshLocal()
            // the row now says "your review is not submitted"
            self?.syncPullRequestList()
        }
    }

    /// Approves someone else's pull request at the head the row shows. Unlike
    /// `postReview` this is submitted, so the author sees it at once: it only
    /// runs after the user confirmed it. The engine refuses when the author
    /// pushed since; the panel's banner then says so.
    func approvePullRequest(_ listed: ListedPullRequest) {
        let id = listed.id
        guard !Self.liveDemo, listed.offersApproval, !approvingPullRequests.contains(id) else { return }
        approvingPullRequests.insert(id)
        runScript(["approve", id, listed.pr.head]) { [weak self] _ in
            guard let self else { return }
            self.approvingPullRequests.remove(id)
            self.refreshLocal()
            // the row moves to "Approved by you"
            self.syncPullRequestList()
        }
    }

    func copyReviewMarkdown(_ key: String, only: Set<Int>? = nil, summary: Bool = true) {
        guard let text = reviews.entries[key]?.markdown(only: only, summary: summary), !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// An agent review finished: one notification per pull request.
    func announceReview(key: String, _ record: ReviewRecord?) {
        guard let record, let findings = record.findings else { return }
        notifier.postAgentReview(key: key, target: record.target,
                                 title: "Agent review ready: \(record.reference)",
                                 body: "\(findings.verdict.label) · \(findings.countLabel) · \(record.title)",
                                 url: record.url)
    }
}
