import SwiftUI
import HandzoffCore

/// The categories in the Settings window's sidebar, in sidebar order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, accounts, notifications, keyboard
    case board, repositories
    case agents, testing, pullRequests

    var id: String { rawValue }

    /// Sidebar groups, separated by a gap as in System Settings: the app,
    /// where tickets come from, what agents do with them.
    static let groups: [[SettingsPane]] = [
        [.general, .accounts, .notifications, .keyboard],
        [.board, .repositories],
        [.agents, .testing, .pullRequests],
    ]

    var title: String {
        switch self {
        case .general: "General"
        case .accounts: "Accounts"
        case .notifications: "Notifications"
        case .keyboard: "Keyboard"
        case .board: "Board"
        case .repositories: "Repositories"
        case .agents: "Agents"
        case .testing: "Testing"
        case .pullRequests: "Pull Requests"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .accounts: "person.crop.circle.fill"
        case .notifications: "bell.badge.fill"
        case .keyboard: "keyboard.fill"
        case .board: "list.bullet"
        case .repositories: "folder.fill"
        case .agents: "sparkles"
        case .testing: "checkmark.seal.fill"
        case .pullRequests: AppSymbol.pullRequest
        }
    }

    /// Words the sidebar search matches besides the title.
    var keywords: [String] {
        switch self {
        case .general: ["workspace", "context", "editor", "opacity", "appearance", "version", "config"]
        case .accounts: ["jira", "linear", "token", "email", "site", "login", "credentials", "tracker"]
        case .notifications: ["alert", "announce", "notify", "banner"]
        case .keyboard: ["shortcut", "hotkey", "keys"]
        case .board: ["sections", "jql", "jira", "settled", "status", "query"]
        case .repositories: ["repo", "project", "map", "git", "branch", "base"]
        case .agents: ["prompt", "parallel", "interval", "template", "analyze", "implement", "model",
                       "sandbox", "cache", "read", "write"]
        case .testing: ["test", "stack", "port", "docker", "server"]
        case .pullRequests: ["pr", "github", "draft", "description", "review", "checks", "merge", "filter", "order", "first", "mine"]
        }
    }

    /// Tile colour, System Settings style: one hue per pane.
    var tint: Color {
        switch self {
        case .general: Color(nsColor: .systemGray)
        case .accounts: .cyan
        case .notifications: .red
        // darker than General's grey, so the two stay apart
        case .keyboard: Color(white: 0.38)
        case .board: .blue
        case .repositories: .orange
        case .agents: .green
        case .testing: .yellow
        case .pullRequests: Color(nsColor: .systemBrown)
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
    @UState private var search = ""

    init(model: SettingsModel) {
        self.model = model
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $model.pane) {
                ForEach(shownGroups, id: \.self) { group in
                    Section {
                        ForEach(group) { item in
                            SidebarRow(pane: item, unsaved: model.isDirty(item))
                                .tag(item)
                        }
                    }
                }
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
                case .accounts: AccountsPane(model: model)
                case .notifications: NotificationsPane()
                case .keyboard: KeyboardPane()
                case .board: BoardPane(model: model)
                case .repositories: RepositoriesPane(model: model)
                case .agents: AgentsPane(model: model, store: model.store)
                case .testing: TestingPane(model: model)
                case .pullRequests: PullRequestsPane(model: model)
                }
            }
            .formStyle(.grouped)
            .modifier(ClearToolbar())
            .navigationTitle(current.title)
            .toolbar {
                if #available(macOS 26.0, *) {
                    // the capsules are glass themselves; no shared bar around them
                    ToolbarItem(placement: .primaryAction) { saveButtons }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .primaryAction) { saveButtons }
                }
            }
        }
        .frame(minWidth: 700, minHeight: 480)
        .onChange(of: search) { _ in
            // the first match follows the search, as in System Settings
            if let first = shownPanes.first, !shownPanes.contains(current) { model.pane = first }
        }
    }

    /// Revert and Save as compact capsules: the toolbar's own buttons are
    /// as tall as its glass bar.
    private var saveButtons: some View {
        HStack(spacing: 6) {
            CapsuleButton(title: "Revert", prominent: false, enabled: model.isDirty) { model.revert() }
                .help("Discard unsaved changes")
            CapsuleButton(title: "Save", prominent: true, enabled: model.isDirty) { model.save() }
                .keyboardShortcut("s", modifiers: .command)
                .help("Sections refresh right away; agent settings apply to the next launch")
        }
    }

    private var current: SettingsPane { model.pane ?? .general }

    private var shownGroups: [[SettingsPane]] {
        SettingsPane.groups
            .map { $0.filter(shownPanes.contains) }
            .filter { !$0.isEmpty }
    }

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
        if #available(macOS 26.0, *) {
            // no solid bar, but content scrolling under the toolbar fades
            // and blurs, as in System Settings
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else if #available(macOS 15.0, *) {
            content.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            content
        }
    }
}

/// A small toolbar button in Liquid Glass (a plain fill before macOS 26);
/// the prominent one is tinted with the accent colour.
private struct CapsuleButton: View {
    let title: String
    let prominent: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(prominent ? .semibold : .regular))
                .foregroundStyle(prominent && enabled ? Color.white : Color.primary)
                .padding(.horizontal, 12)
                .frame(height: 24)
                .modifier(CapsuleFill(prominent: prominent && enabled))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

private struct CapsuleFill: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(prominent ? .regular.tint(.accentColor).interactive() : .regular.interactive(),
                                in: Capsule())
        } else {
            content.background(Capsule().fill(prominent ? Color.accentColor : Color.primary.opacity(0.1)))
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
            SymbolImage(pane.symbol)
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
    /// Shown while the text is empty.
    var placeholder = ""

    var body: some View {
        TextEditor(text: $text)
            .overlay(alignment: .topLeading) {
                Text(placeholder)
                    .font(monospaced ? .body.monospaced() : .body)
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 5)
                    .allowsHitTesting(false)
                    .opacity(text.isEmpty ? 1 : 0)
            }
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

        Section {
            TextField("Base branch", text: model.text(.baseBranch), prompt: Text("dev, main or master"))
        } footer: {
            Hint("Ticket branches are cut from it. Empty: the first of dev, main and master that exists.")
        }
    }
}

private struct AgentsPane: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var store: Store

    var body: some View {
        Section {
            LabeledContent("Model") {
                ModelPickerButton(title: store.selectedModel,
                                  name: store.modelNames[store.selectedModel]) { view in
                    ModelPickerPresenter.shared.present(
                        from: view,
                        available: store.availableModels,
                        recent: store.recentModels,
                        current: store.selectedModel,
                        names: store.modelNames,
                        onSelect: { store.selectModel($0) }
                    )
                }
                .fixedSize()
            }
            TextField("Max parallel agents", text: $model.draft.maxParallel, prompt: Text("3"))
            TextField("Watch interval (seconds)", text: $model.draft.pollInterval, prompt: Text("300"))
        } header: {
            Text("Runs")
        } footer: {
            Hint("The model applies right away, as in the panel's footer. A model from a custom provider needs a provider block in ~/.config/opencode/opencode.jsonc.")
        }

        Section {
            TextField("Extra writable folders", text: model.text(.sandboxWriteDirs), prompt: Text("~/.cargo, ~/.gradle"))
            TextField("Extra readable folders", text: model.text(.agentReadDirs), prompt: Text("~/other-code"))
        } header: {
            Text("Sandbox")
        } footer: {
            Hint("Comma separated. Agents read anywhere but write only in the ticket's worktrees, temp folders, ~/.npm and ~/.nuget; add your toolchain's caches, or builds fail. Readable folders are read without asking, besides the workspace root.")
        }

        Section {
            prompt("Analyze", $model.draft.analyzePrompt)
            prompt("Implement", $model.draft.agentPrompt)
        } header: {
            Text("Agent prompts")
        } footer: {
            Hint("$KEY stands for the ticket key. The test prompt is under Testing. Agent settings apply to the next agent launch.")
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

/// Where tickets come from. One section per tracker (`WorkTracker`): Jira
/// today, others as they are added.
private struct AccountsPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        ForEach(WorkTracker.allCases) { tracker in
            switch tracker {
            case .jira: jira
            }
        }
    }

    private var credsFile: String { model.store.config.credsFile }

    @ViewBuilder private var jira: some View {
        Section {
            TextField("Site", text: $model.draft.jira.site, prompt: Text("your-company.atlassian.net"))
            TextField("Email", text: $model.draft.jira.email, prompt: Text("you@example.com"))
            SecureField("API token", text: $model.draft.jira.token, prompt: Text("Required"))
            HStack {
                Button("Test connection") { Task { await model.testConnection() } }
                    .disabled(!model.draft.jira.isComplete)
                if let result = model.connectionTest {
                    Text(result)
                        .font(.callout)
                        .foregroundStyle(result.hasPrefix("✓") ? .green : result.hasPrefix("✗") ? .red : .secondary)
                        .lineLimit(2)
                }
                Spacer()
                if let help = WorkTracker.jira.tokenHelp {
                    Link("Create a token…", destination: help)
                }
            }
            if let error = model.saveError {
                Text(error).font(.callout).foregroundStyle(.red)
            }
        } header: {
            Text(WorkTracker.jira.title)
        } footer: {
            Hint(credsFile.isEmpty
                 ? "config.env names no JIRA_CREDS_FILE, so the account can only be changed there."
                 : "Saved to \(credsFile), readable only by you. The engine and ticket downloads read it on their next run.")
        }
        .disabled(credsFile.isEmpty)
    }
}

/// One switch per kind of notification; they apply right away.
private struct NotificationsPane: View {
    var body: some View {
        Section {
            ForEach(NotificationKind.allCases) { kind in
                NotificationToggle(kind: kind)
            }
        } footer: {
            Hint("Applies right away, without Save. Banners also follow System Settings → Notifications → Handzoff.")
        }
    }
}

private struct NotificationToggle: View {
    let kind: NotificationKind
    @AppStorage private var enabled: Bool

    init(kind: NotificationKind) {
        self.kind = kind
        _enabled = AppStorage(wrappedValue: true, kind.key)
    }

    var body: some View {
        Toggle(isOn: $enabled) {
            Text(kind.title)
            Text(kind.detail)
        }
    }
}

private struct TestingPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("Test prompt")
                Editor(text: $model.draft.testPrompt, height: 120)
            }
        } footer: {
            Hint("Used by Run tests. $KEY stands for the ticket key. The report must start with Verdict: PASS, FAIL or INCONCLUSIVE.")
        }

        Section {
            TextField("Start command", text: model.text(.testStackUp), prompt: Text("~/bin/my-stack up"))
            TextField("Stop command", text: model.text(.testStackDown), prompt: Text("~/bin/my-stack down"))
            TextField("First port", text: model.text(.testStackPortFirst), prompt: Text("5100"))
            TextField("Last port", text: model.text(.testStackPortLast), prompt: Text("5199"))
        } header: {
            Text("Test stack")
        } footer: {
            Hint("Services a test agent checks the change against, started outside the sandbox before the run and stopped after it. The commands get HANDZOFF_KEY, HANDZOFF_STACK_NAME, HANDZOFF_STACK_PORT and HANDZOFF_WORKTREES; lines the start command prints that begin with STACK: go into the agent's prompt. Each ticket gets its own port from the range.")
        }
    }
}

private struct PullRequestsPane: View {
    @ObservedObject var model: SettingsModel
    @AppStorage(PullRequestOrder.key) private var pullRequestOrder = PullRequestOrder.default.rawValue

    var body: some View {
        Section {
            TextField("Title", text: model.text(.prTitle), prompt: Text("$TYPE: $KEY $TITLE"))
            Picker("Title and description", selection: model.text(.prText)) {
                Text("Drafted by the agent").tag("agent")
                Text("Ticket title and summary").tag("ticket")
            }
            TextField("Writing guide", text: model.text(.prTextSkill), prompt: Text("Built-in rules"))
                .disabled(model.text(.prText).wrappedValue == "ticket")
            Toggle("Open as draft", isOn: model.flag(.prDraft))
            Toggle("Remove clean worktrees after merge", isOn: model.flag(.prCleanupMerged))
        } header: {
            Text("Opening pull requests")
        } footer: {
            Hint("$TYPE is feat or fix, $TITLE the agent's drafted title, or the ticket's. A ticket implemented without a draft uses the ticket title and the summary until Draft with the agent writes one. Writing guide: a skill's SKILL.md or its folder, whose rules the agent follows for both. Needs the GitHub CLI, signed in. Agents never push: only Draft PR (or Open PR) in the summary does.")
        }

        Section {
            Toggle("Link the pull request on the ticket", isOn: model.flag(.prJiraLink))
            TextField("Move the ticket to status", text: model.text(.prJiraStatus), prompt: Text("Leave as it is"))
        } header: {
            Text("Ticket")
        }

        Section {
            prompt("Fix failing checks", .prFixPrompt)
            prompt("Address review comments", .prReviewPrompt)
        } header: {
            Text("Follow-up prompts")
        } footer: {
            Hint("Empty uses the built-in prompt. $KEY stands for the ticket key.")
        }

        Section {
            TextField("Filter", text: model.text(.prListFilter), prompt: Text("archived:false"))
            Picker("Show first", selection: $pullRequestOrder) {
                ForEach(PullRequestOrder.allCases) { order in
                    Text(order.label).tag(order.rawValue)
                }
            }
        } header: {
            Text("PRs tab")
        } footer: {
            Hint("GitHub search qualifiers that narrow both lists, for example org:acme archived:false. Show first applies right away, without Save.")
        }

        Section {
            prompt("Review prompt", .reviewPrompt)
            Toggle("Review authors outside the repository's team", isOn: model.flag(.reviewAnyAuthor))
        } header: {
            Text("Agent reviews")
        } footer: {
            Hint("Empty uses the built-in prompt; $PR is the pull request. Outside authors are refused by default: an agent reads, and may run, what their pull request contains.")
        }
    }

    private func prompt(_ title: String, _ setting: EngineOverride) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Editor(text: model.text(setting), height: 90, placeholder: "Built-in prompt")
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
