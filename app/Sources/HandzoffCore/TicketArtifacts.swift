import Foundation

/// A file an agent run leaves behind for a ticket. The engine copies each one
/// from the worktree into the central context dir when the run ends, so the
/// central copy is authoritative; a worktree copy only matters while a run is
/// in flight or for work that predates the copy.
public enum TicketArtifact: String, CaseIterable, Sendable {
    case analysis = "analysis.md"
    case summary = "summary.md"
    case testReport = "test-report.md"
    case question = "question.json"
    case pullRequestBody = "pr-body.md"
    case pullRequestTitle = "pr-title.txt"

    public func fileName(for key: String) -> String { "\(key)-\(rawValue)" }

    /// Every place the artifact may be, most authoritative first.
    public func candidates(for key: String, contextDir: String, config: Config) -> [String] {
        [contextDir + "/" + fileName(for: key)]
            + config.repos(for: key).map { Config.worktree(in: $0, for: key) + "/" + fileName(for: key) }
    }

    public func path(for key: String, contextDir: String, config: Config) -> String? {
        candidates(for: key, contextDir: contextDir, config: config)
            .first { FileManager.default.fileExists(atPath: $0) }
    }
}

public extension Config {
    /// Where the engine puts a ticket's worktree inside a repo.
    static func worktree(in repo: String, for key: String) -> String {
        repo + "/.worktrees/" + key
    }

    /// The ticket's existing worktrees, primary repo first.
    func worktrees(for key: String) -> [(repo: String, path: String)] {
        repos(for: key)
            .map { (repo: $0, path: Config.worktree(in: $0, for: key)) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// The verdict of a test report. Mirrors the engine's reading in
/// `record_agent_finish`, so a report edited after the run reconciles the
/// recorded result.
public enum TestVerdict {
    static let blockedMarkers = ["could not run", "did not run", "not run", "blocked", "unavailable",
                                 "infrastructure", "no playwright", "dockerfile", "setup failed"]

    /// `pass`, `fail` or `inconclusive` — the last verdict word in the first
    /// 30 lines — or nil when the report names none. A failed report that says
    /// its checks were blocked or never ran is inconclusive, not a product failure.
    public static func read(report text: String) -> String? {
        let window = text.components(separatedBy: .newlines).prefix(30).joined(separator: "\n").uppercased()
        let words = window.components(separatedBy: CharacterSet.alphanumerics.inverted)
        guard let verdict = words.last(where: { $0 == "PASS" || $0 == "FAIL" || $0 == "INCONCLUSIVE" }) else {
            return nil
        }
        if verdict == "INCONCLUSIVE" { return "inconclusive" }
        if verdict == "PASS" { return "pass" }
        let lower = text.lowercased()
        return blockedMarkers.contains(where: { lower.contains($0) }) ? "inconclusive" : "fail"
    }
}
