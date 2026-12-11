import Foundation

/// What an agent made of someone else's pull request, as the engine keeps it
/// in `state/reviews.json` (`review_findings` in engine/bin/handzoff; fixture
/// in tests/contract). The engine normalises what the agent wrote, so every
/// field is there with its type; a value a newer engine adds reads as its
/// neutral one.
public struct ReviewFindings: Decodable, Equatable, Sendable {
    public enum Verdict: String, Sendable {
        case approve, comment
        case requestChanges = "request_changes"

        public var label: String {
            switch self {
            case .approve: return "Approve"
            case .comment: return "Comment"
            case .requestChanges: return "Request changes"
            }
        }
    }

    /// How much a finding matters, worst first.
    public enum Severity: String, Sendable, CaseIterable, Comparable {
        case blocker, major, minor, nit

        public static func < (a: Severity, b: Severity) -> Bool { a.rank < b.rank }
        private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    }

    public struct Comment: Decodable, Equatable, Sendable {
        public let path: String
        /// Line of the file at the reviewed commit; 0 for the file as a whole.
        public let line: Int
        public let severity: Severity
        public let body: String

        public init(path: String, line: Int = 0, severity: Severity = .minor, body: String) {
            self.path = path; self.line = line; self.severity = severity; self.body = body
        }

        enum CodingKeys: String, CodingKey { case path, line, severity, body }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            path = (try? c.decode(String.self, forKey: .path)) ?? ""
            line = (try? c.decode(Int.self, forKey: .line)) ?? 0
            severity = Severity(rawValue: (try? c.decode(String.self, forKey: .severity)) ?? "") ?? .minor
            body = (try? c.decode(String.self, forKey: .body)) ?? ""
        }

        /// "src/page.ts:42", or the path alone for a finding about the file.
        public var location: String {
            if path.isEmpty { return line > 0 ? "line \(line)" : "General" }
            return line > 0 ? "\(path):\(line)" : path
        }
    }

    public let verdict: Verdict
    public let summary: String
    public let comments: [Comment]
    /// The commit the findings are about.
    public let head: String
    public let finishedAt: String
    public let model: String

    public init(verdict: Verdict = .comment, summary: String = "", comments: [Comment] = [],
                head: String = "", finishedAt: String = "", model: String = "") {
        self.verdict = verdict; self.summary = summary; self.comments = comments
        self.head = head; self.finishedAt = finishedAt; self.model = model
    }

    enum CodingKeys: String, CodingKey { case verdict, summary, comments, head, finishedAt, model }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String { (try? c.decode(String.self, forKey: key)) ?? "" }
        verdict = Verdict(rawValue: text(.verdict)) ?? .comment
        summary = text(.summary)
        comments = (try? c.decode([Comment].self, forKey: .comments)) ?? []
        head = text(.head)
        finishedAt = text(.finishedAt)
        model = text(.model)
    }

    /// "3 findings", "1 finding", "No findings".
    public var countLabel: String {
        switch comments.count {
        case 0: return "No findings"
        case 1: return "1 finding"
        default: return "\(comments.count) findings"
        }
    }

    /// The worst severity among the findings; nil when there are none.
    public var worst: Severity? { comments.map(\.severity).min() }

    /// A finding with its place in `comments`, which is how the engine is
    /// told which findings to post.
    public struct Indexed: Equatable, Sendable, Identifiable {
        public let index: Int
        public let comment: Comment
        public var id: Int { index }
    }

    /// The findings by file, files in the order the agent first named them
    /// and each file's findings by line.
    public var byFile: [(path: String, comments: [Indexed])] {
        var order: [String] = []
        var groups: [String: [Indexed]] = [:]
        for (index, comment) in comments.enumerated() {
            if groups[comment.path] == nil { order.append(comment.path) }
            groups[comment.path, default: []].append(Indexed(index: index, comment: comment))
        }
        return order.map { path in (path, (groups[path] ?? []).sorted { $0.comment.line < $1.comment.line }) }
    }
}

/// The findings went to the forge as a pending review (`review_posted` in the
/// engine): a draft only the user sees until they submit it there.
public struct ReviewPosted: Decodable, Equatable, Sendable {
    public let at: String
    /// Findings that became comments on a line.
    public let comments: Int
    /// Findings without a line in the diff, which went into the review's text.
    public let inBody: Int
    public let url: String

    public init(at: String = "", comments: Int = 0, inBody: Int = 0, url: String = "") {
        self.at = at; self.comments = comments; self.inBody = inBody; self.url = url
    }

    enum CodingKeys: String, CodingKey { case at, comments, inBody, url }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = (try? c.decode(String.self, forKey: .at)) ?? ""
        comments = (try? c.decode(Int.self, forKey: .comments)) ?? 0
        inBody = (try? c.decode(Int.self, forKey: .inBody)) ?? 0
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
    }

    /// "2 comments on lines, 1 note in the text".
    public var summary: String {
        var parts: [String] = []
        if comments > 0 { parts.append("\(comments) comment\(comments == 1 ? "" : "s") on lines") }
        if inBody > 0 { parts.append("\(inBody) note\(inBody == 1 ? "" : "s") in the text") }
        return parts.isEmpty ? "the summary" : parts.joined(separator: ", ")
    }
}

/// One agent review, running or done (`review_register` in the engine).
public struct ReviewRecord: Decodable, Equatable, Sendable {
    /// "owner/name".
    public let repository: String
    public let number: Int
    public let url: String
    public let title: String
    public let author: String
    public let ticket: String
    /// The directory the agent works in.
    public let worktree: String
    /// The review runs in a clone handzoff keeps, not in a checkout of the user's.
    public let cached: Bool
    /// The commit the review was started on.
    public let head: String
    public let startedAt: String
    /// Nil until the agent has finished.
    public let findings: ReviewFindings?
    /// Nil until the findings were posted as a draft review.
    public let posted: ReviewPosted?

    public init(repository: String, number: Int, url: String = "", title: String = "", author: String = "",
                ticket: String = "", worktree: String = "", cached: Bool = false, head: String = "",
                startedAt: String = "", findings: ReviewFindings? = nil, posted: ReviewPosted? = nil) {
        self.repository = repository; self.number = number; self.url = url; self.title = title
        self.author = author; self.ticket = ticket; self.worktree = worktree; self.cached = cached
        self.head = head; self.startedAt = startedAt; self.findings = findings; self.posted = posted
    }

    enum CodingKeys: String, CodingKey {
        case repository, number, url, title, author, ticket, worktree, cached, head, startedAt, findings, posted
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String { (try? c.decode(String.self, forKey: key)) ?? "" }
        repository = text(.repository)
        number = (try? c.decode(Int.self, forKey: .number)) ?? 0
        url = text(.url)
        title = text(.title)
        author = text(.author)
        ticket = text(.ticket)
        worktree = text(.worktree)
        cached = (try? c.decode(Bool.self, forKey: .cached)) ?? false
        head = text(.head)
        startedAt = text(.startedAt)
        findings = try? c.decode(ReviewFindings.self, forKey: .findings)
        posted = try? c.decode(ReviewPosted.self, forKey: .posted)
    }

    /// Where the user finishes a draft review: the pull request's diff, which
    /// has the button that submits it.
    public var finishAddress: String { url.isEmpty ? "" : url + "/files" }

    /// "acme/web #12", as a listed pull request names itself.
    public var reference: String { "\(repository) #\(number)" }

    /// The engine's name for the pull request: "acme/web#12".
    public var target: String { "\(repository)#\(number)" }

    /// Where a finding's line is on the forge: the file at the reviewed
    /// commit. Nil when the record has no address to build it from.
    public func address(of comment: ReviewFindings.Comment) -> String? {
        guard let range = url.range(of: "/pull/"), !comment.path.isEmpty,
              let commit = findings?.head, !commit.isEmpty else { return nil }
        let path = comment.path.split(separator: "/").map {
            $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0)
        }.joined(separator: "/")
        return url[..<range.lowerBound] + "/blob/\(commit)/\(path)" + (comment.line > 0 ? "#L\(comment.line)" : "")
    }

    /// The findings as text to paste into a review on the forge: all of
    /// them, or the ones whose indexes `only` names.
    public func markdown(only: Set<Int>? = nil, summary: Bool = true) -> String {
        guard let findings else { return "" }
        var lines = ["**\(findings.verdict.label)**", ""]
        if summary, !findings.summary.isEmpty { lines += [findings.summary, ""] }
        for (path, all) in findings.byFile {
            let comments = all.filter { only?.contains($0.index) ?? true }.map(\.comment)
            guard !comments.isEmpty else { continue }
            lines.append("### \(path.isEmpty ? "General" : path)")
            lines.append("")
            for comment in comments {
                let line = comment.line > 0 ? "line \(comment.line), " : ""
                lines.append("- (\(line)\(comment.severity.rawValue)) \(comment.body)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }
}

/// Keys the engine runs reviews under ("rv_acme_web-12"). They look like
/// ticket keys so every engine command takes them, and are none: Jira project
/// keys are upper case.
public enum ReviewKey {
    public static func isReview(_ key: String) -> Bool { key.hasPrefix("rv_") }
}

/// `state/reviews.json`: every agent review the engine keeps, by review key.
public struct ReviewsFile: Equatable, Sendable {
    public var entries: [String: ReviewRecord] = [:]

    public init() {}
    public init(entries: [String: ReviewRecord]) { self.entries = entries }

    public static func load(from stateDir: String) -> ReviewsFile {
        guard let data = FileManager.default.contents(atPath: stateDir + "/reviews.json"),
              let decoded = try? JSONDecoder().decode([String: ReviewRecord].self, from: data) else {
            return .init()
        }
        return .init(entries: decoded)
    }

    /// The review of a pull request ("owner/name", number) and its key. The
    /// forge's names are not case sensitive.
    public func review(of repository: String, number: Int) -> (key: String, record: ReviewRecord)? {
        entries.first {
            $0.value.number == number && $0.value.repository.caseInsensitiveCompare(repository) == .orderedSame
        }.map { ($0.key, $0.value) }
    }
}

/// Where the agent review of one pull request stands.
public enum AgentReview: Equatable, Sendable {
    /// No review was started.
    case none
    /// Clicked; the engine is fetching the pull request.
    case starting
    case running
    case failed(String)
    /// `outdated`: the pull request has moved on since the reviewed commit.
    case ready(ReviewFindings, outdated: Bool)

    /// - Parameters:
    ///   - record: the engine's record of the review, if one was started.
    ///   - entry: the review agent's entry in `agents.json`.
    ///   - live: that agent's process is running.
    ///   - pending: the user clicked and the engine has not started the agent yet.
    ///   - head: the commit now at the head of the pull request.
    public static func state(record: ReviewRecord?, entry: AgentEntry?, live: Bool, pending: Bool,
                             head: String) -> AgentReview {
        if pending { return .starting }
        guard let record else { return .none }
        if live { return .running }
        if let findings = record.findings {
            return .ready(findings, outdated: !head.isEmpty && !findings.head.isEmpty && findings.head != head)
        }
        if let message = entry?.errorMessage, !message.isEmpty { return .failed(message) }
        return .failed("The review stopped before it wrote its findings.")
    }

    public var isBusy: Bool { self == .starting || self == .running }

    /// A review can be started, or started over: nothing is running, and
    /// findings that are current need no second run.
    public var offersStart: Bool {
        switch self {
        case .none, .failed: return true
        case .ready(_, let outdated): return outdated
        case .starting, .running: return false
        }
    }

    /// What the row says about the review; nil when there is nothing to say.
    public var label: String? {
        switch self {
        case .none: return nil
        case .starting: return "Agent review starting"
        case .running: return "Agent is reviewing"
        case .failed: return "Agent review failed"
        // findings speak through their chip
        case .ready: return nil
        }
    }
}

public extension ListedPullRequest {
    /// An agent may be handed this pull request: its text comes from someone
    /// the repository trusts (the engine applies the same rule, see
    /// `cmd_review`), or the user allowed every author.
    func agentMayReview(anyAuthor: Bool) -> Bool {
        anyAuthor || isPrivate || ["owner", "member", "collaborator"].contains(association)
    }
}
