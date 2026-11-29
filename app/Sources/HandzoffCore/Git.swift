import Foundation

/// Single wrapper for the git subprocess invocations that were previously
/// copy-pasted in three places.
public enum Git {
    @discardableResult
    public static func run(_ args: [String], cwd: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }

    public static func hasTrackedChanges(at dir: String) -> Bool {
        guard let out = run(["status", "--porcelain", "-uno"], cwd: dir) else { return false }
        return !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func changedFiles(at dir: String) -> [String] {
        guard let out = run(["status", "--porcelain", "-uno"], cwd: dir) else { return [] }
        return out.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
