import SwiftUI
import HandzoffCore

struct SettingsView: View {
    @UEnvironmentObject var store: Store
    @UEnvironment(\.dismiss) private var dismiss
    @UState private var contextDir: String = ""
    @UState private var workspaceRoot: String = ""
    @UState private var maxParallel = "3"
    @UState private var pollInterval = "300"
    @UState private var sections: [TicketSection] = []
    @UState private var sectionTests: [UUID: String] = [:]
    @UState private var promptTemplates: [String] = []
    @UState private var settledStatusesText = ""
    @UState private var repoMap = ""
    @UState private var editorApp = ""
    @UState private var agentPrompt = ""
    @UState private var analyzePrompt = ""
    @UState private var testPrompt = ""
    @AppStorage(PanelOpacity.key) private var panelOpacity = PanelOpacity.default
    @AppStorage(GlobalShortcut.key) private var globalShortcut = GlobalShortcut.default.rawValue
    @AppStorage(PanelPlacement.key) private var panelPlacement = PanelPlacement.default.rawValue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Settings")
                    .font(.headline)
                Text("Handzoff \(Self.displayVersion)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                section("Paths") {
                    field("Workspace root (contains the repos)", $workspaceRoot, "/path/to/workspace")
                    field("Ticket context root", $contextDir, "/path/to/ticket-context")
                    field("Editor app (opens worktrees, logs and reports)", $editorApp, "Visual Studio Code")
                }

                section("Appearance") {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Panel opacity").font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Text("Glass").font(.caption2).foregroundStyle(.secondary)
                            Slider(value: $panelOpacity, in: 0...1)
                                .controlSize(.small)
                            Text("Solid").font(.caption2).foregroundStyle(.secondary)
                        }
                        Text("Applies right away, without Save.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Picker("Panel position", selection: $panelPlacement) {
                        ForEach(PanelPlacement.allCases) { placement in
                            Text(placement.label).tag(placement.rawValue)
                        }
                    }
                    .font(.caption)
                    .controlSize(.small)
                    Text("Follow how it opens: under the menu bar icon after a click, centred on the screen with the pointer after the keyboard shortcut. Applies the next time the panel opens.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                section("Keyboard") {
                    Picker("Show Handzoff from anywhere", selection: $globalShortcut) {
                        ForEach(GlobalShortcut.allCases) { shortcut in
                            Text(shortcut.label).tag(shortcut.rawValue)
                        }
                    }
                    .font(.caption)
                    .controlSize(.small)
                    Text("Applies right away, without Save. In the panel: ↑ ↓ through search, tabs and rows; ← → switch tabs or walk a row's actions; ↩ run; / search; ⌘1–4 tabs; esc close.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                section("Tuning") {
                    field("Max parallel agents", $maxParallel, "3")
                    field("Watch interval in seconds (used by `handzoff watch`)", $pollInterval, "300")
                }

                section("Board") {
                    field("Jira statuses that settle a ticket (comma separated)",
                          $settledStatusesText, "Test")
                    Text("Status category Done always settles. Add workflow statuses that Jira keeps in an open category, so finished work leaves the board.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                section("Sections") {
                    Text("Each section runs its own JQL. Order is top to bottom; a ticket can appear in more than one section.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ForEach($sections) { $section in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                TextField("Section name", text: $section.name)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                Menu {
                                    Button("Move up") { move(section.id, -1) }
                                    Button("Move down") { move(section.id, 1) }
                                    Button("Duplicate") { duplicate(section) }
                                    Button("Test query") {
                                        Task { await testQuery(section) }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .fixedSize()
                                .help("Reorder, duplicate, or test this section")
                                Button {
                                    sections.removeAll { $0.id == section.id }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                                .help("Remove section")
                            }
                            TextField("JQL", text: $section.jql, axis: .vertical)
                                .textFieldStyle(.roundedBorder)
                                .lineLimit(2...4)
                                .font(.caption)
                            Toggle("Collapsible", isOn: $section.collapsible)
                                .toggleStyle(.checkbox)
                                .font(.caption)
                            if let result = sectionTests[section.id] {
                                Text(result)
                                    .font(.caption2)
                                    .foregroundStyle(result.hasPrefix("✓") ? .green : .red)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    HStack(spacing: 12) {
                        Button {
                            sections.append(TicketSection(name: "New section", jql: ""))
                        } label: {
                            Label("Add section", systemImage: "plus.circle")
                        }
                        Button("Add default sections") {
                            let existing = Set(sections.map(\.jql))
                            sections.append(contentsOf: TicketSection.defaults
                                .filter { !existing.contains($0.jql) }
                                .map { TicketSection(name: $0.name, jql: $0.jql) })
                        }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }

                section("Prompt templates") {
                    Text("Shown in the Prompt sheet's Templates menu. Leave empty to hide it.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ForEach(promptTemplates.indices, id: \.self) { index in
                        HStack(spacing: 6) {
                            TextField("Template", text: $promptTemplates[index], axis: .vertical)
                                .textFieldStyle(.roundedBorder)
                                .lineLimit(1...3)
                                .font(.caption)
                            Button {
                                promptTemplates.remove(at: index)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                            .help("Remove template")
                        }
                    }
                    Button {
                        promptTemplates.append("")
                    } label: {
                        Label("Add template", systemImage: "plus.circle")
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }

                section("Repositories") {
                    Text("One Jira project per line: PROJECT=repoA,repoB. Repos are folder names under the workspace root (or absolute paths); the first one holds the ticket context.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("PROJ=repo-a,repo-b", text: $repoMap, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...6)
                        .font(.caption.monospaced())
                }

                section("Agent prompts (use $KEY for ticket key)") {
                    TextField("Implement", text: $agentPrompt, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(3...6)
                        .font(.caption)
                    TextField("Analyze", text: $analyzePrompt, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(3...6)
                        .font(.caption)
                    TextField("Test", text: $testPrompt, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(3...6)
                        .font(.caption)
                }

                HStack {
                    Button("Save") {
                        store.saveEngineSettings([
                            .workspaceRoot: workspaceRoot,
                            .contextDir: contextDir,
                            .maxParallel: maxParallel,
                            .pollInterval: pollInterval,
                            .repoMap: RepoMap.format(RepoMap.parse(repoMap)),
                            .agentPrompt: agentPrompt,
                            .analyzePrompt: analyzePrompt,
                            .testPrompt: testPrompt,
                        ])
                        store.saveEditorApp(editorApp)
                        store.sections = sections
                            .map {
                                TicketSection(id: $0.id,
                                              name: $0.name.trimmingCharacters(in: .whitespaces),
                                              jql: $0.jql.trimmingCharacters(in: .whitespacesAndNewlines),
                                              collapsible: $0.collapsible)
                            }
                            .filter { !$0.name.isEmpty && !$0.jql.isEmpty }
                        store.saveSections()
                        store.promptTemplates = promptTemplates
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        store.savePromptTemplates()
                        store.settledStatuses = settledStatusesText
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        store.saveSettledStatuses()
                        dismiss()
                        Task { await store.refreshJira() }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    Button("Cancel") { dismiss() }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Edit config.env") { store.openConfigFile() }
                        .buttonStyle(.link)
                        .font(.caption)
                }
                Text("Sections refresh immediately on save. Other values apply to the next agent launch. Values that differ from config.env are saved as overrides in the engine state; config.env itself is never rewritten.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
        }
        .frame(width: 460, height: 620)
        .onAppear {
            // a sheet focuses its first text field; opening Settings should not
            // put the caret in "Workspace root"
            DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) }
            contextDir = store.contextDir
            workspaceRoot = store.workspaceRoot
            editorApp = store.editorApp
            maxParallel = store.config.maxParallel
            pollInterval = store.config.pollInterval
            sections = store.sections
            promptTemplates = store.promptTemplates
            settledStatusesText = store.settledStatuses.joined(separator: ", ")
            repoMap = RepoMap.format(store.config.repoMap)
            agentPrompt = store.config.agentPrompt
            analyzePrompt = store.config.analyzePrompt
            testPrompt = store.config.testPrompt
        }
    }

    private func move(_ id: UUID, _ delta: Int) {
        guard let index = sections.firstIndex(where: { $0.id == id }) else { return }
        let target = index + delta
        guard sections.indices.contains(target) else { return }
        sections.swapAt(index, target)
    }

    private func duplicate(_ section: TicketSection) {
        guard let index = sections.firstIndex(where: { $0.id == section.id }) else { return }
        sections.insert(TicketSection(name: section.name + " copy",
                                      jql: section.jql,
                                      collapsible: section.collapsible),
                        at: index + 1)
    }

    @MainActor
    private func testQuery(_ section: TicketSection) async {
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

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.caption2.bold())
                .foregroundStyle(.secondary)
            content()
        }
        .padding(.top, 4)
    }

    /// `git describe` output such as `v2.0.0-1-g9beca5e` reads as a broken
    /// version; show it as `2.0.0 (1 commit after, 9beca5e)` instead.
    static var displayVersion: String {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let trimmed = raw.hasPrefix("v") ? String(raw.dropFirst()) : raw
        let parts = trimmed.split(separator: "-")
        guard parts.count >= 3, let ahead = Int(parts[parts.count - 2]),
              parts[parts.count - 1].hasPrefix("g") else { return trimmed }
        let tag = parts.dropLast(2).joined(separator: "-")
        let hash = parts[parts.count - 1].dropFirst()
        return "\(tag) (+\(ahead), \(hash))"
    }

    private func field(_ label: String, _ binding: Binding<String>, _ placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(placeholder, text: binding)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
        }
    }
}
