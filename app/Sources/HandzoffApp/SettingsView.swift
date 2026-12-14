import SwiftUI
import HandzoffCore

/// The categories in the Settings window's sidebar.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, board, repositories, agents, keyboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .board: "Board"
        case .repositories: "Repositories"
        case .agents: "Agents"
        case .keyboard: "Keyboard"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .board: "list.bullet"
        case .repositories: "folder.fill"
        case .agents: "sparkles"
        case .keyboard: "keyboard.fill"
        }
    }

    /// Words the sidebar search matches besides the title.
    var keywords: [String] {
        switch self {
        case .general: ["workspace", "context", "editor", "opacity", "appearance", "version", "config"]
        case .board: ["sections", "jql", "jira", "settled", "status", "query"]
        case .repositories: ["repo", "project", "map", "git"]
        case .agents: ["prompt", "parallel", "interval", "template", "analyze", "implement", "test"]
        case .keyboard: ["shortcut", "hotkey", "keys"]
        }
    }

    /// Tile colour, System Settings style: one hue per pane.
    var tint: Color {
        switch self {
        case .general: Color(nsColor: .systemGray)
        case .board: .blue
        case .repositories: .orange
        case .agents: .green
        // darker than General's grey, so the two stay apart
        case .keyboard: Color(white: 0.38)
        }
    }
}

/// Root of the Settings window (`SettingsWindow`), laid out like System
/// Settings: a searchable sidebar of panes with coloured tiles, the pane's
/// name in the toolbar, a grouped form. Revert and Save sit in the toolbar;
/// values are a draft until Save, except panel opacity and the global
/// shortcut.
struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @UState private var pane: SettingsPane?
    @UState private var search = ""

    init(model: SettingsModel, pane: SettingsPane = .general) {
        self.model = model
        _pane = UState(initialValue: pane)
    }

    var body: some View {
        NavigationSplitView {
            List(shownPanes, selection: $pane) { item in
                SidebarRow(pane: item, unsaved: model.isDirty(item))
                    .tag(item)
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .top, spacing: 0) {
                SidebarSearch(text: $search)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 12)
            }
            .frame(minWidth: 215)
            .navigationSplitViewColumnWidth(min: 215, ideal: 215, max: 260)
            .modifier(NoSidebarToggle())
        } detail: {
            Form {
                switch current {
                case .general: GeneralPane(model: model)
                case .board: BoardPane(model: model)
                case .repositories: RepositoriesPane(model: model)
                case .agents: AgentsPane(model: model)
                case .keyboard: KeyboardPane()
                }
            }
            .formStyle(.grouped)
            .modifier(ClearToolbar())
            .navigationTitle(current.title)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Revert") { model.revert() }
                        .disabled(!model.isDirty)
                        .help("Discard unsaved changes")
                    Button("Save") { model.save() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(!model.isDirty)
                        .help("Sections refresh right away; agent settings apply to the next launch")
                }
            }
        }
        .frame(minWidth: 700, minHeight: 480)
        .onChange(of: search) { _ in
            // the first match follows the search, as in System Settings
            if let first = shownPanes.first, !shownPanes.contains(current) { pane = first }
        }
    }

    private var current: SettingsPane { pane ?? .general }

    private var shownPanes: [SettingsPane] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return SettingsPane.allCases }
        return SettingsPane.allCases.filter { item in
            item.title.lowercased().contains(query) || item.keywords.contains { $0.contains(query) }
        }
    }

    /// `git describe` output such as `v2.0.0-1-g9beca5e` reads as a broken
    /// version; show it as `2.0.0 (+1, 9beca5e)` instead.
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
}

/// The sidebar's search field: a capsule with room around the text, in
/// Liquid Glass on macOS 26. Drawn by hand because `.searchable` puts a
/// tight, square-ish field flush against the first row. ⌘F focuses it,
/// Escape clears it.
private struct SidebarSearch: View {
    @Binding var text: String
    @UFocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .onExitCommand { text = "" }
            Button {
                text = ""
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .opacity(text.isEmpty ? 0 : 1)
            .disabled(text.isEmpty)
            .help("Clear the search")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .modifier(GlassCapsule(focused: focused))
        .background {
            Button("") { focused = true }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
        }
    }
}

/// Liquid Glass where the system has it, a quiet fill before that; an
/// accent ring while the field has the keyboard.
private struct GlassCapsule: ViewModifier {
    let focused: Bool

    func body(content: Content) -> some View {
        let ring = Capsule().strokeBorder(Color.accentColor.opacity(focused ? 0.7 : 0), lineWidth: 1.5)
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: Capsule())
                .overlay(ring)
        } else {
            content
                .background(Capsule().fill(Color.primary.opacity(0.07)))
                .overlay(ring)
        }
    }
}

/// Lets the form show through the toolbar instead of under a solid bar.
private struct ClearToolbar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            content
        }
    }
}

/// System Settings has no button to fold its sidebar away.
private struct NoSidebarToggle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.toolbar(removing: .sidebarToggle)
        } else {
            content
        }
    }
}

/// One sidebar entry: a coloured tile, the pane's name, and a dot while
/// the pane has unsaved edits.
private struct SidebarRow: View {
    let pane: SettingsPane
    let unsaved: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: pane.symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(pane.tint.gradient))
            Text(pane.title)
            Spacer(minLength: 4)
            Circle()
                .fill(Color.accentColor)
                .frame(width: 6, height: 6)
                .opacity(unsaved ? 1 : 0)
                .help("Unsaved changes")
        }
        // the sidebar List packs rows tightly; System Settings gives each
        // row more air
        .padding(.vertical, 5)
    }
}

/// Small grey explanation under a form row.
private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A multi-line text editor with a visible frame, for prompts and JQL.
private struct Editor: View {
    @Binding var text: String
    var height: CGFloat = 60
    var monospaced = false

    var body: some View {
        TextEditor(text: $text)
            .font(monospaced ? .body.monospaced() : .body)
            .scrollContentBackground(.hidden)
            .padding(4)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25)))
    }
}

private struct GeneralPane: View {
    @ObservedObject var model: SettingsModel
    @AppStorage(PanelOpacity.key) private var panelOpacity = PanelOpacity.default
    @AppStorage(PanelPlacement.key) private var panelPlacement = PanelPlacement.default.rawValue

    var body: some View {
        Section {
            TextField("Workspace root", text: $model.draft.workspaceRoot, prompt: Text("/path/to/workspace"))
            TextField("Ticket context root", text: $model.draft.contextDir, prompt: Text("/path/to/ticket-context"))
            TextField("Editor app", text: $model.draft.editorApp, prompt: Text("Visual Studio Code"))
        } header: {
            Text("Paths")
        } footer: {
            Hint("The workspace root contains the repositories. The editor app opens worktrees, logs and reports.")
        }

        Section {
            LabeledContent("Panel opacity") {
                HStack(spacing: 8) {
                    Text("Glass").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $panelOpacity, in: 0...1)
                    Text("Solid").font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker("Panel position", selection: $panelPlacement) {
                ForEach(PanelPlacement.allCases) { placement in
                    Text(placement.label).tag(placement.rawValue)
                }
            }
        } header: {
            Text("Appearance")
        } footer: {
            Hint("Applies right away, without Save. Follow how it opens: under the menu bar icon after a click, centred on the screen with the pointer after the keyboard shortcut. The position applies the next time the panel opens.")
        }

        Section {
            LabeledContent("Version", value: SettingsView.displayVersion)
            LabeledContent("Config file") {
                HStack {
                    Text(AppPaths.configFile)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Edit…") { model.store.openConfigFile() }
                }
            }
        } header: {
            Text("About")
        } footer: {
            Hint("Values saved here are overrides in the engine state; config.env itself is never rewritten.")
        }
    }
}

private struct BoardPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Section {
            TextField("Statuses that settle a ticket", text: $model.draft.settledStatuses, prompt: Text("Test, Released"))
        } header: {
            Text("Settling")
        } footer: {
            Hint("Comma separated. Status category Done always settles. Add workflow statuses that Jira keeps in an open category, so finished work leaves the board.")
        }

        ForEach($model.draft.sections) { $section in
            Section {
                TextField("Name", text: $section.name)
                VStack(alignment: .leading, spacing: 4) {
                    Text("JQL")
                    Editor(text: $section.jql, height: 52, monospaced: true)
                }
                Toggle("Collapsible", isOn: $section.collapsible)
                if let result = model.sectionTests[section.id] {
                    Text(result)
                        .font(.caption)
                        .foregroundStyle(result.hasPrefix("✓") ? .green : result.hasPrefix("✗") ? .red : .secondary)
                }
            } header: {
                HStack {
                    Text(section.name.isEmpty ? "Section" : section.name)
                    Spacer()
                    Button("Test query") { Task { await model.testQuery(section) } }
                    Menu {
                        Button("Move up") { model.moveSection(section.id, -1) }
                        Button("Move down") { model.moveSection(section.id, 1) }
                        Button("Duplicate") { model.duplicateSection(section) }
                        Divider()
                        Button("Remove", role: .destructive) {
                            model.draft.sections.removeAll { $0.id == section.id }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Reorder, duplicate or remove this section")
                }
                .buttonStyle(.link)
            }
        }

        Section {
            HStack(spacing: 16) {
                Button {
                    model.draft.sections.append(TicketSection(name: "New section", jql: ""))
                } label: {
                    Label("Add section", systemImage: "plus")
                }
                Button("Add default sections") { model.addDefaultSections() }
            }
        } footer: {
            Hint("Each section runs its own JQL, top to bottom. A ticket can appear in more than one section.")
        }
    }
}

private struct RepositoriesPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Section {
            Editor(text: $model.draft.repoMap, height: 160, monospaced: true)
        } header: {
            Text("Repository map")
        } footer: {
            Hint("One Jira project per line: PROJECT=repoA,repoB. Repos are folder names under the workspace root, or absolute paths. The first one holds the ticket context.")
        }
    }
}

private struct AgentsPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Section("Limits") {
            TextField("Max parallel agents", text: $model.draft.maxParallel, prompt: Text("3"))
            TextField("Watch interval (seconds)", text: $model.draft.pollInterval, prompt: Text("300"))
        }

        Section {
            prompt("Analyze", $model.draft.analyzePrompt)
            prompt("Implement", $model.draft.agentPrompt)
            prompt("Test", $model.draft.testPrompt)
        } header: {
            Text("Agent prompts")
        } footer: {
            Hint("$KEY stands for the ticket key. Agent settings apply to the next agent launch.")
        }

        Section {
            ForEach(model.draft.promptTemplates.indices, id: \.self) { index in
                HStack(alignment: .top) {
                    TextField("Template", text: $model.draft.promptTemplates[index], axis: .vertical)
                        .labelsHidden()
                        .lineLimit(1...4)
                    Button {
                        model.draft.promptTemplates.remove(at: index)
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                    .help("Remove template")
                }
            }
            Button {
                model.draft.promptTemplates.append("")
            } label: {
                Label("Add template", systemImage: "plus")
            }
            .buttonStyle(.link)
        } header: {
            Text("Prompt templates")
        } footer: {
            Hint("Shown in the Prompt sheet's Templates menu. Leave empty to hide the menu.")
        }
    }

    private func prompt(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Editor(text: text, height: 120)
        }
    }
}

private struct KeyboardPane: View {
    @AppStorage(GlobalShortcut.key) private var globalShortcut = GlobalShortcut.default.rawValue

    var body: some View {
        Section {
            Picker("Show Handzoff from anywhere", selection: $globalShortcut) {
                ForEach(GlobalShortcut.allCases) { shortcut in
                    Text(shortcut.label).tag(shortcut.rawValue)
                }
            }
        } footer: {
            Hint("Applies right away, without Save.")
        }

        Section("In the panel") {
            key("↑ ↓", "Search, tabs and rows")
            key("← →", "Switch tabs, or walk a row's actions")
            key("↩", "Run the selection")
            key("/", "Search")
            key("⌘1 – ⌘4", "Switch tabs")
            key("⌘,", "Settings")
            key("esc", "Clear the search, then close")
        }
    }

    private func key(_ keys: String, _ action: String) -> some View {
        LabeledContent(action) {
            Text(keys).font(.body.monospaced()).foregroundStyle(.secondary)
        }
    }
}
