import Foundation
import SwiftUI
import HandzoffCore

/// What the Settings window edits, as one value: comparing it with the
/// values it was loaded from tells whether anything is unsaved.
struct SettingsDraft: Equatable {
    var workspaceRoot = ""
    var contextDir = ""
    var editorApp = ""
    var maxParallel = "3"
    var pollInterval = "300"
    var sections: [TicketSection] = []
    var promptTemplates: [String] = []
    var settledStatuses = ""
    var repoMap = ""
    var agentPrompt = ""
    var analyzePrompt = ""
    var testPrompt = ""
    /// The engine settings the app passes through without using them itself
    /// (`SettingsDraft.passThrough`): pull requests, reviews, test stack,
    /// sandbox, base branch. Flags are stored as "1" / "0".
    var engine: [EngineOverride: String] = [:]
    var jira = TrackerAccount()

    static let passThrough: [EngineOverride] = [
        .baseBranch, .sandboxWriteDirs, .agentReadDirs,
        .testStackUp, .testStackDown, .testStackPortFirst, .testStackPortLast,
        .prTitle, .prText, .prTextSkill, .prDraft, .prJiraLink, .prJiraStatus, .prCleanupMerged,
        .prFixPrompt, .prReviewPrompt, .prListFilter, .reviewPrompt, .reviewAnyAuthor,
    ]

    @MainActor
    init(store: Store) {
        workspaceRoot = store.workspaceRoot
        contextDir = store.contextDir
        editorApp = store.editorApp
        maxParallel = store.config.maxParallel
        pollInterval = store.config.pollInterval
        sections = store.sections
        promptTemplates = store.promptTemplates
        settledStatuses = store.settledStatuses.joined(separator: ", ")
        repoMap = RepoMap.format(store.config.repoMap)
        agentPrompt = store.config.agentPrompt
        analyzePrompt = store.config.analyzePrompt
        testPrompt = store.config.testPrompt
        for setting in Self.passThrough { engine[setting] = store.config.engine[setting] ?? "" }
        jira = TrackerAccount(jiraFrom: store.config)
    }
}

/// Holds the Settings window's draft, so the window can ask about unsaved
/// changes before it closes. Panel opacity, the global shortcut, the model
/// and notification switches are not part of it: they apply right away.
@MainActor
final class SettingsModel: ObservableObject {
    @Published var draft: SettingsDraft
    @Published private(set) var saved: SettingsDraft
    /// The pane the sidebar has selected.
    @Published var pane: SettingsPane? = .general
    /// Results of "Test query", by section.
    @Published var sectionTests: [UUID: String] = [:]
    /// Result of the Accounts pane's connection check.
    @Published var connectionTest: String?
    /// Why the last save could not write everything, shown in Accounts.
    @Published var saveError: String?
    let store: Store

    init(store: Store) {
        self.store = store
        let loaded = SettingsDraft(store: store)
        draft = loaded
        saved = loaded
    }

    var isDirty: Bool { draft != saved }

    /// Whether the fields shown in one pane differ from what is saved.
    func isDirty(_ pane: SettingsPane) -> Bool {
        let d = draft, s = saved
        let engine = SettingsDraft.passThrough.contains { setting in
            Self.pane(of: setting) == pane && d.engine[setting] != s.engine[setting]
        }
        switch pane {
        case .general:
            return d.workspaceRoot != s.workspaceRoot || d.contextDir != s.contextDir
                || d.editorApp != s.editorApp
        case .accounts:
            return d.jira != s.jira
        case .board:
            return d.settledStatuses != s.settledStatuses || d.sections != s.sections
        case .repositories:
            return d.repoMap != s.repoMap || engine
        case .agents:
            return d.maxParallel != s.maxParallel || d.pollInterval != s.pollInterval
                || d.agentPrompt != s.agentPrompt || d.analyzePrompt != s.analyzePrompt
                || d.promptTemplates != s.promptTemplates || engine
        case .testing:
            return d.testPrompt != s.testPrompt || engine
        case .pullRequests:
            return engine
        case .notifications, .keyboard:
            return false
        }
    }

    /// The pane that shows a pass-through engine setting.
    static func pane(of setting: EngineOverride) -> SettingsPane {
        switch setting {
        case .baseBranch: .repositories
        case .sandboxWriteDirs, .agentReadDirs: .agents
        case .testStackUp, .testStackDown, .testStackPortFirst, .testStackPortLast: .testing
        default: .pullRequests
        }
    }

    /// A text field bound to a pass-through engine setting.
    func text(_ setting: EngineOverride) -> Binding<String> {
        Binding(get: { self.draft.engine[setting] ?? "" },
                set: { self.draft.engine[setting] = $0 })
    }

    /// A switch bound to a "1" / "0" engine setting.
    func flag(_ setting: EngineOverride) -> Binding<Bool> {
        Binding(get: { self.draft.engine[setting] != "0" },
                set: { self.draft.engine[setting] = $0 ? "1" : "0" })
    }

    /// Checks the account as typed, before it is saved.
    func testConnection() async {
        connectionTest = "Connecting…"
        do {
            let name = try await JiraService.whoAmI(draft.jira)
            connectionTest = "✓ Signed in as \(name)"
        } catch {
            connectionTest = "✗ \(error.localizedDescription)"
        }
    }

    /// Picks up values changed elsewhere (config.env, Raycast) while nothing
    /// is being edited.
    func reloadIfClean() {
        guard !isDirty else { return }
        revert()
    }

    func revert() {
        let loaded = SettingsDraft(store: store)
        draft = loaded
        saved = loaded
        sectionTests = [:]
    }

    func save() {
        let d = draft
        store.saveEngineSettings([
            .workspaceRoot: d.workspaceRoot,
            .contextDir: d.contextDir,
            .maxParallel: d.maxParallel,
            .pollInterval: d.pollInterval,
            .repoMap: RepoMap.format(RepoMap.parse(d.repoMap)),
            .agentPrompt: d.agentPrompt,
            .analyzePrompt: d.analyzePrompt,
            .testPrompt: d.testPrompt,
        ].merging(d.engine.map { setting, value in
            (setting, setting.isFolderList ? Config.folderList(value) : value)
        }) { current, _ in current })
        saveError = nil
        if d.jira != saved.jira {
            do { try store.saveTrackerAccount(.jira, d.jira) } catch {
                saveError = "Could not write the credentials file: \(error.localizedDescription)"
            }
        }
        store.saveEditorApp(d.editorApp)
        store.sections = d.sections
            .map {
                TicketSection(id: $0.id,
                              name: $0.name.trimmingCharacters(in: .whitespaces),
                              jql: $0.jql.trimmingCharacters(in: .whitespacesAndNewlines),
                              collapsible: $0.collapsible)
            }
            .filter { !$0.name.isEmpty && !$0.jql.isEmpty }
        store.saveSections()
        store.promptTemplates = d.promptTemplates
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        store.savePromptTemplates()
        store.settledStatuses = d.settledStatuses
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        store.saveSettledStatuses()
        // show what was stored (trimmed, empty rows dropped), not what was typed
        revert()
        Task { await store.refreshJira() }
    }

    // MARK: sections

    func moveSection(_ id: UUID, _ delta: Int) {
        guard let index = draft.sections.firstIndex(where: { $0.id == id }) else { return }
        let target = index + delta
        guard draft.sections.indices.contains(target) else { return }
        draft.sections.swapAt(index, target)
    }

    func duplicateSection(_ section: TicketSection) {
        guard let index = draft.sections.firstIndex(where: { $0.id == section.id }) else { return }
        draft.sections.insert(TicketSection(name: section.name + " copy",
                                            jql: section.jql,
                                            collapsible: section.collapsible),
                              at: index + 1)
    }

    func addDefaultSections() {
        let existing = Set(draft.sections.map(\.jql))
        draft.sections.append(contentsOf: TicketSection.defaults
            .filter { !existing.contains($0.jql) }
            .map { TicketSection(name: $0.name, jql: $0.jql) })
    }

    func testQuery(_ section: TicketSection) async {
        let jql = section.jql.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !jql.isEmpty else {
            sectionTests[section.id] = "✗ empty query"
            return
        }
        sectionTests[section.id] = "Testing…"
        do {
            let tickets = try await JiraService.fetchTickets(config: store.config, jql: jql)
            sectionTests[section.id] = "✓ \(tickets.count) tickets"
        } catch {
            sectionTests[section.id] = "✗ \(error.localizedDescription)"
        }
    }
}
