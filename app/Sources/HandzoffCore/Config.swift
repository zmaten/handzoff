import Foundation

/// Central locations, resolved the same way as the engine (engine/bin/handzoff).
/// A GUI app does not inherit shell variables, so the `HANDZOFF_*` overrides
/// only apply when the app is launched from a shell (tests, autotest).
public enum AppPaths {
    /// `~/.config/handzoff/config.env`, or `HANDZOFF_CONFIG`.
    public static func config(env: [String: String] = ProcessInfo.processInfo.environment,
                              home: String = NSHomeDirectory()) -> String {
        env["HANDZOFF_CONFIG"] ?? home + "/.config/handzoff/config.env"
    }

    /// `~/.local/share/handzoff`, or `HANDZOFF_HOME`.
    public static func dataDir(env: [String: String] = ProcessInfo.processInfo.environment,
                               home: String = NSHomeDirectory()) -> String {
        env["HANDZOFF_HOME"] ?? home + "/.local/share/handzoff"
    }

    /// `<data>/state`, or `HANDZOFF_STATE`.
    public static func stateDir(env: [String: String] = ProcessInfo.processInfo.environment,
                                home: String = NSHomeDirectory()) -> String {
        env["HANDZOFF_STATE"] ?? dataDir(env: env, home: home) + "/state"
    }

    /// The engine CLI: `HANDZOFF_CLI`, then the installer's `~/.local/bin`
    /// symlink, then the first `handzoff` on `PATH`.
    public static func cli(env: [String: String] = ProcessInfo.processInfo.environment,
                           home: String = NSHomeDirectory(),
                           isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) })
        -> String {
        if let explicit = env["HANDZOFF_CLI"] { return explicit }
        let installed = home + "/.local/bin/handzoff"
        if isExecutable(installed) { return installed }
        for dir in (env["PATH"] ?? "").split(separator: ":") {
            let candidate = String(dir) + "/handzoff"
            if isExecutable(candidate) { return candidate }
        }
        return installed
    }

    public static var configFile: String { config() }
    public static var script: String { cli() }
}

public struct Ticket: Identifiable, Equatable, Codable {
    public init(key: String, summary: String, status: String,
                statusCategory: String? = nil) {
        self.key = key; self.summary = summary; self.status = status
        self.statusCategory = statusCategory
    }
    public let key: String
    public let summary: String
    public let status: String
    public let statusCategory: String?
    public var id: String { key }

    /// True when Jira says this ticket is finished as far as the board cares:
    /// its status category is Done, or its status is one the user configured
    /// as settling. Workflows often park finished work in a custom status that
    /// Jira still files under an open category, so the name list is the only
    /// way to express "this is handed off".
    public func settlesBoard(extraStatuses: [String]) -> Bool {
        if statusCategory?.caseInsensitiveCompare("Done") == .orderedSame { return true }
        if status.caseInsensitiveCompare("Done") == .orderedSame { return true }
        return extraStatuses.contains { $0.caseInsensitiveCompare(status) == .orderedSame }
    }
}

public struct Config: Sendable {
    public init() {}
    public var site = ""
    public var email = ""
    public var token = ""
    /// The engine's ticket query (`UI_JQL`, else `JQL`).
    public var jql = ""
    public var stateDir = ""
    /// Jira project key → comma-separated repos, as configured (first = primary).
    public var repoMap: [String: String] = [:]
    public var agentModel = ""
    public var workspaceRoot = ""
    /// Where ticket context (markdown, attachments, analysis, summaries) lives.
    public var contextDir = ""
    public var maxParallel = ""
    public var pollInterval = ""
    public var agentPrompt = ""
    public var analyzePrompt = ""
    public var testPrompt = ""
    /// New pull requests open as drafts (`PR_DRAFT`, on unless set to 0).
    public var pullRequestDraft = true
    /// The agent drafts pull request titles and descriptions (`PR_TEXT`, on
    /// unless set to ticket).
    public var pullRequestTextByAgent = true
    /// Agents may review pull requests of authors outside the repository's
    /// team (`REVIEW_ANY_AUTHOR=1`); off unless asked for.
    public var reviewAnyAuthor = false
    /// Path to the credentials .env (AGENT_MODEL is persisted there).
    public var credsFile = ""
    /// What `config.env` alone says for each overridable setting — the value
    /// a setting falls back to once its override is removed.
    public var fileValues: [EngineOverride: String] = [:]
    /// The value in force for every overridable setting: the override, else
    /// `config.env`, else the engine's default.
    public var engine: [EngineOverride: String] = [:]

    /// Repo directories for a ticket key (primary first). Entries may be
    /// absolute paths or directory names resolved against `workspaceRoot`.
    public func repos(for key: String) -> [String] {
        guard let project = key.split(separator: "-").first,
              let raw = repoMap[String(project)] else { return [] }
        return raw.split(separator: ",")
            .map { Config.expand(String($0)) }
            .map { repo in
                if repo.hasPrefix("/") { return repo }
                return workspaceRoot.isEmpty ? repo : workspaceRoot + "/" + repo
            }
            .filter { FileManager.default.fileExists(atPath: $0) }
    }

    /// Primary repo directory, if any exists.
    public func repo(for key: String) -> String? { repos(for: key).first }

    /// Reads `config.env` (plus the credentials file it names) and applies
    /// the app's overrides, in the same order as the engine does.
    public static func load(configPath: String = AppPaths.configFile,
                            stateDir: String = AppPaths.stateDir(),
                            env: [String: String] = ProcessInfo.processInfo.environment) -> Config {
        var c = Config()
        c.stateDir = stateDir

        var values = parseEnvFile(configPath)
        let credsPath = expand(values["JIRA_CREDS_FILE"] ?? "")
        c.credsFile = credsPath
        // credentials file wins on conflicts (single source of truth)
        values.merge(parseEnvFile(credsPath)) { _, new in new }

        c.site = expand(values["JIRA_SITE"] ?? "", vars: values)
            .replacingOccurrences(of: "https://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        if c.site.isEmpty { c.site = values["JIRA_DOMAIN"] ?? "" }
        c.email = values["JIRA_EMAIL"] ?? ""
        c.token = values["JIRA_API_TOKEN"] ?? ""
        c.jql = values["UI_JQL"] ?? values["JQL"] ?? ""
        c.agentModel = values["AGENT_MODEL"] ?? ""

        let configText = (try? String(contentsOfFile: configPath, encoding: .utf8)) ?? ""
        var base: [EngineOverride: String] = [
            .workspaceRoot: expand(values["WORKSPACE_ROOT"] ?? "$HOME/src", vars: values),
            .repoMap: RepoMap.format(RepoMap.parse(configEnv: configText)),
            .maxParallel: values["MAX_PARALLEL"] ?? "",
            .pollInterval: values["POLL_INTERVAL"] ?? "",
            .agentPrompt: values["AGENT_PROMPT"] ?? "",
            .analyzePrompt: values["ANALYZE_PROMPT"] ?? "",
            .testPrompt: values["TEST_PROMPT"] ?? "",
        ]
        // the settings the app only passes through: config.env, else the
        // engine's own default
        for setting in EngineOverride.allCases where base[setting] == nil && setting != .contextDir {
            let raw = values[setting.rawValue] ?? setting.engineDefault ?? ""
            // folder lists are spliced into the sandbox profile as written,
            // and the engine expands only a leading ~: show and store them
            // with $HOME and ${VAR} already resolved
            base[setting] = setting.isFolderList ? folderList(raw, vars: values) : raw
        }
        func effective(_ setting: EngineOverride) -> String {
            setting.read(stateDir: stateDir) ?? base[setting] ?? ""
        }
        c.workspaceRoot = effective(.workspaceRoot)
        // the context default follows the effective root, as in the engine
        base[.contextDir] = env["HANDZOFF_CONTEXT_DIR"] ?? c.workspaceRoot + "/.jira-context"
        c.contextDir = effective(.contextDir)
        c.repoMap = RepoMap.parse(effective(.repoMap))
        c.maxParallel = effective(.maxParallel)
        c.pollInterval = effective(.pollInterval)
        c.agentPrompt = effective(.agentPrompt)
        c.analyzePrompt = effective(.analyzePrompt)
        c.testPrompt = effective(.testPrompt)
        for setting in EngineOverride.allCases { c.engine[setting] = effective(setting) }
        c.pullRequestDraft = effective(.prDraft) != "0"
        c.pullRequestTextByAgent = effective(.prText) != "ticket"
        c.reviewAnyAuthor = effective(.reviewAnyAuthor) == "1"
        c.fileValues = base
        return c
    }

    /// A comma-separated folder list with each entry expanded and blanks
    /// dropped: `$HOME/.cargo, ~/x` → `/Users/me/.cargo,/Users/me/x`.
    public static func folderList(_ list: String, vars: [String: String] = [:]) -> String {
        list.split(separator: ",")
            .map { expand($0.trimmingCharacters(in: .whitespaces), vars: vars) }
            .filter { !$0.isEmpty }
            .joined(separator: ",")
    }

    /// Expands $HOME, ~, ${VAR}, ${VAR:-default}. Single pass over `${}` blocks;
    /// unknown vars become empty; capped against pathological input.
    public static func expand(_ raw: String, vars: [String: String] = [:]) -> String {
        var value = raw
        for _ in 0..<100 {
            guard let dollar = value.firstIndex(of: "$") else { break }
            if let openRange = value.range(of: "${", range: dollar..<value.endIndex),
               let closeRange = value.range(of: "}", range: openRange.upperBound..<value.endIndex) {
                let inner = String(value[openRange.upperBound..<closeRange.lowerBound])
                let resolved: String
                if let sep = inner.range(of: ":-") {
                    let name = String(inner[..<sep.lowerBound])
                    let fallback = String(inner[sep.upperBound...]).replacingOccurrences(of: "$HOME", with: NSHomeDirectory())
                    let current = vars[name] ?? ""
                    resolved = current.isEmpty ? fallback : current
                } else {
                    resolved = inner == "HOME" ? NSHomeDirectory() : (vars[inner] ?? "")
                }
                value.replaceSubrange(dollar..<closeRange.upperBound, with: resolved)
            } else {
                // plain $VAR / $HOME form
                let wordEnd = value[value.index(after: dollar)...]
                    .firstIndex(where: { !($0.isLetter || $0.isNumber || $0 == "_") }) ?? value.endIndex
                let name = String(value[value.index(after: dollar)..<wordEnd])
                let replacement = name == "HOME" ? NSHomeDirectory() : (vars[name] ?? "")
                value.replaceSubrange(dollar..<wordEnd, with: replacement)
            }
        }
        // expand only a leading ~ (expandingTildeInPath would also collapse
        // "//" to "/" inside URLs, corrupting values like https://host)
        if value.hasPrefix("~") {
            let rest = value.dropFirst()
            value = rest.hasPrefix("/") ? NSHomeDirectory() + rest : NSHomeDirectory() + "/" + rest
        }
        return value
    }

    /// Extracts every KEY="VALUE" / KEY=VALUE assignment; handles `export`,
    /// multiple assignments per line, quotes; skips comments and conditionals.
    private static func parseEnvFile(_ path: String) -> [String: String] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [:] }
        var result: [String: String] = [:]
        let pattern = "(?:^|[\\s;])(?:export\\s+)?([A-Za-z_][A-Za-z_0-9]*)=(\"([^\"]*)\"|'([^']*)'|([^\\s]*))"
        let regex = try? NSRegularExpression(pattern: pattern)
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") { continue }
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            for match in (regex?.matches(in: trimmed, range: range) ?? []) {
                func group(_ i: Int) -> String {
                    guard let r = Range(match.range(at: i), in: trimmed) else { return "" }
                    return String(trimmed[r])
                }
                let key = group(1)
                var value = ""
                for i in [3, 4, 5] where match.range(at: i).location != NSNotFound {
                    value = group(i); break
                }
                result[key] = value
            }
        }
        return result
    }

    public var isValid: Bool { !site.isEmpty && !email.isEmpty && !token.isEmpty && !jql.isEmpty }
}
