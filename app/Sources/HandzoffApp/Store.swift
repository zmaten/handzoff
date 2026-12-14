import Foundation
import HandzoffCore
import SwiftUI
import AppKit

struct SettleUndo: Identifiable {
    let id = UUID()
    let ticket: Ticket
}

struct SectionResult: Identifiable, Equatable {
    let section: TicketSection
    var tickets: [Ticket]
    var error: String?
    var cachedAt: Date? = nil

    var id: UUID { section.id }
}

private struct CachedSection: Codable {
    let id: UUID
    let jql: String
    let tickets: [Ticket]
    let savedAt: Date
}

@MainActor
final class Store: ObservableObject {
    /// Safety-net section: local agent work must stay visible even when the
    /// ticket is Done in Jira or no configured section query matches it.
    nonisolated private static let localWorkSection = TicketSection(
        id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!,
        name: "Local work",
        jql: "",
        collapsible: false
    )

    nonisolated static let snoozedSection = TicketSection(
        id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A3")!,
        name: "Snoozed",
        jql: "",
        collapsible: true
    )

    nonisolated private static let defaultPromptTemplates = [
        "Review the current diff and fix any issues you find.",
        "Fix the failing tests.",
        "Explain the current change and its risks.",
        "Write a concise PR summary for this ticket.",
        "Find the root cause before changing anything.",
        "Commit the changes into a logical sequence of commits."
    ]

    @Published var tickets: [Ticket] = []
    /// An agent review whose findings the panel should open (a notification's
    /// "Show review"); the panel clears it once the sheet is up.
    @Published var requestedFindings: String?
    /// Named JQL sections. The list order is the board order.
    @Published var sections: [TicketSection] = []
    /// Section ids the user has collapsed. Persisted across panel/restart.
    @Published var collapsedSections: Set<UUID> = []
    /// Latest fetch result per section, in the same order as `sections`.
    @Published var sectionResults: [SectionResult] = []
    /// Tickets added by hand from Jira search. Kept separate from the fetched
    /// list so the periodic refresh cannot drop them.
    @Published var extraTickets: [Ticket] = []
    @Published var searchResults: [Ticket] = []
    @Published var isSearching = false
    @Published var searchError: String?
    @Published var agentStates = AgentsFile()
    @Published var settledKeys: Set<String> = []
    /// Full ticket details for the archive. Kept separately from the active
    /// sections so settled rows remain openable even when Jira no longer
    /// returns them.
    @Published var settledTickets: [Ticket] = []
    @Published var settledAt: [String: Date] = [:]
    /// Tickets the user manually unsettled; Jira Done must not re-settle them.
    @Published var unsettledOverrides: Set<String> = []
    @Published var snoozedUntil: [String: Date] = [:]
    @Published var settleUndo: SettleUndo?
    @Published var lastPrompts: [String: String] = [:]
    @Published var promptTemplates: [String] = []
    /// Jira status names that settle a ticket even though Jira files them
    /// under an open status category (e.g. a custom "Test" handoff status).
    @Published var settledStatuses: [String] = []
    @Published var hiddenKeys: Set<String> = []
    @Published var newKeys: Set<String> = []
    /// Brief menubar flash when the periodic fetch finds arrivals.
    @Published var newTicketGlow = false
    @Published var needsReviewKeys: Set<String> = []
    /// Pull requests per ticket, as the engine last read them (`state/prs.json`).
    @Published var pullRequests = PullRequestsFile()
    /// Tickets whose worktrees hold work their pull request does not have yet.
    @Published var unpublishedKeys: Set<String> = []
    /// Tickets being published right now (`handzoff pr` is running).
    @Published var publishingKeys: Set<String> = []
    var syncingPullRequests = false
    /// The user's pull requests and the ones they review (`state/pr-list.json`).
    @Published var pullRequestList = PullRequestList()
    var syncingPullRequestList = false
    var lastPullRequestListSync = Date.distantPast
    /// Agent reviews of other people's pull requests (`state/reviews.json`).
    @Published var reviews = ReviewsFile()
    /// Reviews the user started whose agent is not running yet, by pull
    /// request ("owner/name#12"): the engine is still fetching. The value
    /// says the engine has returned, so the next poll settles it.
    @Published var pendingReviews: [String: Bool] = [:]
    /// Reviews whose findings are being posted to the forge right now.
    @Published var postingReviews: Set<String> = []
    /// Pull requests whose approval is on its way to the forge, by
    /// "owner/name#12".
    @Published var approvingPullRequests: Set<String> = []
    /// Settled tickets the app pulled back onto the board because their pull
    /// request needs the user. They return to the archive once it no longer does.
    var reactivatedKeys: Set<String> = []
    /// Ticket → pid of the test run whose verdict the user published over.
    /// Only that run's failure gives way to the pull request; a later test
    /// run reports its own outcome.
    var publishedTestRuns: [String: Int] = [:]
    /// Ticket → the pull request follow-up (`pr-fix`, `pr-review`) its latest
    /// prompt-mode run was, so Retry repeats that and not a typed prompt.
    var lastFollowUps: [String: String] = [:]
    @Published var lastError: String?
    /// True while at least one section is showing its last successful cache.
    @Published var isOffline = false
    @Published var scriptStatus: ScriptStatus?
    @Published var lastRefresh: Date?
    /// Real tickets captured before the autotest starts injecting synthetic
    /// ones, so normal rows stay on screen next to the Analysis row.
    var autotestOriginals: [Ticket] = []
    @Published var selectedModel: String = ""
    /// Most recently chosen models, newest first. Drives the picker's
    /// recently-used section.
    @Published private(set) var recentModels: [String] = []
    @Published var contextDir: String = ""
    @Published var workspaceRoot: String = ""
    /// App used to open worktrees, logs and generated files.
    @Published var editorApp: String = ""

    /// The engine's configuration: `config.env` plus the app's overrides.
    /// Reloaded whenever Settings saves.
    private(set) var config: Config
    @Published var availableModels: [String] = []
    /// `provider/id` → friendly name, from the OpenCode service when it runs.
    @Published var modelNames: [String: String] = [:]
    let defaults = UserDefaults.standard
    let notifier = Notifier.shared

    private var seenKeys: Set<String>
    private var retryWorkItem: DispatchWorkItem?
    private var newTicketGlowWorkItem: DispatchWorkItem?
    private var settleUndoWorkItem: DispatchWorkItem?
    private var searchGeneration = 0
    private var sectionCache: [UUID: CachedSection] = [:]
    private var retryDelay: TimeInterval = 30

    init() {
        config = Config.load()
        workspaceRoot = config.workspaceRoot
        contextDir = config.contextDir
        editorApp = defaults.string(forKey: "editorApp") ?? Self.defaultEditorApp
        let savedSettledKeys = defaults.stringArray(forKey: "settledKeys") ?? []
        var initialSettledTickets: [Ticket] = []
        if let data = defaults.data(forKey: "settledTickets"),
           let decoded = try? JSONDecoder().decode([Ticket].self, from: data) {
            initialSettledTickets = decoded
        }
        settledTickets = initialSettledTickets
        settledKeys = Set(savedSettledKeys).union(initialSettledTickets.map(\.key))
        unsettledOverrides = Set(defaults.stringArray(forKey: "unsettledOverrides") ?? [])
        if let raw = defaults.dictionary(forKey: "settledAt") as? [String: Double] {
            settledAt = raw.mapValues { Date(timeIntervalSince1970: $0) }
        }
        if let raw = defaults.dictionary(forKey: "snoozedUntil") as? [String: Double] {
            snoozedUntil = raw.mapValues { Date(timeIntervalSince1970: $0) }
        }
        if let raw = defaults.dictionary(forKey: "lastPrompts") as? [String: String] {
            lastPrompts = raw
        }
        promptTemplates = defaults.stringArray(forKey: "promptTemplates")
            ?? Self.defaultPromptTemplates
        settledStatuses = defaults.stringArray(forKey: "settledStatuses") ?? []
        newKeys = Set(defaults.stringArray(forKey: "newTickets") ?? [])
        if let data = defaults.data(forKey: "extraTickets"),
           let decoded = try? JSONDecoder().decode([Ticket].self, from: data) {
            extraTickets = decoded
        }
        hiddenKeys = Set(defaults.stringArray(forKey: "hiddenTickets") ?? [])
        seenKeys = Set(defaults.stringArray(forKey: "seenTickets") ?? [])
        reactivatedKeys = Set(defaults.stringArray(forKey: Self.reactivatedKey) ?? [])
        publishedTestRuns = defaults.dictionary(forKey: Self.publishedTestRunsKey) as? [String: Int] ?? [:]
        lastFollowUps = defaults.dictionary(forKey: Self.lastFollowUpsKey) as? [String: String] ?? [:]

        recentModels = defaults.stringArray(forKey: Self.recentModelsKey) ?? []

        selectedModel = defaults.string(forKey: "agentModel") ?? config.agentModel
        availableModels = config.agentModel.isEmpty ? [] : [config.agentModel]

        if let data = defaults.data(forKey: "sections"),
           let decoded = try? JSONDecoder().decode([TicketSection].self, from: data) {
            sections = decoded
        } else {
            sections = TicketSection.defaults
            defaults.set(try? JSONEncoder().encode(sections), forKey: "sections")
        }
        if let data = defaults.data(forKey: "sectionCache"),
           let decoded = try? JSONDecoder().decode([CachedSection].self, from: data) {
            let valid = Dictionary(sections.map { ($0.id, $0.jql) },
                                   uniquingKeysWith: { first, _ in first })
            sectionCache = Dictionary(decoded.filter { valid[$0.id] == $0.jql }
                .map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        let collapsibleIDs = Set(sections.filter(\.collapsible).map(\.id))
            .union([Self.snoozedSection.id])
        collapsedSections = Set((defaults.stringArray(forKey: "collapsedSections") ?? [])
            .compactMap(UUID.init(uuidString:)))
            .intersection(collapsibleIDs)
        // a fresh install starts with the Snoozed section folded away
        if defaults.object(forKey: "snoozedCollapsedInitialized") == nil {
            collapsedSections.insert(Self.snoozedSection.id)
            defaults.set(true, forKey: "snoozedCollapsedInitialized")
            persistCollapsedSections()
        }

        refreshLocal()
        refreshModels()
        refreshModelNames()
        Task { await refreshJira() }
        syncPullRequests()
        syncPullRequestList()
    }

    /// Applies the Settings sheet's engine values. Each one is stored as an
    /// override in the engine state — or cleared when it matches `config.env`
    /// — and the configuration is reloaded so the app and the engine agree.
    func saveEngineSettings(_ values: [EngineOverride: String]) {
        func store(_ setting: EngineOverride, _ value: String) {
            setting.write(value, base: config.fileValues[setting], stateDir: config.stateDir)
        }
        func path(_ setting: EngineOverride) -> String? {
            values[setting].map { Config.expand($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        let previousContextDefault = config.fileValues[.contextDir]
        if let root = path(.workspaceRoot), !root.isEmpty {
            store(.workspaceRoot, root)
            config = Config.load()
        }
        if let context = path(.contextDir), !context.isEmpty {
            // a context left at its default keeps following the workspace root
            store(.contextDir, context == previousContextDefault ? "" : context)
        }
        for (setting, value) in values where setting != .workspaceRoot && setting != .contextDir {
            store(setting, value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        config = Config.load()
        workspaceRoot = config.workspaceRoot
        contextDir = config.contextDir
        refreshLocal()
    }

    func saveEditorApp(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        editorApp = trimmed.isEmpty ? Self.defaultEditorApp : trimmed
        defaults.set(editorApp, forKey: "editorApp")
    }

    nonisolated static let defaultEditorApp = "Visual Studio Code"

    func saveSections() {
        defaults.set(try? JSONEncoder().encode(sections), forKey: "sections")
        let valid = Dictionary(sections.map { ($0.id, $0.jql) },
                               uniquingKeysWith: { first, _ in first })
        sectionCache = sectionCache.filter { id, cached in valid[id] == cached.jql }
        persistSectionCache()
        let collapsibleIDs = Set(sections.filter(\.collapsible).map(\.id))
            .union([Self.snoozedSection.id])
        collapsedSections = collapsedSections.intersection(collapsibleIDs)
        persistCollapsedSections()
    }

    func toggleSectionCollapsed(_ id: UUID) {
        if collapsedSections.contains(id) {
            collapsedSections.remove(id)
        } else {
            collapsedSections.insert(id)
        }
        persistCollapsedSections()
    }

    private func persistCollapsedSections() {
        defaults.set(collapsedSections.map(\.uuidString), forKey: "collapsedSections")
    }

    private func persistSectionCache() {
        defaults.set(try? JSONEncoder().encode(Array(sectionCache.values)),
                     forKey: "sectionCache")
    }

    /// Load the live model list from the `opencode models` command (background).
    nonisolated private func refreshModels() {
        Task.detached { [weak self] in
            guard let self else { return }
            let models = OpenCodeModels.load()
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard !models.isEmpty else { return }
                var list = models
                if !self.config.agentModel.isEmpty { list.append(self.config.agentModel) }
                self.availableModels = Array(NSOrderedSet(array: list)) as? [String] ?? list
                // if the saved / configured selection isn't in the new list, reset to default
                if !models.contains(self.selectedModel) {
                    self.selectedModel = self.config.agentModel
                }
                // drop recents that are no longer offered
                let offered = Set(self.availableModels)
                let pruned = self.recentModels.filter { offered.contains($0) }
                if pruned != self.recentModels {
                    self.recentModels = pruned
                    self.defaults.set(pruned, forKey: Self.recentModelsKey)
                }
            }
        }
    }

    /// Friendly model names from the OpenCode service. Fetched at launch and
    /// with every Jira refresh: the service may be down or still starting when
    /// the app launches (and changes port when it restarts), and a single
    /// launch-time fetch then left the picker showing bare ids until relaunch.
    nonisolated func refreshModelNames() {
        Task.detached { [weak self] in
            guard let service = ModelNames.service() else { return }
            let names = await ModelNames.fetch(from: service)
            // names are optional: keep the last good set if the service is down
            guard !names.isEmpty else { return }
            await MainActor.run { [weak self] in
                guard let self, names != self.modelNames else { return }
                self.modelNames = names
            }
        }
    }

    /// Writes a tracker account into the credentials file `config.env`
    /// names (`JIRA_CREDS_FILE`, mode 600), then reloads the config. The
    /// engine sources that file on every run and rewrites jarkdown's copy
    /// from it, so nothing else needs to change.
    func saveTrackerAccount(_ tracker: WorkTracker, _ account: TrackerAccount) throws {
        guard !config.credsFile.isEmpty else {
            throw NSError(domain: "handzoff", code: 0, userInfo: [NSLocalizedDescriptionKey:
                "config.env names no JIRA_CREDS_FILE"])
        }
        switch tracker {
        case .jira: try EnvFile.write(account.jiraAssignments, to: config.credsFile)
        }
        config = Config.load()
    }

    /// Set by the app shell: closes the panel and brings up the Settings
    /// window (`SettingsWindow`).
    var onOpenSettings: (() -> Void)?

    func openSettings() { onOpenSettings?() }

    func openConfigFile() {
        openPath(AppPaths.configFile)
    }

    func startTimers() {
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshLocal() }
        }
        Timer.scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshJira()
                self?.syncPullRequests()
                self?.syncPullRequestList()
            }
            self?.refreshModelNames()
        }
    }

    /// Local state: agent liveness + failures + needs-review detection + log
    /// tails. The probing runs off the main thread — git/file IO here used to
    /// stall layout long enough to crash AttributeGraph — on a snapshot of the
    /// configuration taken here.
    func refreshLocal() {
        guard !Self.liveDemo else { return }
        let config = self.config
        let contextDir = self.contextDir
        // the tickets whose worktrees are worth a look: the board, and
        // settled tickets whose pull request is still open
        let board = Set(visibleTickets.map(\.key))
            .union(settledKeys.filter { pullRequests.status(for: $0)?.isOpen == true })
        Task.detached { [weak self] in
            let newPullRequests = PullRequestsFile.load(from: config.stateDir)
            let newList = PullRequestList.load(from: config.stateDir)
            let newReviews = ReviewsFile.load(from: config.stateDir)
            let newUnpublished = Self.unpublishedKeys(in: newPullRequests, visible: board, config: config)
            let loaded = AgentsFile.load(from: config.stateDir)
            let reconciledEntries = loaded.entries.map { key, entry in
                guard entry.mode == "test",
                      let report = TicketArtifact.testReport.path(for: key, contextDir: contextDir, config: config),
                      let text = try? String(contentsOfFile: report, encoding: .utf8),
                      let verdict = TestVerdict.read(report: text),
                      verdict != entry.testResult else {
                    return (key, entry)
                }
                return (key, AgentEntry(pid: entry.pid, exit: entry.exit, files: entry.files,
                                        mode: entry.mode, paused: entry.paused, waiting: entry.waiting,
                                        testResult: verdict, errorPhase: entry.errorPhase,
                                        errorMessage: entry.errorMessage))
            }
            let fresh = AgentsFile(entries: Dictionary(uniqueKeysWithValues: reconciledEntries))
            var review = Set<String>()
            var tails: [String: String] = [:]
            // one `ps` call classifies all agents — must stay off the main thread
            let classified = AgentsFile.classify(entries: fresh.entries)
            let live = classified.live
            var failed = classified.failed
            func exists(_ artifact: TicketArtifact, _ key: String) -> Bool {
                artifact.path(for: key, contextDir: contextDir, config: config) != nil
            }
            var inconclusive = Set<String>()
            for (key, entry) in fresh.entries {
                if entry.testResult == "inconclusive" {
                    inconclusive.insert(key)
                    failed.remove(key)
                } else if entry.testResult == "pass" {
                    failed.remove(key)
                }
            }
            var paused = Set<String>()
            var waiting = Set<String>()
            for (key, entry) in fresh.entries {
                // a review's log is where its record says, not where a ticket's would be
                if ReviewKey.isReview(key) {
                    if live.contains(key), let worktree = newReviews.entries[key]?.worktree,
                       let tail = Self.readLogTail(at: worktree + "/.agent.log") {
                        tails[key] = tail
                    }
                    continue
                }
                if live.contains(key),
                   let tail = Self.readLogTail(config: config, key: key) {
                    tails[key] = tail
                }
                if failed.contains(key),
                   let tail = Self.readLogTail(config: config, key: key) { tails[key] = tail }
                if entry.exit == 0, entry.mode == "analyze",
                   !exists(.analysis, key) {
                    failed.insert(key)
                }
                if entry.exit == 0, entry.mode == "test", entry.testResult == nil,
                   !exists(.testReport, key) {
                    failed.insert(key)
                }
                if entry.exit == 0,
                   (entry.mode == "implement" || entry.mode == "prompt"),
                   (exists(.summary, key)
                    || config.worktrees(for: key).contains { Git.hasTrackedChanges(at: $0.path) }) {
                    review.insert(key)
                }
                // paused = deliberately stopped (kill-based pause means the
                // process is NOT alive) — show as paused until resumed
                if entry.exit == nil, entry.paused ?? false {
                    paused.insert(key)
                }
                // agent asked a question and stopped — the question file is
                // authoritative. Checked LAST so it wins over failure and pause:
                // the agent may have exited non-zero because it stopped before
                // writing its phase artifact.
                if entry.waiting ?? false, exists(.question, key) {
                    waiting.insert(key)
                    failed.remove(key)
                    paused.remove(key)
                }
            }
            let newReview = review
            let newTails = tails
            let newLive = live
            let newFailed = failed
            let newInconclusive = inconclusive
            let newPaused = paused
            let newWaiting = waiting
            let newScriptStatus = Self.loadScriptStatus(config: config)
            let newMedia = MediaScanner.scan(contextDir: contextDir)
            await MainActor.run { [weak self] in
                guard let self else { return }
                // The launch command updates agents.json asynchronously. Clear
                // the optimistic click state as soon as the real entry appears;
                // until then it keeps the row responsive instead of waiting for
                // the next ten-second poll.
                var reconciledPending = self.pendingActions
                for (key, mode) in self.pendingActions {
                    if let entry = fresh.entries[key], entry.exit == nil, entry.mode == mode {
                        reconciledPending.removeValue(forKey: key)
                    }
                }
                // announce agent completions that happened since the last poll
                for (key, entry) in fresh.entries {
                    guard let exit = entry.exit,
                          let previous = self.agentStates.entries[key],
                          previous.exit == nil, exit == 0 else { continue }
                    if ReviewKey.isReview(key) {
                        if !Self.usesMadeUpData { self.announceReview(key: key, newReviews.entries[key]) }
                        continue
                    }
                    self.notifier.postFinished(key: key, files: entry.files ?? 0, exit: exit)
                }
                let visible = Set(self.tickets.map(\.key))
                let failedVisible = newFailed.intersection(visible)
                let pausedVisible = newPaused.intersection(visible)
                let waitingVisible = newWaiting.intersection(visible)
                let inconclusiveVisible = newInconclusive.intersection(visible)
                if fresh != self.agentStates || newReview != self.needsReviewKeys
                    || newTails != self.logTails || newLive != self.activeAgents
                    || failedVisible != self.failedAgents || pausedVisible != self.pausedAgents
                    || waitingVisible != self.waitingAgents
                    || inconclusiveVisible != self.inconclusiveAgents
                    || newScriptStatus != self.scriptStatus || newMedia != self.mediaAttachments
                    || reconciledPending != self.pendingActions
                    || newPullRequests != self.pullRequests || newUnpublished != self.unpublishedKeys {
                    self.pullRequests = newPullRequests
                    self.unpublishedKeys = newUnpublished
                    self.agentStates = fresh
                    self.needsReviewKeys = newReview
                    self.logTails = newTails
                    self.activeAgents = newLive
                    self.failedAgents = failedVisible
                    self.inconclusiveAgents = inconclusiveVisible
                    self.pausedAgents = pausedVisible
                    self.waitingAgents = waitingVisible
                    self.scriptStatus = newScriptStatus
                    self.mediaAttachments = newMedia
                    self.pendingActions = reconciledPending
                }
                if newList != self.pullRequestList, !Self.usesMadeUpData {
                    self.pullRequestList = newList
                    self.announceReviewRequests()
                    self.announceOwnFeedback()
                }
                if !Self.usesMadeUpData {
                    if newReviews != self.reviews { self.reviews = newReviews }
                    self.settlePendingReviews(live: newLive)
                }
                // every poll, not only on a change: tickets reach the board
                // after the first snapshot of the pull requests does
                if !self.pullRequests.entries.isEmpty {
                    self.reviewPullRequests(checked: board)
                }
            }
        }
    }

    @Published var mediaAttachments: [String: MediaInfo] = [:]
    @Published var logTails: [String: String] = [:]
    @Published var activeAgents: Set<String> = []
    @Published var failedAgents: Set<String> = []
    @Published var inconclusiveAgents: Set<String> = []
    @Published var pausedAgents: Set<String> = []
    @Published var waitingAgents: Set<String> = []
    /// Actions clicked locally whose asynchronous launch has not appeared in
    /// agents.json yet. This bridges the launch-to-poll gap for row feedback.
    @Published private(set) var pendingActions: [String: String] = [:]

    /// Reads the script's last-run outcome (written on every `handzoff` exit).
    nonisolated static func loadScriptStatus(config: Config) -> ScriptStatus? {
        guard let data = FileManager.default.contents(atPath: config.stateDir + "/script-status.json"),
              let status = try? JSONDecoder().decode(ScriptStatus.self, from: data) else {
            return nil
        }
        return status
    }

    /// Last meaningful line of the agent log — live progress for working rows.
    nonisolated static func readLogTail(config: Config, key: String) -> String? {
        guard let repo = config.repos(for: key).first else { return nil }
        return readLogTail(at: Config.worktree(in: repo, for: key) + "/.agent.log")
    }

    nonisolated static func readLogTail(at path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: UInt64(max(0, Int(size) - 512)))
        let raw = String(data: handle.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let clean = raw.replacingOccurrences(
            of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
        return clean
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last(where: { !$0.isEmpty })
    }

    nonisolated private static func localWorkJQL(for keys: [String]) -> String? {
        let valid = keys.filter {
            $0.range(of: #"^[A-Za-z][A-Za-z0-9_]*-\d+$"#,
                     options: .regularExpression) != nil
        }
        guard !valid.isEmpty else { return nil }
        return "key in (\(valid.joined(separator: ",")))"
    }


    func refreshJira() async {
        guard !Self.liveDemo else { return }
        guard config.isValid else {
            lastError = "Invalid config — run handzoff check"
            isOffline = false
            return
        }
        guard !sections.isEmpty else {
            sectionResults = []
            tickets = []
            lastError = nil
            isOffline = false
            return
        }
        var results: [SectionResult] = []
        results.reserveCapacity(sections.count)
        var firstError: String?
        var failures = 0
        var failuresWithoutCache = 0
        var usedCache = false
        var cacheChanged = false
        let now = Date()
        for section in sections {
            let jql = section.jql.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !jql.isEmpty else {
                failures += 1
                failuresWithoutCache += 1
                if firstError == nil { firstError = "\(section.name): empty query" }
                results.append(SectionResult(section: section, tickets: [], error: "Empty query"))
                continue
            }
            do {
                let fresh = try await JiraService.fetchTickets(config: config, jql: jql)
                results.append(SectionResult(section: section, tickets: fresh, error: nil))
                sectionCache[section.id] = CachedSection(id: section.id, jql: section.jql,
                                                         tickets: fresh, savedAt: now)
                cacheChanged = true
            } catch {
                failures += 1
                if firstError == nil { firstError = "\(section.name): \(error.localizedDescription)" }
                if let cached = sectionCache[section.id], cached.jql == section.jql {
                    usedCache = true
                    results.append(SectionResult(section: section, tickets: cached.tickets,
                                                 error: nil, cachedAt: cached.savedAt))
                } else {
                    failuresWithoutCache += 1
                    results.append(SectionResult(section: section, tickets: [],
                                                 error: error.localizedDescription))
                }
            }
        }
        var localWorkFailed = false
        var configuredSeen = Set<String>()
        let configuredTickets = results.flatMap(\.tickets)
            .filter { configuredSeen.insert($0.key).inserted }
        let configuredKeys = Set(configuredTickets.map(\.key))
        let extraKeys = Set(extraTickets.map(\.key))
        // Read the live file rather than `agentStates`: the first refresh can
        // start before the detached local poll has published its snapshot.
        let localAgents = AgentsFile.load(from: config.stateDir)
        let localKeys = localAgents.entries.compactMap { key, entry -> String? in
            // a review runs under a key Jira has never heard of
            guard !ReviewKey.isReview(key) else { return nil }
            guard !settledKeys.contains(key), !hiddenKeys.contains(key),
                  !configuredKeys.contains(key), !extraKeys.contains(key) else { return nil }
            let needsAttention = (entry.waiting ?? false)
                || (entry.paused ?? false)
                || (entry.errorPhase != nil)
                || (entry.exit == nil)
                || ((entry.exit ?? 0) != 0)
                || path(.question, key) != nil
            return needsAttention ? key : nil
        }.sorted()
        if let jql = Self.localWorkJQL(for: localKeys) {
            do {
                let local = try await JiraService.fetchTickets(config: config, jql: jql)
                if !local.isEmpty {
                    results.insert(SectionResult(section: Self.localWorkSection,
                                                 tickets: local, error: nil), at: 0)
                }
            } catch {
                localWorkFailed = true
                results.insert(SectionResult(section: Self.localWorkSection,
                                             tickets: [], error: error.localizedDescription), at: 0)
            }
        }
        // Jira Done — and any status configured as settling — settles the
        // ticket locally unless the user explicitly unsettled it. Settled rows
        // stay in the archive, not the active board.
        var jiraDoneTickets: [Ticket] = []
        for result in results {
            for ticket in result.tickets
                where ticket.settlesBoard(extraStatuses: settledStatuses)
                && !unsettledOverrides.contains(ticket.key) {
                jiraDoneTickets.append(ticket)
            }
        }
        if !jiraDoneTickets.isEmpty {
            let newlySettled = jiraDoneTickets.map(\.key).filter { !settledKeys.contains($0) }
            settledKeys.formUnion(jiraDoneTickets.map(\.key))
            for key in newlySettled { settledAt[key] = Date() }
            for ticket in jiraDoneTickets {
                settledTickets.removeAll { $0.key == ticket.key }
                settledTickets.append(ticket)
            }
            persistSettled()
        }
        // Fill archive details for settled rows that a section still fetched.
        var detailsChanged = false
        for result in results {
            for ticket in result.tickets where settledKeys.contains(ticket.key) {
                if !settledTickets.contains(where: { $0.key == ticket.key }) {
                    settledTickets.append(ticket)
                    detailsChanged = true
                }
            }
        }
        let missingSettled = settledKeys.subtracting(Set(settledTickets.map(\.key)))
        if let jql = Self.localWorkJQL(for: missingSettled.sorted()) {
            if let fetched = try? await JiraService.fetchTickets(config: config, jql: jql) {
                settledTickets.append(contentsOf: fetched)
                detailsChanged = true
            }
        }
        if detailsChanged { persistSettled() }
        // Settled tickets never render in active sections.
        results = results.map { result in
            var copy = result
            copy.tickets = result.tickets.filter { !settledKeys.contains($0.key) }
            return copy
        }
        results.removeAll {
            $0.section.id == Self.localWorkSection.id
                && $0.tickets.isEmpty && $0.error == nil
        }
        let valid = Dictionary(sections.map { ($0.id, $0.jql) },
                               uniquingKeysWith: { first, _ in first })
        if sectionCache.contains(where: { entry in valid[entry.key] != entry.value.jql }) {
            sectionCache = sectionCache.filter { entry in valid[entry.key] == entry.value.jql }
            cacheChanged = true
        }
        if cacheChanged { persistSectionCache() }
        sectionResults = results
        var seen = Set<String>()
        let union = results.flatMap(\.tickets).filter { seen.insert($0.key).inserted }
        if union != tickets { tickets = union }
        let fetchedKeys = Set(union.map(\.key))
        if extraTickets.contains(where: { fetchedKeys.contains($0.key) }) {
            extraTickets.removeAll { fetchedKeys.contains($0.key) }
            persistExtraTickets()
        }
        isOffline = usedCache
        if failures == 0 && !localWorkFailed {
            lastError = nil
            retryDelay = 30
            retryWorkItem?.cancel()
            absorbSeen(configuredTickets.filter { !settledKeys.contains($0.key) })
        } else {
            lastError = failuresWithoutCache > 0 ? firstError : nil
            scheduleRetry()
        }
        lastRefresh = Date()
    }

    func searchJira(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearSearch()
            return
        }
        guard config.isValid else {
            searchGeneration += 1
            searchResults = []
            isSearching = false
            searchError = "Invalid config — run handzoff check"
            return
        }
        searchGeneration += 1
        let generation = searchGeneration
        isSearching = true
        searchError = nil
        defer {
            if generation == searchGeneration { isSearching = false }
        }
        do {
            let results = try await JiraService.searchTickets(config: config, query: trimmed)
            guard generation == searchGeneration else { return }
            searchResults = results
        } catch {
            guard generation == searchGeneration else { return }
            searchResults = []
            searchError = error.localizedDescription
        }
    }

    func clearSearch() {
        searchGeneration += 1
        searchResults = []
        searchError = nil
        isSearching = false
    }

    func addTicket(_ ticket: Ticket) {
        guard !isLocal(ticket.key) else { return }
        extraTickets.append(ticket)
        persistExtraTickets()
    }

    func isLocal(_ key: String) -> Bool {
        tickets.contains { $0.key == key }
            || extraTickets.contains { $0.key == key }
            || settledKeys.contains(key)
    }

    private func persistExtraTickets() {
        defaults.set(try? JSONEncoder().encode(extraTickets), forKey: "extraTickets")
    }

    func persistSettled() {
        defaults.set(Array(settledKeys).sorted(), forKey: "settledKeys")
        defaults.set(try? JSONEncoder().encode(settledTickets), forKey: "settledTickets")
        defaults.set(settledAt.mapValues(\.timeIntervalSince1970), forKey: "settledAt")
        defaults.set(Array(unsettledOverrides).sorted(), forKey: "unsettledOverrides")
    }

    func isSnoozed(_ key: String) -> Bool {
        guard let until = snoozedUntil[key] else { return false }
        return until > Date()
    }

    func settledAge(for key: String) -> String? {
        guard settledKeys.contains(key) else { return nil }
        guard let date = settledAt[key] else { return "Settled earlier" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return "Settled \(formatter.localizedString(for: date, relativeTo: Date()))"
    }

    func snooze(_ ticket: Ticket, hours: Double) {
        snoozedUntil[ticket.key] = Date().addingTimeInterval(hours * 3600)
        persistSnoozed()
    }

    func unsnooze(_ key: String) {
        snoozedUntil.removeValue(forKey: key)
        persistSnoozed()
    }

    private func persistSnoozed() {
        defaults.set(snoozedUntil.mapValues(\.timeIntervalSince1970), forKey: "snoozedUntil")
    }

    private func persistLastPrompts() {
        defaults.set(lastPrompts, forKey: "lastPrompts")
    }

    func savePromptTemplates() {
        defaults.set(promptTemplates.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }, forKey: "promptTemplates")
    }

    func saveSettledStatuses() {
        defaults.set(settledStatuses.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }, forKey: "settledStatuses")
    }

    /// Auto-retry with backoff when a fetch fails (connectivity blips etc.).
    private func scheduleRetry() {
        retryWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in await self?.refreshJira() }
        }
        retryWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay, execute: item)
        retryDelay = min(retryDelay * 2, 300) // 30s → 5min cap
    }

    /// Tracks which tickets have been seen; announces genuinely new ones.
    private func absorbSeen(_ fetched: [Ticket]) {
        let keys = Set(fetched.map(\.key))
        defer {
            defaults.set(Array(keys).sorted(), forKey: "seenTickets")
            seenKeys = keys.union(seenKeys.intersection(settledKeys))
        }
        if seenKeys.isEmpty { // first run: baseline, no fanfare
            return
        }
        let arrivals = fetched.filter { !seenKeys.contains($0.key) }
        guard !arrivals.isEmpty else { return }
        newKeys.formUnion(arrivals.map(\.key))
        persistNew()
        for ticket in arrivals { notifier.postNewTicket(ticket) }
        flashNewTicketGlow()
    }

    private func flashNewTicketGlow() {
        newTicketGlowWorkItem?.cancel()
        newTicketGlow = true
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.newTicketGlow = false }
        }
        newTicketGlowWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: item)
    }

    var visibleTickets: [Ticket] {
        var seen = Set<String>()
        return (tickets + extraTickets).filter { ticket in
            guard !seen.contains(ticket.key) else { return false }
            seen.insert(ticket.key)
            return !settledKeys.contains(ticket.key)
                && !hiddenKeys.contains(ticket.key)
                && !isSnoozed(ticket.key)
        }
    }

    /// Manually added tickets that no section already fetched.
    var manualSectionTickets: [Ticket] {
        let sectionKeys = Set(tickets.map(\.key))
        var seen = Set<String>()
        return extraTickets.filter { ticket in
            guard !sectionKeys.contains(ticket.key),
                  !settledKeys.contains(ticket.key),
                  !hiddenKeys.contains(ticket.key),
                  !isSnoozed(ticket.key) else { return false }
            return seen.insert(ticket.key).inserted
        }
    }

    var snoozedTickets: [Ticket] {
        var seen = Set<String>()
        return (tickets + extraTickets).filter { ticket in
            isSnoozed(ticket.key)
                && !settledKeys.contains(ticket.key)
                && !hiddenKeys.contains(ticket.key)
                && seen.insert(ticket.key).inserted
        }
    }

    var settledArchiveTickets: [Ticket] {
        let known = Set(settledTickets.map(\.key))
        let placeholders = settledKeys.subtracting(known).sorted().map {
            Ticket(key: $0, summary: "Settled ticket", status: "")
        }
        var seen = Set<String>()
        return (settledTickets + placeholders).filter { seen.insert($0.key).inserted }
    }

    var settledArchiveCount: Int {
        settledArchiveTickets.filter { !hiddenKeys.contains($0.key) }.count
    }
    var inboxTickets: [Ticket] {
        visibleTickets.filter { state(for: $0).needsYou }
    }
    var inboxCount: Int { inboxTickets.count }

    var workingCount: Int {
        visibleTickets.count { activeAgents.contains($0.key) || pendingActions[$0.key] != nil }
    }
    var menuCount: Int { visibleTickets.count }

    /// Full workflow state — the single source of truth for row rendering.
    func state(for ticket: Ticket) -> TicketState {
        let key = ticket.key
        if settledKeys.contains(key) { return .settled }
        if let mode = pendingActions[key] {
            switch mode {
            case "analyze": return .analyzing
            case "test": return .testing
            default: return .implementing
            }
        }
        // Publishing over a test verdict means it was read and accepted, so
        // the pull request outranks that run's outcome. A later test run, or
        // a run that broke for any other reason, still shows as it ended.
        let published = pullRequestState(key)
        let accepted = published != nil && isPublishedTestRun(key)
        if failedAgents.contains(key), !accepted { return .failed }
        if inconclusiveAgents.contains(key), !accepted { return .inconclusive }
        if waitingAgents.contains(key) { return .needsInput }
        if pausedAgents.contains(key) { return .paused }
        if activeAgents.contains(key) {
            let mode = agentStates.entries[key]?.mode ?? "implement"
            switch mode {
            case "analyze": return .analyzing
            case "test": return .testing
            default: return .implementing
            }
        }
        if let published { return published }
        // a successful test run is its own terminal-ish state, distinct from
        // the manual "done" checkbox and from "needs review"
        if agentStates.entries[key]?.testResult == "pass" { return .tested }
        if needsReviewKeys.contains(key) { return .needsReview }
        if path(.analysis, key) != nil { return .analyzed }
        if newKeys.contains(key) { return .new }
        return .idle
    }

    /// Where one of the ticket's generated files is, if it exists: the
    /// central context copy first, then any worktree copy.
    func path(_ artifact: TicketArtifact, _ key: String) -> String? {
        artifact.path(for: key, contextDir: contextDir, config: config)
    }

    func errorPhase(for key: String) -> ErrorPhase? {
        agentStates.entries[key]?.errorPhase
    }

    func errorMessage(for key: String) -> String? {
        agentStates.entries[key]?.errorMessage
    }

    /// Re-runs whichever phase failed. Falls back to implement for legacy entries.
    func retryFailingPhase(_ ticket: Ticket) {
        if agentStates.entries[ticket.key]?.mode == "prompt", let followUp = lastFollowUps[ticket.key] {
            beginAction("prompt", for: ticket.key, arguments: [followUp, ticket.key])
            return
        }
        if agentStates.entries[ticket.key]?.mode == "prompt",
           let prompt = lastPrompts[ticket.key], !prompt.isEmpty {
            startPrompt(ticket, prompt: prompt)
            return
        }
        switch errorPhase(for: ticket.key) {
        case .analysis: startAnalyze(ticket)
        case .testing: startTest(ticket)
        default: startImplement(ticket)
        }
    }

    /// Board order inside a group: call-to-action states first, then the
    /// pipeline from finished work back to untouched work. Tie-break is the
    /// ticket key so the list never reorders without a state change.
    func sortedByUrgency(_ tickets: [Ticket]) -> [Ticket] {
        var ranked: [(ticket: Ticket, rank: Int)] = []
        ranked.reserveCapacity(tickets.count)
        for ticket in tickets {
            ranked.append((ticket, state(for: ticket).displayRank))
        }
        ranked.sort {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            // natural order: ABC-999 before ABC-1000, TST-2 before TST-10
            return $0.ticket.key.localizedStandardCompare($1.ticket.key) == .orderedAscending
        }
        var result: [Ticket] = []
        result.reserveCapacity(ranked.count)
        for entry in ranked { result.append(entry.ticket) }
        return result
    }

    /// Archive order: most recently settled first. Tickets settled before
    /// the app recorded a date go last, newest key first.
    func sortedBySettled(_ tickets: [Ticket]) -> [Ticket] {
        tickets.sorted {
            switch (settledAt[$0.key], settledAt[$1.key]) {
            case let (a?, b?) where a != b: return a > b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.key.localizedStandardCompare($1.key) == .orderedDescending
            }
        }
    }

    func selectModel(_ model: String) {
        recordRecentModel(model)
        guard model != selectedModel else { return }
        selectedModel = model
        defaults.set(model, forKey: "agentModel")
        persistAgentModel(model)
    }

    /// Moves `model` to the front of the recently-used list (capped). Records
    /// even a re-selection so the current model always leads the list.
    func recordRecentModel(_ model: String) {
        guard !model.isEmpty else { return }
        var list = recentModels
        list.removeAll { $0 == model }
        list.insert(model, at: 0)
        list = Array(list.prefix(Self.recentModelLimit))
        guard list != recentModels else { return }
        recentModels = list
        defaults.set(list, forKey: Self.recentModelsKey)
    }

    private static let recentModelsKey = "recentModels"
    private static let recentModelLimit = 5

    /// Writes AGENT_MODEL=<model> into the credentials .env (upsert, preserving
    /// other lines). The handzoff script sources this file and uses its
    /// AGENT_MODEL as authoritative.
    private func persistAgentModel(_ model: String) {
        let path = config.credsFile
        guard !path.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        var lines: [String] = []
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            lines = text.split(separator: "\n", omittingEmptySubsequences: false)
                .map(String.init)
        }
        let key = "AGENT_MODEL="
        var found = false
        lines = lines.map { line in
            if line.hasPrefix(key) { found = true; return key + model }
            return line
        }
        if !found {
            if let last = lines.last, !last.isEmpty { lines.append("") }
            lines.append(key + model)
        }
        var out = lines.joined(separator: "\n")
        if !out.hasSuffix("\n") { out += "\n" }
        try? out.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Pipeline position for the row meter; interrupted runs report the
    /// stage they stopped in rather than a fixed position.
    func progress(for ticket: Ticket) -> CGFloat {
        let entry = agentStates.entries[ticket.key]
        let state = state(for: ticket)
        // a published ticket whose tests passed has the whole pipeline behind it
        if entry?.testResult == "pass", state == .inReview || state == .prFeedback || state == .prFailing {
            return 1
        }
        return TicketState.progress(for: state,
                                    mode: entry?.mode,
                                    phase: entry?.errorPhase)
    }

    func pauseAgent(_ ticket: Ticket) { runScript(["pause", ticket.key]) }
    func resumeAgent(_ ticket: Ticket) { runScript(["resume", ticket.key]) }

    /// Summary text (central copy or worktree) + per-repo changed files.
    func implementationSummary(_ ticket: Ticket) -> (text: String, repos: [(name: String, files: [String])])? {
        let text = TicketArtifact.summary
            .candidates(for: ticket.key, contextDir: contextDir, config: config)
            .lazy.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }
            .first { !$0.isEmpty } ?? ""
        var repos: [(name: String, files: [String])] = []
        for worktree in config.worktrees(for: ticket.key) {
            let files = Git.changedFiles(at: worktree.path)
            if !files.isEmpty { repos.append((URL(fileURLWithPath: worktree.repo).lastPathComponent, files)) }
        }
        if text.isEmpty && repos.isEmpty { return nil }
        return (text, repos)
    }

    func toggleSettled(_ ticket: Ticket) {
        let key = ticket.key
        if settledKeys.contains(key) {
            settledKeys.remove(key)
            settledTickets.removeAll { $0.key == key }
            settledAt.removeValue(forKey: key)
            unsettledOverrides.insert(key)
            snoozedUntil.removeValue(forKey: key)
            persistSnoozed()
            settleUndo = nil
            settleUndoWorkItem?.cancel()
            // Keep an unsettled Jira-Done ticket visible even when no section
            // query returns Done items.
            if !tickets.contains(where: { $0.key == key }),
               !extraTickets.contains(where: { $0.key == key }) {
                extraTickets.append(ticket)
                persistExtraTickets()
            }
        } else {
            settledKeys.insert(key)
            unsettledOverrides.remove(key)
            extraTickets.removeAll { $0.key == key }
            persistExtraTickets()
            settledTickets.removeAll { $0.key == key }
            settledTickets.append(ticket)
            settledAt[key] = Date()
            snoozedUntil.removeValue(forKey: key)
            persistSnoozed()
            newKeys.remove(key)
            persistNew()
            flashSettleUndo(ticket)
        }
        persistSettled()
    }

    func undoSettle() {
        guard let undo = settleUndo else { return }
        settleUndo = nil
        settleUndoWorkItem?.cancel()
        if settledKeys.contains(undo.ticket.key) {
            toggleSettled(undo.ticket)
        }
    }

    private func flashSettleUndo(_ ticket: Ticket) {
        settleUndoWorkItem?.cancel()
        settleUndo = SettleUndo(ticket: ticket)
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.settleUndo = nil }
        }
        settleUndoWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: item)
    }

    /// Removes the ticket's worktrees across all mapped repos (branches kept).
    func deleteWorktrees(_ ticket: Ticket) {
        runScript(["rm-worktrees", ticket.key])
    }

    /// Deletes the row entirely: removes worktrees, agent state, and hides the
    /// ticket from the list so it never reappears (Jira ticket itself untouched).
    func deleteRow(_ ticket: Ticket) {
        hiddenKeys.insert(ticket.key)
        defaults.set(Array(hiddenKeys).sorted(), forKey: "hiddenTickets")
        settledKeys.remove(ticket.key)
        settledTickets.removeAll { $0.key == ticket.key }
        settledAt.removeValue(forKey: ticket.key)
        unsettledOverrides.remove(ticket.key)
        persistSettled()
        snoozedUntil.removeValue(forKey: ticket.key)
        persistSnoozed()
        lastPrompts.removeValue(forKey: ticket.key)
        persistLastPrompts()
        rememberFollowUp(nil, for: ticket.key)
        newKeys.remove(ticket.key)
        persistNew()
        runScript(["rm-worktrees", ticket.key])
    }

    func startAnalyze(_ ticket: Ticket) {
        newKeys.remove(ticket.key)
        persistNew()
        // analysis already exists → the button shows it instead of re-running.
        // Check the file, not the derived state — needsReview would mask it.
        if let path = path(.analysis, ticket.key) {
            openPath(path)
            return
        }
        guard state(for: ticket) != .analyzing else { return }
        activateForWork(ticket)
        beginAction("analyze", for: ticket.key, arguments: ["analyze", ticket.key])
    }

    func startAnalyzeByKey(_ key: String) {
        if let ticket = tickets.first(where: { $0.key == key })
            ?? settledTickets.first(where: { $0.key == key })
            ?? extraTickets.first(where: { $0.key == key }) {
            startAnalyze(ticket)
        } else {
            beginAction("analyze", for: key, arguments: ["analyze", key])
        }
    }

    /// Jira issue type, cached by `handzoff fetch` as `<KEY>.type`.
    func ticketType(_ key: String) -> String? {
        let path = contextDir + "/\(key).type"
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Analysis workitems produce an implementation brief, not code, so they
    /// offer no implement or test action.
    func isAnalysisTicket(_ key: String) -> Bool {
        TicketKind.isAnalysis(ticketType(key))
    }

    func startImplement(_ ticket: Ticket) {
        guard !isAnalysisTicket(ticket.key) else { return }
        activateForWork(ticket)
        beginAction("implement", for: ticket.key, arguments: ["implement", ticket.key])
    }

    func startTest(_ ticket: Ticket) {
        guard !isAnalysisTicket(ticket.key) else { return }
        activateForWork(ticket)
        beginAction("test", for: ticket.key, arguments: ["test", ticket.key])
    }

    /// Starts a fresh agent session in the ticket worktree with the user's
    /// prompt, instead of one of the canned phase prompts.
    func startPrompt(_ ticket: Ticket, prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        activateForWork(ticket)
        lastPrompts[ticket.key] = trimmed
        persistLastPrompts()
        rememberFollowUp(nil, for: ticket.key)
        newKeys.remove(ticket.key)
        persistNew()
        beginAction("prompt", for: ticket.key,
                    arguments: ["prompt", ticket.key, trimmed])
    }

    /// "Show" action on a finish notification → open the worktree.
    func finishByKey(_ key: String) {
        if let ticket = tickets.first(where: { $0.key == key }) {
            openWorktree(ticket)
        } else if let repo = config.repo(for: key) {
            openPath(Config.worktree(in: repo, for: key))
        }
    }

    /// Starting work on a settled ticket pulls it back onto the active board.
    private func activateForWork(_ ticket: Ticket) {
        if settledKeys.contains(ticket.key) {
            toggleSettled(ticket)
        }
    }

    func beginAction(_ mode: String, for key: String, arguments: [String]) {
        guard !Self.liveDemo else { return }
        // the engine refuses too: an agent changing files now would land
        // unreviewed in the commit being pushed
        guard !publishingKeys.contains(key) else {
            lastError = "\(key) is being published — start the agent once that is done"
            return
        }
        pendingActions[key] = mode
        runScript(arguments, clearPendingOnFailure: key)
    }

    nonisolated func runScript(_ arguments: [String], clearPendingOnFailure key: String? = nil) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: AppPaths.script)
        process.arguments = arguments
        guard (try? process.run()) != nil else {
            if let key {
                DispatchQueue.main.async { [weak self] in self?.pendingActions.removeValue(forKey: key) }
            }
            return
        }
        guard let key else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            process.waitUntilExit()
            guard process.terminationStatus != 0 else { return }
            DispatchQueue.main.async {
                self?.pendingActions.removeValue(forKey: key)
            }
        }
    }

    /// Runs the script to completion and returns its trimmed stdout (empty when
    /// it fails), for the few commands whose output we need synchronously.
    nonisolated func scriptOutput(_ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: AppPaths.script)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return "" }
        return String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func persistNew() {
        defaults.set(Array(newKeys).sorted(), forKey: "newTickets")
    }
}
