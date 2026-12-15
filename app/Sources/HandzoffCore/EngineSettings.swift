import Foundation

/// A setting the app can change without rewriting `config.env`. The app writes
/// `state/ui_<name>`; the engine applies those files after sourcing its config
/// (see `_override` in engine/bin/handzoff), so an override wins.
public enum EngineOverride: String, CaseIterable, Sendable {
    case workspaceRoot = "workspace_root"
    case contextDir = "context"
    case repoMap = "repomap"
    case maxParallel = "MAX_PARALLEL"
    case pollInterval = "POLL_INTERVAL"
    case agentPrompt = "AGENT_PROMPT"
    case analyzePrompt = "ANALYZE_PROMPT"
    case testPrompt = "TEST_PROMPT"
    case baseBranch = "BASE_BRANCH"
    case sandboxWriteDirs = "SANDBOX_WRITE_DIRS"
    case agentReadDirs = "AGENT_READ_DIRS"
    case testStackUp = "TEST_STACK_UP"
    case testStackDown = "TEST_STACK_DOWN"
    case testStackPortFirst = "TEST_STACK_PORT_FIRST"
    case testStackPortLast = "TEST_STACK_PORT_LAST"
    case prTitle = "PR_TITLE"
    case prText = "PR_TEXT"
    case prTextSkill = "PR_TEXT_SKILL"
    case prDraft = "PR_DRAFT"
    case prJiraLink = "PR_JIRA_LINK"
    case prJiraStatus = "PR_JIRA_STATUS"
    case prCleanupMerged = "PR_CLEANUP_MERGED"
    case prFixPrompt = "PR_FIX_PROMPT"
    case prReviewPrompt = "PR_REVIEW_PROMPT"
    case prListFilter = "PR_LIST_FILTER"
    case reviewPrompt = "REVIEW_PROMPT"
    case reviewAnyAuthor = "REVIEW_ANY_AUTHOR"

    /// What the engine uses when neither `config.env` nor an override sets
    /// the variable (its `${VAR:-default}`), so the Settings window shows the
    /// value in force and saving it unchanged leaves no override behind.
    /// Long built-in prompts are not repeated here: an empty field stands for
    /// them.
    public var engineDefault: String? {
        switch self {
        case .testStackPortFirst: "5100"
        case .testStackPortLast: "5199"
        case .prTitle: "$TYPE: $KEY $TITLE"
        case .prText: "agent"
        case .prDraft, .prJiraLink, .prCleanupMerged: "1"
        case .reviewAnyAuthor: "0"
        case .prListFilter: "archived:false"
        default: nil
        }
    }

    /// Comma-separated folder lists.
    public var isFolderList: Bool { self == .sandboxWriteDirs || self == .agentReadDirs }

    /// Settings stored as `1` / `0`.
    public var isFlag: Bool {
        [.prDraft, .prJiraLink, .prCleanupMerged, .reviewAnyAuthor].contains(self)
    }

    func path(stateDir: String) -> String { stateDir + "/ui_" + rawValue }

    /// The stored override, or nil when there is none. An empty file is no
    /// override, and trailing newlines are dropped — both as the shell reads it.
    public func read(stateDir: String) -> String? {
        guard let raw = try? String(contentsOfFile: path(stateDir: stateDir), encoding: .utf8) else { return nil }
        var value = Substring(raw)
        while value.last == "\n" || value.last == "\r" { value = value.dropLast() }
        return value.isEmpty ? nil : String(value)
    }

    /// Stores `value` as the override. A value that is empty, or the same as
    /// what `config.env` already says (`base`), removes the override instead:
    /// a stale copy would otherwise keep shadowing later edits to `config.env`.
    public func write(_ value: String, base: String?, stateDir: String) {
        let file = path(stateDir: stateDir)
        if value.isEmpty || value == base {
            try? FileManager.default.removeItem(atPath: file)
            return
        }
        try? FileManager.default.createDirectory(atPath: stateDir, withIntermediateDirectories: true)
        try? value.write(toFile: file, atomically: true, encoding: .utf8)
    }
}

/// The Jira project → repositories map in its editable text form: one
/// `PROJECT=repoA,repoB` line per project, first repo is the primary. The same
/// text is the `repomap` override the engine reads.
public enum RepoMap {
    public static func parse(_ text: String) -> [String: String] {
        var map: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let project = line[..<equals].filter { !$0.isWhitespace }
            let repos = line[line.index(after: equals)...]
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !project.isEmpty, !repos.isEmpty else { continue }
            map[String(project)] = repos.joined(separator: ",")
        }
        return map
    }

    public static func format(_ map: [String: String]) -> String {
        map.keys.sorted().map { "\($0)=\(map[$0] ?? "")" }.joined(separator: "\n")
    }

    /// `REPO_MAP[PROJECT]="repoA,repoB"` assignments of a `config.env`.
    static func parse(configEnv text: String) -> [String: String] {
        var map: [String: String] = [:]
        let pattern = #"REPO_MAP\[([A-Za-z0-9_]+)\]=["']([^"']*)["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [:] }
        for line in text.split(whereSeparator: \.isNewline) {
            let line = String(line)
            guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") else { continue }
            for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                guard let project = Range(match.range(at: 1), in: line),
                      let repos = Range(match.range(at: 2), in: line) else { continue }
                map[String(line[project])] = String(line[repos])
            }
        }
        return map
    }
}
