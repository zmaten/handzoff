import Foundation

/// One T3 Code conversation. Handzoff only needs the pair that addresses it on
/// disk and in the app's deep links.
public struct T3Thread: Equatable, Sendable {
    public let projectID: String
    public let threadID: String

    public init(projectID: String, threadID: String) {
        self.projectID = projectID
        self.threadID = threadID
    }
}

/// T3 Code exposes `t3 thread list --json` and takes
/// `t3code://threads/<project>/<thread>`. Translating a ticket worktree into the
/// conversation it was last worked in is the whole integration; everything else
/// T3 already owns.
public enum T3 {
    /// `t3 thread list` prints newest first, so the first complete record is the
    /// conversation that was last active in that folder. Malformed rows are
    /// skipped rather than surfaced: the caller falls back to opening the
    /// worktree as a project.
    public static func newestThread(fromJSON data: Data) -> T3Thread? {
        threadRows(fromJSON: data).compactMap { row in
            let project = row["projectId"] as? String ?? ""
            let thread = row["threadId"] as? String ?? ""
            return project.isEmpty || thread.isEmpty ? nil : T3Thread(projectID: project, threadID: thread)
        }.first
    }

    /// The thread T3 created when it imported a provider-owned session, if this
    /// listing holds it. Imported threads are addressed by an id T3 derives from
    /// the provider's session id, so a ticket's OpenCode session can be found
    /// without guessing from titles.
    public static func thread(matching ids: [String], fromJSON data: Data) -> T3Thread? {
        let wanted = Set(ids)
        for row in threadRows(fromJSON: data) {
            let project = row["projectId"] as? String ?? ""
            let thread = row["threadId"] as? String ?? ""
            if wanted.contains(thread) && !project.isEmpty {
                return T3Thread(projectID: project, threadID: thread)
            }
        }
        return nil
    }

    /// T3 derives an imported thread's id as `thread:provider:<driver>
    /// [:provider-instance:<instance>]:native-thread:<encoded session id>`. Both
    /// shapes are returned because T3 also derives provider-thread ids without the
    /// instance segment; whichever the app used is the one the listing holds.
    public static func importedThreadIDs(
        session: String,
        driver: String = "opencode",
        instance: String = "opencode"
    ) -> [String] {
        let head = ["thread", "provider", driver]
        let withInstance = head + ["provider-instance", instance, "native-thread", session]
        let withoutInstance = head + ["native-thread", session]
        return [joinID(withInstance), joinID(withoutInstance)]
    }

    /// Deep link the app parses as host `threads` + path `/<project>/<thread>`;
    /// opening it also launches the app when it is not running.
    public static func link(for thread: T3Thread) -> String {
        "t3code://threads/\(thread.projectID)/\(thread.threadID)"
    }

    /// The CLI shim the app installs, falling back to `t3` on `PATH`. Handzoff is
    /// started from Finder, so a bare `t3` is resolved through `/usr/bin/env`.
    public static var cliPath: String {
        let shim = NSString(string: "~/.t3/bin/t3").expandingTildeInPath
        return FileManager.default.isExecutableFile(atPath: shim) ? shim : "t3"
    }

    private static func threadRows(fromJSON data: Data) -> [[String: Any]] {
        (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
    }

    /// Mirrors the app's `encodeURIComponent` segment encoding, which leaves
    /// `A-Za-z0-9-_.!~*'()` alone and percent-encodes the rest of the UTF-8 bytes.
    private static func joinID(_ parts: [String]) -> String {
        parts.map(encodeComponent).joined(separator: ":")
    }

    private static func encodeComponent(_ value: String) -> String {
        let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        var out = ""
        for byte in value.utf8 {
            let scalar = UnicodeScalar(byte)
            if byte < 0x80 && unreserved.contains(Character(scalar)) {
                out.append(Character(scalar))
            } else {
                out += String(format: "%%%02X", Int(byte))
            }
        }
        return out
    }
}
