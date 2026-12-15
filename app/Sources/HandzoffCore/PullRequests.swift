import Foundation

/// One pull request of a ticket, as the engine records it in `state/prs.json`
/// (`forge_prs_parse` in engine/bin/handzoff; fixture in tests/contract).
public struct PullRequest: Decodable, Equatable, Identifiable, Sendable {
    public enum State: String, Sendable { case open, merged, closed }
    public enum Checks: String, Sendable { case pass, fail, pending, none }
    public enum Review: String, Sendable {
        case approved
        case changesRequested = "changes_requested"
        case reviewRequired = "review_required"
        case none
    }
    public enum Mergeable: String, Sendable { case mergeable, conflicting, unknown }

    /// A ticket has one record per repository, so this names it uniquely.
    public var id: String { "\(repo)#\(number)" }

    /// Directory name of the repository, as in `REPO_MAP`.
    public let repo: String
    public let number: Int
    public let url: String
    public let title: String
    public let state: State
    public let draft: Bool
    public let branch: String
    /// The branch it merges into, and the commit it was last seen at.
    public let base: String
    public let head: String
    public let checks: Checks
    public let review: Review
    public let mergeable: Mergeable
    /// Review threads nobody has resolved yet.
    public let threads: Int
    /// The feedback is older than the author's last push or reply: the next
    /// move is the reviewer's, although GitHub still shows the request.
    public let answered: Bool
    /// When the latest request for changes or reviewer reply arrived: new
    /// feedback moves it even when the kind of feedback stays the same.
    public let feedbackAt: String

    public init(repo: String, number: Int, url: String = "", title: String = "", state: State = .open,
                draft: Bool = false, branch: String = "", base: String = "", head: String = "", checks: Checks = .none, review: Review = .none,
                mergeable: Mergeable = .unknown, threads: Int = 0, answered: Bool = false,
                feedbackAt: String = "") {
        self.repo = repo; self.number = number; self.url = url; self.title = title; self.state = state
        self.draft = draft; self.branch = branch; self.base = base; self.head = head; self.checks = checks; self.review = review
        self.mergeable = mergeable; self.threads = threads; self.answered = answered
        self.feedbackAt = feedbackAt
    }

    /// A reviewer asked for changes or left a thread open, and nothing has
    /// answered it yet.
    public var hasNewFeedback: Bool {
        state == .open && !answered && (review == .changesRequested || threads > 0)
    }

    enum CodingKeys: String, CodingKey {
        case repo, number, url, title, state, draft, branch, base, head, checks, review, mergeable, threads, answered, feedbackAt
    }

    /// A value the app does not know yet (a newer engine) reads as the
    /// neutral case instead of failing the whole file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String { (try? c.decode(String.self, forKey: key)) ?? "" }
        repo = try c.decode(String.self, forKey: .repo)
        number = try c.decode(Int.self, forKey: .number)
        url = text(.url)
        title = text(.title)
        state = State(rawValue: text(.state)) ?? .closed
        draft = (try? c.decode(Bool.self, forKey: .draft)) ?? false
        branch = text(.branch)
        base = text(.base)
        head = text(.head)
        checks = Checks(rawValue: text(.checks)) ?? .none
        review = Review(rawValue: text(.review)) ?? .none
        mergeable = Mergeable(rawValue: text(.mergeable)) ?? .unknown
        threads = (try? c.decode(Int.self, forKey: .threads)) ?? 0
        answered = (try? c.decode(Bool.self, forKey: .answered)) ?? false
        feedbackAt = text(.feedbackAt)
    }
}

/// `state/prs.json`: ticket key → its pull requests, one per repository.
public struct PullRequestsFile: Equatable, Sendable {
    public var entries: [String: [PullRequest]] = [:]

    public init() {}
    public init(entries: [String: [PullRequest]]) { self.entries = entries }

    public static func load(from stateDir: String) -> PullRequestsFile {
        guard let data = FileManager.default.contents(atPath: stateDir + "/prs.json"),
              let decoded = try? JSONDecoder().decode([String: [PullRequest]].self, from: data) else {
            return .init()
        }
        return .init(entries: decoded)
    }

    public func status(for key: String) -> PullRequestStatus? {
        guard let prs = entries[key], !prs.isEmpty else { return nil }
        return PullRequestStatus(prs)
    }
}

/// What a ticket's open pull requests ask of the user. The cases are in the
/// order they are reported: the first one that applies wins.
public enum PullRequestNeed: Equatable, Sendable {
    case failingChecks
    case conflicts
    case changesRequested
    case comments(Int)
    case readyToMerge

    /// Something is broken, as opposed to someone waiting for an answer.
    public var isFailure: Bool { self == .failingChecks || self == .conflicts }
}

/// The pull requests of one ticket, read as a whole.
public struct PullRequestStatus: Equatable, Sendable {
    public let open: [PullRequest]
    public let merged: [PullRequest]
    /// Closed without merging: that repository's work was not delivered.
    public let closed: [PullRequest]

    public init(_ prs: [PullRequest]) {
        func those(_ state: PullRequest.State) -> [PullRequest] {
            prs.filter { $0.state == state }.sorted { ($0.repo, $0.number) < ($1.repo, $1.number) }
        }
        open = those(.open)
        merged = those(.merged)
        closed = those(.closed)
    }

    public var isOpen: Bool { !open.isEmpty }
    /// Every pull request of the ticket has merged. A closed one was
    /// abandoned, not delivered, so it keeps the ticket from settling.
    public var allMerged: Bool { open.isEmpty && closed.isEmpty && !merged.isEmpty }
    /// There is a pull request worth opening in the browser.
    public var hasLink: Bool { isOpen || !merged.isEmpty }

    public var hasFailingChecks: Bool { open.contains { $0.checks == .fail } }
    public var unresolvedThreads: Int { open.reduce(0) { $0 + $1.threads } }
    /// A reviewer asked for changes or left a thread open, and it is still
    /// unanswered on at least one pull request.
    public var hasFeedback: Bool { open.contains(where: \.hasNewFeedback) }

    /// What the app remembers having told the user about: the outcome, or
    /// what is asked of them and when the latest unanswered feedback came.
    /// Checks or titles changing leave it alone; a second reviewer does not.
    public var mark: String {
        if allMerged { return "merged" }
        guard let need else { return "" }
        let latest = open.filter(\.hasNewFeedback).map(\.feedbackAt).max() ?? ""
        return latest.isEmpty ? "\(need)" : "\(need)@\(latest)"
    }

    public var need: PullRequestNeed? {
        guard isOpen else { return nil }
        if hasFailingChecks { return .failingChecks }
        if open.contains(where: { $0.mergeable == .conflicting }) { return .conflicts }
        let unanswered = open.filter(\.hasNewFeedback)
        if unanswered.contains(where: { $0.review == .changesRequested }) { return .changesRequested }
        let comments = unanswered.reduce(0) { $0 + $1.threads }
        if comments > 0 { return .comments(comments) }
        let ready = open.allSatisfy {
            !$0.draft && $0.review == .approved && $0.mergeable != .conflicting
                && ($0.checks == .pass || $0.checks == .none)
        }
        return ready ? .readyToMerge : nil
    }

    /// The row state the pull requests put a ticket in, when nothing local
    /// outranks them.
    public var ticketState: TicketState? {
        guard isOpen else { return nil }
        guard let need else { return .inReview }
        return need.isFailure ? .prFailing : .prFeedback
    }

    /// "#12" for one pull request, "#12, #7" for several.
    public var reference: String {
        Self.reference(isOpen ? open : merged)
    }

    private static func reference(_ prs: [PullRequest]) -> String {
        prs.map { "#\($0.number)" }.joined(separator: ", ")
    }

    /// The open pull requests a line is about, so a ticket spanning
    /// repositories names the one that fails and not its healthy sibling.
    private func those(_ matches: (PullRequest) -> Bool) -> String {
        Self.reference(open.filter(matches))
    }

    /// The pill that stands for the pull requests on a row: "#12", or
    /// "#12 +1" for a ticket spanning repositories.
    public var pillReference: String {
        let prs = isOpen ? open : merged
        guard let first = prs.first else { return "" }
        return prs.count == 1 ? "#\(first.number)" : "#\(first.number) +\(prs.count - 1)"
    }

    /// What the pull requests are waiting for, naming them: "Checks failing
    /// on #7". Notifications use it.
    public var summary: String { line(naming: true) }

    /// The same for the row's state line, beside the pill: one pull request
    /// needs no number there ("Checks failing"); several still say which.
    public var rowLine: String { line(naming: (isOpen ? open : merged).count > 1) }

    private func line(naming: Bool) -> String {
        func on(_ which: String) -> String { naming ? " on \(which)" : "" }
        guard isOpen else {
            return allMerged ? (naming ? "Merged \(reference)" : "Merged") : "Pull request closed"
        }
        switch need {
        case .failingChecks: return "Checks failing" + on(those { $0.checks == .fail })
        case .conflicts: return "Merge conflict" + on(those { $0.mergeable == .conflicting })
        case .changesRequested:
            return "Changes requested" + on(those { $0.hasNewFeedback && $0.review == .changesRequested })
        case .comments(let count):
            return "\(count) unresolved comment\(count == 1 ? "" : "s")" + on(those(\.hasNewFeedback))
        case .readyToMerge: return naming ? "Approved \(reference), ready to merge" : "Approved, ready to merge"
        case nil:
            if open.contains(where: { $0.checks == .pending }) {
                return "Checks running" + on(those { $0.checks == .pending })
            }
            if open.contains(where: \.draft) {
                return (naming ? "Draft \(those(\.draft))" : "Draft") + ", mark it ready when you are"
            }
            if open.contains(where: \.answered) { return "Waiting for another look" + on(those(\.answered)) }
            return "Waiting for review" + on(reference)
        }
    }
}

public extension PullRequest {
    /// "web #12: draft, checks failing, changes requested" — one pull request
    /// in the review sheet.
    var statusLine: String {
        var parts: [String] = []
        switch state {
        case .merged: parts.append("merged")
        case .closed: parts.append("closed")
        case .open:
            if draft { parts.append("draft") }
            switch checks {
            case .pass: parts.append("checks pass")
            case .fail: parts.append("checks failing")
            case .pending: parts.append("checks running")
            case .none: break
            }
            switch review {
            case .approved: parts.append("approved")
            case .changesRequested: parts.append(answered ? "changes requested, answered" : "changes requested")
            case .reviewRequired: parts.append("review pending")
            case .none: break
            }
            if mergeable == .conflicting { parts.append("merge conflict") }
            if threads > 0 { parts.append("\(threads) unresolved comment\(threads == 1 ? "" : "s")") }
            if parts.isEmpty { parts.append("open") }
        }
        return "\(repo) #\(number): " + parts.joined(separator: ", ")
    }
}

public extension Git {
    /// Work in a ticket worktree that its pull request does not have yet:
    /// uncommitted changes (handzoff's own files aside, which the engine keeps
    /// ignored; `opencode.json` is its file unless the repository tracks one)
    /// or commits that were never pushed to the branch.
    static func hasUnpublishedWork(at dir: String, key: String, since revision: String) -> Bool {
        if let status = run(["status", "--porcelain"], cwd: dir),
           status.split(separator: "\n").contains(where: { !isOwnFile(statusLine: String($0), key: key) }) {
            return true
        }
        guard !revision.isEmpty,
              let ahead = run(["rev-list", "--count", "\(revision)..HEAD"], cwd: dir),
              let count = Int(ahead.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return count > 0
    }

    /// What a ticket worktree's commits are compared with to find work a
    /// pull request lacks: the pushed branch while it is open, the commit
    /// it merged at (the branch may be gone), and the base branch when the
    /// repository has no pull request yet or only a closed one.
    static func publishedRevision(of pr: PullRequest?, base: String) -> String {
        let onBase = base.isEmpty ? "" : "origin/" + base
        guard let pr else { return onBase }
        switch pr.state {
        case .open: return pr.branch.isEmpty ? "" : "origin/" + pr.branch
        case .merged: return pr.head
        case .closed: return onBase
        }
    }

    /// An untracked file handzoff itself put into the worktree. Worktrees made
    /// before the engine ignored these still list them.
    static func isOwnFile(statusLine line: String, key: String) -> Bool {
        guard line.hasPrefix("?? ") else { return false }
        let path = line.dropFirst(3).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        return path == key + "/" || path.hasPrefix(key + "-")
            || [".agent.log", ".sandbox.sb", ".stack.log", "opencode.json"].contains(path)
    }
}
