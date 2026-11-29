import Foundation

/// The engine's ticket → OpenCode session registry (`state/sessions.json`). T3 Code
/// imports OpenCode sessions as threads that keep pointing at the same session, so
/// this record is the bridge between a ticket and the T3 thread that continues it.
public struct EngineSession: Equatable, Sendable {
    public let sessionID: String
    public let worktree: String
    public let stale: Bool

    public init(sessionID: String, worktree: String, stale: Bool) {
        self.sessionID = sessionID
        self.worktree = worktree
        self.stale = stale
    }
}

public enum EngineSessions {
    /// The ticket's recorded session, whether or not its worktree still exists; row
    /// shape is the only thing validated here.
    public static func record(for key: String, fromJSON data: Data) -> EngineSession? {
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let row = dict[key] as? [String: Any] else { return nil }
        let sessionID = row["sessionId"] as? String ?? ""
        guard !sessionID.isEmpty else { return nil }
        return EngineSession(
            sessionID: sessionID,
            worktree: row["worktree"] as? String ?? "",
            stale: row["stale"] as? Bool ?? false
        )
    }

    /// The session worth opening in T3 for this worktree: recorded, fresh, and
    /// belonging to that worktree. A relocated or dead worktree keeps its session id
    /// around, and following it would open a conversation for a folder that is gone.
    public static func record(for key: String, worktree: String, fromJSON data: Data) -> EngineSession? {
        guard let session = record(for: key, fromJSON: data), !session.stale else { return nil }
        let recorded = URL(fileURLWithPath: session.worktree).standardizedFileURL.path
        let wanted = URL(fileURLWithPath: worktree).standardizedFileURL.path
        return recorded == wanted ? session : nil
    }
}
