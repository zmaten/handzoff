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
