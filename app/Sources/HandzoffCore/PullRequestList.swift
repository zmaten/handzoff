import Foundation

/// One pull request of the user's list, as the engine records it in
/// `state/pr-list.json` (`forge_list_parse` in engine/bin/handzoff; fixture in
/// tests/contract): the record `prs.json` keeps, plus what a list of pull
/// requests from anywhere on the forge needs to say about each.
public struct ListedPullRequest: Decodable, Equatable, Identifiable, Sendable {
    /// The user's own latest review of someone else's pull request.
    public enum Reviewed: String, Sendable {
        case none, approved, commented, dismissed
        /// Started and not submitted: only its author sees it.
        case pending
        case changesRequested = "changes_requested"
    }

    public let pr: PullRequest
    /// "owner/name": unlike `pr.repo`, unique across the forge.
    public let repository: String
    /// Only people the repository lets in can see it, or open a pull request.
    public let isPrivate: Bool
    public let author: String
    /// How the author relates to the repository ("member", "contributor",
    /// "none", …), in the forge's words.
    public let association: String
    /// The branch lives in a fork of the repository.
    public let fork: Bool
    public let updatedAt: String
    public let additions: Int
    public let deletions: Int
    public let files: Int
    /// The Jira key the branch or title names; empty when there is none.
    public let ticket: String
    /// The forge is asking for the user's review right now.
    public let requested: Bool
    public let reviewed: Reviewed
    /// The user's review saw the commit now at the head: nothing was pushed
    /// since.
    public let reviewedHead: Bool

    public var id: String { "\(repository)#\(pr.number)" }

    public init(_ pr: PullRequest, repository: String, author: String = "", association: String = "member",
                fork: Bool = false, updatedAt: String = "", additions: Int = 0, deletions: Int = 0,
                files: Int = 0, ticket: String = "", requested: Bool = false, reviewed: Reviewed = .none,
                reviewedHead: Bool = false, isPrivate: Bool = false) {
        self.pr = pr; self.repository = repository; self.author = author; self.association = association
        self.isPrivate = isPrivate
        self.fork = fork; self.updatedAt = updatedAt; self.additions = additions; self.deletions = deletions
        self.files = files; self.ticket = ticket; self.requested = requested; self.reviewed = reviewed
        self.reviewedHead = reviewedHead
    }

    enum CodingKeys: String, CodingKey {
        case repository, author, association, fork, updatedAt, additions, deletions, files, ticket
        case requested, reviewed, reviewedHead
        case isPrivate = "private"
    }

    /// As with `PullRequest`, a field a newer engine adds or changes reads as
    /// its neutral value instead of failing the whole file.
    public init(from decoder: Decoder) throws {
        pr = try PullRequest(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String { (try? c.decode(String.self, forKey: key)) ?? "" }
        func number(_ key: CodingKeys) -> Int { (try? c.decode(Int.self, forKey: key)) ?? 0 }
        func flag(_ key: CodingKeys) -> Bool { (try? c.decode(Bool.self, forKey: key)) ?? false }
        repository = text(.repository).isEmpty ? pr.repo : text(.repository)
        isPrivate = flag(.isPrivate)
        author = text(.author)
        association = text(.association)
        fork = flag(.fork)
        updatedAt = text(.updatedAt)
        additions = number(.additions)
        deletions = number(.deletions)
        files = number(.files)
        ticket = text(.ticket)
        requested = flag(.requested)
        reviewed = Reviewed(rawValue: text(.reviewed)) ?? .none
        reviewedHead = flag(.reviewedHead)
    }
}

/// What a listed pull request is waiting for: the first group reads the
/// user's own pull requests, the second the ones they review.
public enum ListedState: Equatable, Sendable {
    case failingChecks
    case conflicts
    case changesRequested
    case comments(Int)
    case readyToMerge
    case checksRunning
    case waitingForReview
    /// The feedback was answered; the reviewer has not looked again.
    case answered
    case draft

    /// A review the user started and never submitted.
    case draftReview
    /// Requested again after an earlier review.
    case reviewAgain
    case reviewRequested
    /// The author pushed since the user's review, without asking again.
    case updated
    /// The user's feedback stands and nothing was pushed since.
    case waitingOnAuthor
    case approved

    public var tone: StateTone {
        switch self {
        case .failingChecks, .conflicts: return .error
        case .changesRequested, .comments, .readyToMerge,
             .draftReview, .reviewAgain, .reviewRequested, .updated: return .attention
        case .checksRunning, .waitingForReview, .answered, .approved: return .complete
        case .draft, .waitingOnAuthor: return .queued
        }
    }

    /// The next move is the user's.
    public var needsYou: Bool { tone == .error || tone == .attention }

    /// Position inside its list: what needs the user first, then what waits
    /// on others.
    public var rank: Int {
        switch self {
        case .failingChecks, .draftReview: return 0
        case .conflicts, .reviewAgain: return 1
        case .changesRequested, .reviewRequested: return 2
        case .comments, .updated: return 3
        case .readyToMerge, .waitingOnAuthor: return 4
        case .checksRunning, .approved: return 5
        case .waitingForReview: return 6
        case .answered: return 7
        case .draft: return 8
        }
    }

    public var label: String {
        switch self {
        case .failingChecks: return "Checks failing"
        case .conflicts: return "Merge conflict"
        case .changesRequested: return "Changes requested"
        case .comments(let count): return "\(count) unresolved comment\(count == 1 ? "" : "s")"
        case .readyToMerge: return "Approved, ready to merge"
        case .checksRunning: return "Checks running"
        case .waitingForReview: return "Waiting for review"
        case .answered: return "Waiting for another look"
        case .draft: return "Draft"
        case .draftReview: return "Your review is not submitted"
        case .reviewAgain: return "Review requested again"
        case .reviewRequested: return "Review requested"
        case .updated: return "Updated since your review"
        case .waitingOnAuthor: return "Waiting on the author"
        case .approved: return "Approved by you"
        }
    }
}

public extension ListedPullRequest {
    /// The state of a pull request the user wrote: the same reading of
    /// checks, conflicts and feedback a ticket's pull requests get.
    var ownState: ListedState {
        switch PullRequestStatus([pr]).need {
        case .failingChecks: return .failingChecks
        case .conflicts: return .conflicts
        case .changesRequested: return .changesRequested
        case .comments(let count): return .comments(count)
        case .readyToMerge: return .readyToMerge
        case nil:
            if pr.draft { return .draft }
            if pr.checks == .pending { return .checksRunning }
            return pr.answered ? .answered : .waitingForReview
        }
    }

    /// The state of a pull request the user reviews. A request outranks what
    /// the last review said: the forge only asks when someone wants a look.
    var reviewState: ListedState {
        if reviewed == .pending { return .draftReview }
        if requested { return reviewed == .none ? .reviewRequested : .reviewAgain }
        switch reviewed {
        case .approved: return .approved
        case .changesRequested, .commented, .dismissed:
            return reviewedHead ? .waitingOnAuthor : .updated
        case .none, .pending: return .waitingOnAuthor
        }
    }

    /// "acme/web #12".
    var reference: String { "\(repository) #\(pr.number)" }

    /// "3 files, +10 −2"; empty when the forge reported no size.
    var size: String {
        guard files > 0 else { return "" }
        return "\(files) file\(files == 1 ? "" : "s"), +\(additions) −\(deletions)"
    }

    /// Whether the pull request matches a search typed into the panel.
    func matches(_ query: String) -> Bool {
        [pr.title, repository, "#\(pr.number)", author, ticket, pr.branch]
            .contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

/// `state/pr-list.json`: the user's open pull requests and the ones they
/// review, wherever on the forge they live.
public struct PullRequestList: Decodable, Equatable, Sendable {
    /// The login the forge knows the user by.
    public var login = ""
    /// When the lists were last read from the forge; empty before the first time.
    public var syncedAt = ""
    /// Why the last refresh failed; the lists are then the last good ones.
    public var error = ""
    /// A list was cut at the engine's limit: older pull requests are missing.
    public var truncated = false
    public var mine: [ListedPullRequest] = []
    public var review: [ListedPullRequest] = []

    public init() {}
    public init(mine: [ListedPullRequest], review: [ListedPullRequest]) {
        self.mine = mine
        self.review = review
    }

    enum CodingKeys: String, CodingKey { case login, syncedAt, error, truncated, mine, review }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        login = (try? c.decode(String.self, forKey: .login)) ?? ""
        syncedAt = (try? c.decode(String.self, forKey: .syncedAt)) ?? ""
        error = (try? c.decode(String.self, forKey: .error)) ?? ""
        truncated = (try? c.decode(Bool.self, forKey: .truncated)) ?? false
        mine = (try? c.decode([ListedPullRequest].self, forKey: .mine)) ?? []
        review = (try? c.decode([ListedPullRequest].self, forKey: .review)) ?? []
    }

    public static func load(from stateDir: String) -> PullRequestList {
        guard let data = FileManager.default.contents(atPath: stateDir + "/pr-list.json"),
              let decoded = try? JSONDecoder().decode(PullRequestList.self, from: data) else {
            return .init()
        }
        return decoded
    }

    public var isEmpty: Bool { mine.isEmpty && review.isEmpty }

    /// The user's pull requests, what needs them first, then the most
    /// recently updated.
    public var sortedMine: [ListedPullRequest] { Self.sorted(mine, by: \.ownState) }
    public var sortedReview: [ListedPullRequest] { Self.sorted(review, by: \.reviewState) }

    private static func sorted(_ list: [ListedPullRequest],
                               by state: (ListedPullRequest) -> ListedState) -> [ListedPullRequest] {
        list.sorted {
            let (a, b) = (state($0).rank, state($1).rank)
            if a != b { return a < b }
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.id < $1.id
        }
    }

    /// How many pull requests wait for the user's move, in both lists.
    public var needsYouCount: Int {
        mine.count { $0.ownState.needsYou } + review.count { $0.reviewState.needsYou }
    }
}

/// "5m", "3h", "2d", "6w": how long ago an ISO 8601 time was, short enough
/// for the end of a row. Empty for a time that cannot be read.
public enum ShortAge {
    public static func text(since iso: String, now: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: iso) else { return "" }
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 60 * 24 { return "\(minutes / 60)h" }
        let days = minutes / (60 * 24)
        if days < 14 { return "\(days)d" }
        if days < 365 { return "\(days / 7)w" }
        return "\(days / 365)y"
    }
}
