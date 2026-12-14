import Foundation

/// A work-management tool tickets come from. Jira is the only one today;
/// Linear and others join as further cases, each with its own fields and
/// connection check, so the Accounts pane and the credentials file grow by a
/// case rather than by a rewrite.
public enum WorkTracker: String, CaseIterable, Identifiable, Sendable {
    case jira

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .jira: "Jira"
        }
    }

    /// Where the user creates the secret the tracker asks for.
    public var tokenHelp: URL? {
        switch self {
        case .jira: URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")
        }
    }
}

/// What a tracker account is made of, as the Settings window edits it.
public struct TrackerAccount: Equatable, Sendable {
    public var site = ""
    public var email = ""
    public var token = ""

    public init(site: String = "", email: String = "", token: String = "") {
        self.site = site; self.email = email; self.token = token
    }

    public init(jiraFrom config: Config) {
        self.init(site: config.site, email: config.email, token: config.token)
    }

    /// The site as the credentials file stores it: a host name, no scheme,
    /// no trailing slash.
    public var normalizedSite: String {
        site.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    }

    public var isComplete: Bool {
        !normalizedSite.isEmpty && !email.trimmingCharacters(in: .whitespaces).isEmpty && !token.isEmpty
    }

    /// The assignments this account writes into the credentials file, in
    /// the names the engine and jarkdown read.
    public var jiraAssignments: [(String, String)] {
        [("JIRA_DOMAIN", normalizedSite),
         ("JIRA_EMAIL", email.trimmingCharacters(in: .whitespacesAndNewlines)),
         ("JIRA_API_TOKEN", token.trimmingCharacters(in: .whitespacesAndNewlines))]
    }
}

/// A shell-style `.env` file (the credentials file): `KEY=value` lines.
public enum EnvFile {
    /// Sets each key, replacing its line when there is one (an `export`
    /// prefix is kept) and appending otherwise; other lines stay as they
    /// are. Values are single-quoted so the shell takes them literally.
    public static func upsert(_ text: String, _ assignments: [(String, String)]) -> String {
        var lines = text.isEmpty ? [] : text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        for (key, value) in assignments {
            let line = "\(key)=\(quote(value))"
            if let index = lines.firstIndex(where: { matches($0, key) }) {
                lines[index] = lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("export ")
                    ? "export " + line : line
            } else {
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Writes the file readable by the user only: it holds secrets.
    public static func write(_ assignments: [(String, String)], to path: String) throws {
        let url = URL(fileURLWithPath: path)
        let current = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try upsert(current, assignments).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }

    private static func matches(_ line: String, _ key: String) -> Bool {
        var trimmed = Substring(line.trimmingCharacters(in: .whitespaces))
        if trimmed.hasPrefix("export ") { trimmed = trimmed.dropFirst(7).drop { $0 == " " } }
        return trimmed.hasPrefix(key + "=")
    }

    /// Bare when safe, else single quotes; a value holding a single quote
    /// goes in double quotes (with `\`, `$`, `` ` `` and `"` escaped), which
    /// both the shell and `Config`'s reader take literally.
    static func quote(_ value: String) -> String {
        if value.range(of: #"^[A-Za-z0-9_./:@+=-]*$"#, options: .regularExpression) != nil { return value }
        guard value.contains("'") else { return "'" + value + "'" }
        var escaped = value
        for special in ["\\", "$", "`", "\""] {
            escaped = escaped.replacingOccurrences(of: special, with: "\\" + special)
        }
        return "\"" + escaped + "\""
    }
}

/// The kinds of notification the app posts, each with its own switch in
/// Settings → Notifications (UserDefaults, on unless turned off).
public enum NotificationKind: String, CaseIterable, Identifiable, Sendable {
    case newTicket
    case agentFinished
    case agentReview
    case reviewRequest
    case ownFeedback
    case ticketPullRequest

    public var id: String { rawValue }

    public var key: String { "notify." + rawValue }

    public var title: String {
        switch self {
        case .newTicket: "New tickets"
        case .agentFinished: "Agent finished or failed"
        case .agentReview: "Agent review ready"
        case .reviewRequest: "Review requested from you"
        case .ownFeedback: "Feedback on your pull requests"
        case .ticketPullRequest: "Ticket pull requests"
        }
    }

    public var detail: String {
        switch self {
        case .newTicket: "A ticket appears on the board, with an Analyze button."
        case .agentFinished: "An agent run ends, with how many files it changed."
        case .agentReview: "An agent finished reviewing someone's pull request."
        case .reviewRequest: "Someone asks for your review, or asks again."
        case .ownFeedback: "A reviewer approves, requests changes or comments."
        case .ticketPullRequest: "Failing checks, conflicts, ready to merge, merged."
        }
    }

    public func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }
}
