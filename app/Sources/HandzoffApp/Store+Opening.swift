import AppKit
import Foundation
import HandzoffCore

/// Bridges NSMenu item actions to a closure (menus need @objc targets).
final class MenuCoordinator: NSObject {
    nonisolated(unsafe) static var chooseHandler: ((Int) -> Void)?

    @objc func choose(_ sender: NSMenuItem) {
        MenuCoordinator.chooseHandler?(sender.tag)
        MenuCoordinator.chooseHandler = nil
    }
}

/// Opening things for a ticket: its worktrees, generated files, sessions and
/// Jira page. Nothing here changes board state.
extension Store {
    struct WorktreeOption {
        let name: String
        let path: String
    }

    func worktreeOptions(_ ticket: Ticket) -> [WorktreeOption] {
        config.worktrees(for: ticket.key).map {
            WorktreeOption(name: URL(fileURLWithPath: $0.repo).lastPathComponent, path: $0.path)
        }
    }

    /// Opens a file or folder in the configured editor, or with the system
    /// default when that app is not installed. Safe to call from any thread.
    nonisolated func openPath(_ path: String) {
        let editor = UserDefaults.standard.string(forKey: "editorApp") ?? Self.defaultEditorApp
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-a", editor, path]
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return }
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                DispatchQueue.main.async { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            }
        }
    }

    func openAnalysis(_ ticket: Ticket) {
        if let path = path(.analysis, ticket.key) { openPath(path) }
    }

    /// Analysis briefs are meant to be pasted into Jira. Render the markdown to
    /// HTML (via `handzoff html`) and put it on the pasteboard so a plain Cmd+V
    /// keeps the formatting; the markdown is the plain-text fallback.
    func copyAnalysisForJira(_ ticket: Ticket) {
        guard let markdown = path(.analysis, ticket.key) else { return }
        let path = scriptOutput(["html", ticket.key])
        guard !path.isEmpty,
              let html = try? String(contentsOfFile: path, encoding: .utf8),
              !html.isEmpty else { return }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(html, forType: .html)
        if let source = try? String(contentsOfFile: markdown, encoding: .utf8) {
            pasteboard.setString(source, forType: .string)
        }
    }

    func openSummary(_ ticket: Ticket) {
        if let path = path(.summary, ticket.key) { openPath(path) }
    }

    func openTestReport(_ ticket: Ticket) {
        if let path = path(.testReport, ticket.key) { openPath(path) }
    }

    /// Re-downloads the ticket MD + attachments and re-syncs worktree copies.
    func refetchContext(_ ticket: Ticket) { runScript(["refetch", ticket.key]) }

    /// Opens the opencode TUI in the ticket's worktree (same env as the agent),
    /// letting the user view/continue the agent's session.
    func openInOpenCode(_ ticket: Ticket) { runScript(["tui", ticket.key]) }

    /// Resumes the ticket's existing opencode session (validates then runs -s).
    func continueSession(_ ticket: Ticket) { runScript(["continue", ticket.key]) }

    /// Opens the ticket's worktree in T3 Code, preferring the thread T3 imported
    /// from the ticket's own OpenCode session: an imported thread keeps pointing at
    /// that session, so it carries the handzoff transcript and both frontends
    /// continue the same conversation. Falls back to the folder's newest thread,
    /// then to the folder as a project.
    func openInT3(_ ticket: Ticket) {
        guard let worktree = worktreeOptions(ticket).first?.path else { return }
        let session = ticketSession(key: ticket.key, worktree: worktree)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = T3Session.resolve(worktree: worktree, session: session)
            DispatchQueue.main.async {
                switch outcome {
                case .thread(let thread):
                    if let url = URL(string: T3.link(for: thread)) {
                        NSWorkspace.shared.open(url)
                    }
                case .openedProject:
                    break
                case .failed(let message):
                    self?.lastError = message
                }
            }
        }
    }

    /// The OpenCode session handzoff recorded for the ticket, when it belongs to
    /// this worktree and has not gone stale — the id T3 needs to find the thread it
    /// imported from it.
    private func ticketSession(key: String, worktree: String) -> String? {
        let url = URL(fileURLWithPath: config.stateDir + "/sessions.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return EngineSessions.record(for: key, worktree: worktree, fromJSON: data)?.sessionID
    }

    /// Regenerates + opens the transcript of the ticket's session.
    func viewTranscript(_ ticket: Ticket) {
        runScript(["history", ticket.key])
        let path = contextDir + "/\(ticket.key)-transcript.md"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            for _ in 0..<60 where !fm.fileExists(atPath: path) {
                Thread.sleep(forTimeInterval: 0.25)
            }
            if fm.fileExists(atPath: path) { self?.openPath(path) }
        }
    }

    /// Whether a live session record exists for the ticket (enables continue/transcript).
    func sessionExists(_ key: String) -> Bool {
        let url = URL(fileURLWithPath: config.stateDir + "/sessions.json")
        guard let data = try? Data(contentsOf: url),
              let session = EngineSessions.record(for: key, fromJSON: data) else { return false }
        return !session.stale && FileManager.default.fileExists(atPath: session.worktree)
    }

    func pendingQuestion(_ key: String) -> AgentQuestion? {
        path(.question, key).flatMap(AgentQuestion.load(from:))
    }

    /// Answers a pending question and resumes the agent headlessly.
    func answerQuestion(_ ticket: Ticket, answer: String) {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        runScript(["answer", ticket.key, trimmed])
    }

    /// Opens the agent log in VS Code (the tail holds the failure reason).
    func openLog(_ ticket: Ticket) {
        guard let repo = config.repos(for: ticket.key).first else { return }
        let log = Config.worktree(in: repo, for: ticket.key) + "/.agent.log"
        guard FileManager.default.fileExists(atPath: log) else {
            openWorktree(ticket)
            return
        }
        openPath(log)
    }

    /// Non-interactive open: single worktree directly, several as multi-root workspace.
    func openWorktree(_ ticket: Ticket) {
        let worktrees = worktreeOptions(ticket)
        guard !worktrees.isEmpty else { return }
        if worktrees.count == 1 {
            openPath(worktrees[0].path)
        } else {
            openMultiRootWorkspace(ticket, worktrees: worktrees)
        }
    }

    /// Shows the ticket's worktree folders in Finder, one window per repo.
    func revealWorktreesInFinder(_ ticket: Ticket) {
        for worktree in worktreeOptions(ticket) {
            NSWorkspace.shared.open(URL(fileURLWithPath: worktree.path, isDirectory: true))
        }
    }

    /// Worktrees where the agent actually left tracked changes — the repo menu
    /// only offers these (empty worktrees are noise).
    func changedWorktrees(_ ticket: Ticket) -> [WorktreeOption] {
        worktreeOptions(ticket).filter { Git.hasTrackedChanges(at: $0.path) }
    }

    /// Click on a row: opens the worktree — single repo directly, multi-repo
    /// via a repo-selection menu. Agent actions live in hover buttons.
    func rowTapped(_ ticket: Ticket) {
        let changed = changedWorktrees(ticket)
        if changed.count == 1 {
            openPath(changed[0].path)
            return
        }
        if changed.count > 1 {
            presentRepoMenu(ticket, worktrees: changed)
            return
        }
        // no tracked changes anywhere (fresh/analyze-only) — offer everything
        let all = worktreeOptions(ticket)
        if all.count <= 1 {
            openWorktree(ticket)
        } else {
            presentRepoMenu(ticket, worktrees: all)
        }
    }

    func openMultiRootWorkspace(_ ticket: Ticket, worktrees: [WorktreeOption]) {
        let dir = URL(fileURLWithPath: config.stateDir + "/workspaces", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let folders = worktrees.map { "{ \"path\": \"\($0.path)\" }" }.joined(separator: ", ")
        let wsURL = dir.appendingPathComponent("\(ticket.key).code-workspace")
        try? "{ \"folders\": [\(folders)] }".write(to: wsURL, atomically: true, encoding: .utf8)
        NSWorkspace.shared.open(wsURL)
    }

    private func presentRepoMenu(_ ticket: Ticket, worktrees: [WorktreeOption]) {
        let menu = NSMenu()
        let coordinator = MenuCoordinator()

        let all = NSMenuItem(title: "Open all (\(worktrees.count) repos)", action: #selector(MenuCoordinator.choose(_:)), keyEquivalent: "")
        all.tag = -1
        all.target = coordinator
        menu.addItem(all)
        menu.addItem(.separator())
        for (index, option) in worktrees.enumerated() {
            let item = NSMenuItem(title: option.name, action: #selector(MenuCoordinator.choose(_:)), keyEquivalent: "")
            item.tag = index
            item.target = coordinator
            menu.addItem(item)
        }
        MenuCoordinator.chooseHandler = { [weak self] index in
            guard let self else { return }
            if index < 0 {
                self.openMultiRootWorkspace(ticket, worktrees: worktrees)
            } else if worktrees.indices.contains(index) {
                self.openPath(worktrees[index].path)
            }
        }

        let mouse = NSEvent.mouseLocation
        guard let contentView = NSApp.windows
            .first(where: { $0.isVisible && $0.frame.contains(mouse) })?
            .contentView else {
            openMultiRootWorkspace(ticket, worktrees: worktrees)
            return
        }
        menu.popUp(positioning: nil, at: contentView.convert(mouse, from: nil), in: contentView)
    }

    func openJira(_ key: String) {
        guard !Self.liveDemo, let url = URL(string: "https://\(config.site)/browse/\(key)") else { return }
        NSWorkspace.shared.open(url)
    }
}
