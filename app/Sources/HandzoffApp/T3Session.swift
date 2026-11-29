import Foundation
import HandzoffCore

/// Bridges a ticket worktree to T3 Code. The app's CLI runs the Electron binary
/// as Node, so these calls block and belong off the main thread.
enum T3Session {
    enum Outcome: Sendable {
        case thread(T3Thread)
        /// The folder is now a project; the app decides what to show in it.
        case openedProject
        case failed(String)
    }

    /// The thread to land on, in order of how exactly it answers "the ticket's
    /// conversation": the thread T3 imported from the ticket's OpenCode session,
    /// then the most recently active thread in the folder, then the folder itself.
    static func resolve(worktree: String, session: String?) -> Outcome {
        // The worktree has to be its own project before it can be addressed:
        // `thread list --project <path>` resolves to the nearest *containing*
        // project, so a worktree inside a repo would otherwise list the repo's
        // conversations. Registering it also makes the app's own resolution
        // land on the ticket folder. A duplicate is expected and harmless.
        _ = run(["project", "add", worktree])

        let listing = run(["thread", "list", "--project", worktree, "--json"])
        if listing.status == 0 {
            if let session, !session.isEmpty,
               let imported = T3.thread(matching: T3.importedThreadIDs(session: session), fromJSON: listing.output) {
                return .thread(imported)
            }
            if let newest = T3.newestThread(fromJSON: listing.output) {
                return .thread(newest)
            }
        }
        return open(worktree)
    }

    private static func open(_ worktree: String) -> Outcome {
        run(["app", worktree]).status == 0
            ? .openedProject
            : .failed("T3 Code could not open \(worktree) — is the app running?")
    }

    private static func run(_ arguments: [String]) -> (status: Int32, output: Data) {
        let process = Process()
        let cli = T3.cliPath
        if cli.hasPrefix("/") {
            process.executableURL = URL(fileURLWithPath: cli)
            process.arguments = arguments
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [cli] + arguments
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return (-1, Data()) }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }
}
