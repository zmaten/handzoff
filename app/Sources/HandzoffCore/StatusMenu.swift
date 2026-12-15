import Foundation

/// Text for the status item's right-click menu, kept here so it is tested.
public enum StatusMenuText {
    /// "No agents running", "1 agent running", "3 agents running · 1 paused".
    public static func agents(running: Int, paused: Int) -> String {
        let head = running == 0 ? "No agents running"
            : "\(running) agent\(running == 1 ? "" : "s") running"
        return paused == 0 ? head : "\(head) · \(paused) paused"
    }
}

/// Release tags (`v1.2.0`) against the running build's version, which
/// `build-app.sh` takes from `git describe`: `v1.1.0`, `v1.1.0-58-g46a3c0a`
/// (58 commits after v1.1.0), a bare hash or `dev`.
public enum ReleaseVersion {
    /// The numeric part of a tag or a `git describe` version; nil when it has none.
    public static func numbers(_ version: String) -> [Int]? {
        var text = Substring(version)
        if text.first == "v" || text.first == "V" { text = text.dropFirst() }
        // "1.1.0-58-g46a3c0a": the release the build started from
        let base = text.split(separator: "-", maxSplits: 1).first ?? ""
        let parts = base.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 }
    }

    /// True when `latest` is a later release than the one `current` was built
    /// from. A build after a release is not behind that release.
    public static func isNewer(_ latest: String, than current: String) -> Bool {
        guard let new = numbers(latest), let old = numbers(current) else { return false }
        for index in 0..<max(new.count, old.count) {
            let a = index < new.count ? new[index] : 0, b = index < old.count ? old[index] : 0
            if a != b { return a > b }
        }
        return false
    }
}
