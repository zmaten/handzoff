import Foundation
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
    }
}

/// Holds the Settings window's draft, so the window can ask about unsaved
/// changes before it closes. Panel opacity and the global shortcut are not
/// part of it: they apply right away through UserDefaults.
@MainActor
final class SettingsModel: ObservableObject {
    @Published var draft: SettingsDraft
    @Published private(set) var saved: SettingsDraft
    /// Results of "Test query", by section.
    @Published var sectionTests: [UUID: String] = [:]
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
        switch pane {
        case .general:
            return d.workspaceRoot != s.workspaceRoot || d.contextDir != s.contextDir
                || d.editorApp != s.editorApp
        case .board:
            return d.settledStatuses != s.settledStatuses || d.sections != s.sections
        case .repositories:
            return d.repoMap != s.repoMap
        case .agents:
            return d.maxParallel != s.maxParallel || d.pollInterval != s.pollInterval
                || d.agentPrompt != s.agentPrompt || d.analyzePrompt != s.analyzePrompt
                || d.testPrompt != s.testPrompt || d.promptTemplates != s.promptTemplates
        case .keyboard:
            return false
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
        ])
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
