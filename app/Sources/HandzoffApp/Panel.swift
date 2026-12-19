import Combine
import SwiftUI
import HandzoffCore

// Stability rules learned from AttributeGraph crashes on macOS 26:
// - never insert/remove views conditionally during layout — toggle opacity/frame
// - no self-updating Text(_, style: .time)
// - row .help() tooltips and the explicit shimmer animation are fine in the
//   NSPanel shell (see main.swift); re-run HANDZOFF_AUTOTEST=1 after adding more

/// Measured heights used to grow the panel to fit the full ticket list.
private struct PanelMetrics: Equatable {
    var total: CGFloat = 0
    var scroll: CGFloat = 0
    var content: CGFloat = 0
}

private struct PanelMetricsKey: PreferenceKey {
    static let defaultValue = PanelMetrics()
    static func reduce(value: inout PanelMetrics, nextValue: () -> PanelMetrics) {
        let next = nextValue()
        if next.total > 0 { value.total = next.total }
        if next.scroll > 0 { value.scroll = next.scroll }
        if next.content > 0 { value.content = next.content }
    }
}

private enum PanelMode: String, CaseIterable, Identifiable {
    case inbox, board, prs, archive
    var id: String { rawValue }

    /// UserDefaults key of the tab the panel showed last.
    static let lastKey = "panel.lastTab"

    /// The tab a new panel opens on: the last one shown, Board at first.
    /// The autotest and the demo ignore the stored tab, so their boards stay
    /// the same from run to run.
    static var initial: PanelMode {
        let environment = ProcessInfo.processInfo.environment
        if let raw = environment["HANDZOFF_SNAPSHOT_TAB"] { return PanelMode(rawValue: raw) ?? .board }
        guard environment["HANDZOFF_AUTOTEST"] == nil, environment["HANDZOFF_DEMO"] == nil else { return .board }
        return UserDefaults.standard.string(forKey: lastKey).flatMap(PanelMode.init(rawValue:)) ?? .board
    }
}

struct PanelView: View {
    /// Key presses in the panel window; nil where no window feeds any.
    var keyboard: PanelKeyboard?
    /// Opened from the keyboard. The panel opens on the tab bar either way;
    /// kept for the caller, which still says how it was opened.
    var startsSelected = false
    /// Called with the height the window needs to show every ticket without
    /// scrolling. Nil when the view is hosted somewhere that can't resize.
    var onResizeContent: ((CGFloat) -> Void)?
    @UEnvironmentObject var store: Store
    // the tab last looked at; HANDZOFF_SNAPSHOT_TAB lets the autotest
    // snapshot capture any tab
    @UState private var viewMode: PanelMode = PanelMode.initial
    @UState private var summaryTicket: Ticket?
    @UState private var errorPopupTicket: Ticket?
    @UState private var questionTicket: Ticket?
    @UState private var promptTicket: Ticket?
    /// The agent review whose findings are on screen.
    @UState private var findingsReview: ReviewSheetItem?
    /// The pull request the user is asked to confirm an approval of.
    @UState private var approvalTarget: ListedPullRequest?
    @UState private var showPalette = false
    /// Which list the PRs tab shows first (Settings → Pull Requests).
    @AppStorage(PullRequestOrder.key) private var pullRequestOrder = PullRequestOrder.default.rawValue
    @UState private var searchText = ""
    /// Sections whose untouched ("Not started") rows are unfolded.
    @UState private var expandedQueued: Set<String> = []
    @FocusState private var searchFocused: Bool
    @UState private var onlineMode = false
    /// The keyboard cursor; nil while the search field has the keyboard or
    /// nothing is selected.
    @UState private var cursor: NavCursor?
    /// Position of the cursor among the stops when it was last set.
    @UState private var cursorIndex: Int?
    /// The keyboard is on the tab bar, between the search field and the list:
    /// left and right switch tabs.
    @UState private var onTabs = false
    /// Bumped when Return is pressed on a ticket row: the row under the
    /// cursor runs its own action, with its own state at hand.
    @UState private var activation = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let error = store.lastError {
                HStack(spacing: 8) {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                    Spacer()
                    Button("Retry") { Task { await store.refreshJira() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(8)
            }
            if let script = store.scriptStatus, script.exit != 0 {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("handzoff failed (exit \(script.exit))")
                            .font(.caption.bold())
                            .foregroundStyle(.red)
                        if !script.error.isEmpty {
                            Text(script.error)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer()
                }
                .padding(8)
            }
            if store.isOffline {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                        .foregroundStyle(.orange)
                    Text("Offline — showing cached tickets where available")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Retry") { Task { await store.refreshJira() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(8)
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search tickets", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($searchFocused)
                    .onSubmit { runOnlineSearch() }
                if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button {
                        runOnlineSearch()
                    } label: {
                        if store.isSearching {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "plus.magnifyingglass")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isSearching)
                    .help("Search Jira and add tickets")
                }
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .opacity(searchText.isEmpty ? 0 : 1)
                .disabled(searchText.isEmpty)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 20)
                    .fill(searchFocused ? Color.secondary.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .stroke(searchFocused
                            ? Color.accentColor.opacity(0.55)
                            : Color.secondary.opacity(0.16),
                            lineWidth: 1)
            )
            .padding(.horizontal, 8)
            .padding(.top, 8)
            // a refresh can re-sort the rows under a still pointer: the
            // label bubble would then name another row's labels
            .onChange(of: store.pullRequestList) { _ in LabelBubble.shared.hideAll() }
            // a notification's "Show review": the PRs tab with the findings open
            .onAppear { openRequestedFindings() }
            .onChange(of: store.requestedFindings) { _ in openRequestedFindings() }
            .onChange(of: searchText) { _ in
                if onlineMode {
                    onlineMode = false
                    store.clearSearch()
                }
            }
            HStack(spacing: 2) {
                // while searching, every tab shows how many tickets match in
                // it, so a hit in another tab is visible without switching
                modeButton(.inbox, title: "Inbox",
                           count: searching ? matchCount(.inbox) : store.inboxCount)
                modeButton(.board, title: "Board", count: searching ? matchCount(.board) : nil)
                modeButton(.prs, title: "PRs",
                           count: searching ? matchCount(.prs) : store.pullRequestList.needsYouCount)
                modeButton(.archive, title: "Archive", count: searching ? matchCount(.archive) : nil)
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.secondary.opacity(0.12)))
            .padding(.horizontal, 8)
            .padding(.top, 4)
            if placeholder == .noSections {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No sections configured")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Add a section in Settings") { store.openSettings() }
                        .buttonStyle(.link)
                        .font(.callout)
                }
                .padding(12)
            } else if placeholder == .inboxClear {
                Text(inboxEmptyText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(12)
            } else if placeholder == .archiveEmpty {
                Text("Archive is empty.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(12)
            } else if placeholder == .loading {
                Text("Loading tickets…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(12)
            } else {
                ScrollViewReader { scroller in
                ScrollView {
                    VStack(spacing: 2) {
                        if onlineMode {
                            onlineSearchResults
                        } else {
                            switch viewMode {
                            case .inbox: inboxView
                            case .board: localTickets
                            case .prs: pullRequestsView
                            case .archive: archiveView
                            }
                            if searching { otherTabMatches }
                        }
                    }
                    .padding(6)
                    .background(GeometryReader { geo in
                        Color.clear.preference(
                            key: PanelMetricsKey.self,
                            value: PanelMetrics(total: 0, scroll: 0, content: geo.size.height))
                    })
                }
                .frame(maxHeight: .infinity)
                .background(GeometryReader { geo in
                    Color.clear.preference(
                        key: PanelMetricsKey.self,
                        value: PanelMetrics(total: 0, scroll: geo.size.height, content: 0))
                })
                // the cursor never leaves the visible part of the list
                .onChange(of: cursor?.id) { id in
                    if let id { scroller.scrollTo(id) }
                }
                }
            }
            if let undo = store.settleUndo {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Settled \(undo.ticket.key)")
                        .font(.caption)
                    Spacer()
                    Button("Undo") { store.undoSettle() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.08))
            }
            Divider()
            HStack(spacing: 8) {
                Button {
                    store.refreshLocal()
                    Task { await store.refreshJira() }
                    store.syncPullRequests()
                    store.syncPullRequestList()
                } label: {
                    // icon-only so it matches the settings button exactly; the
                    // last-refresh time lives in the tooltip
                    Image(systemName: "arrow.clockwise")
                        .frame(width: Self.footerIconWidth)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("r", modifiers: .command)
                .help(lastRefreshTooltip)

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
                .frame(maxWidth: .infinity, alignment: .center)
                .controlSize(.small)

                Button {
                    store.openSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .frame(width: Self.footerIconWidth)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut(",", modifiers: .command)
                .help("Settings (⌘,)")
            }
            .padding(8)
        }
        .frame(minWidth: 440, idealWidth: 480, minHeight: 260)
        .background(panelBackground)
        .background(GeometryReader { geo in
            Color.clear.preference(
                key: PanelMetricsKey.self,
                value: PanelMetrics(total: geo.size.height, scroll: 0, content: 0))
        })
        .onPreferenceChange(PanelMetricsKey.self) { metrics in
            guard let onResizeContent,
                  metrics.total > 0, metrics.scroll > 0, metrics.content > 0 else { return }
            // height the window needs so the list renders without scrolling
            let desired = metrics.total - metrics.scroll + metrics.content
            // leave the layout pass before resizing the hosting window
            DispatchQueue.main.async { onResizeContent(desired) }
        }
        .sheet(item: $summaryTicket) { ticket in
            SummarySheetView(ticket: ticket)
                .environmentObject(store)
        }
        .sheet(item: $errorPopupTicket) { ticket in
            ErrorPopupView(ticket: ticket)
                .environmentObject(store)
        }
        .sheet(item: $questionTicket) { ticket in
            QuestionSheetView(ticket: ticket)
                .environmentObject(store)
        }
        .sheet(item: $promptTicket) { ticket in
            PromptSheetView(ticket: ticket)
                .environmentObject(store)
        }
        .sheet(item: $findingsReview) { review in
            FindingsSheetView(key: review.id)
                .environmentObject(store)
        }
        .confirmationDialog(
            "Approve \(approvalTarget?.reference ?? "")?",
            isPresented: Binding(get: { approvalTarget != nil }, set: { if !$0 { approvalTarget = nil } }),
            titleVisibility: .visible,
            presenting: approvalTarget
        ) { listed in
            Button("Approve") { store.approvePullRequest(listed) }
            Button("Cancel", role: .cancel) {}
        } message: { listed in
            Text("\(listed.pr.title)\n\nSubmits an approval on GitHub at commit \(String(listed.pr.head.prefix(7))). "
                 + "\(listed.author.isEmpty ? "The author" : listed.author) sees it at once.")
        }
        .sheet(isPresented: $showPalette) {
            CommandPaletteView()
                .environmentObject(store)
        }
        .background(
            Button("") { showPalette = true }
                .keyboardShortcut("k", modifiers: .command)
                .hidden()
        )
        .background(
            Button("") { focusSearch() }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
        )
        .onReceive(keyPresses) { handle($0) }
        .onChange(of: viewMode) { mode in
            UserDefaults.standard.set(mode.rawValue, forKey: PanelMode.lastKey)
        }
        .onAppear {
            guard cursor == nil, let index = Self.initialCursor() else {
                // the keyboard starts on the tab bar, at the tab shown last;
                // after the window has made the search field first responder
                onTabs = true
                DispatchQueue.main.async { if onTabs { keyboard?.endEditing() } }
                return
            }
            let stops = stops()
            guard !stops.isEmpty else { return }
            let stop = stops[min(index.stop, stops.count - 1)].nav
            cursor = NavCursor(id: stop.id, slot: min(index.slot, stop.actions))
            cursorIndex = min(index.stop, stops.count - 1)
        }
    }

    private var keyPresses: AnyPublisher<PanelKey, Never> {
        keyboard?.keys.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()
    }

    /// The stop `HANDZOFF_SNAPSHOT_CURSOR=<stop>[:<slot>]` selects for the
    /// autotest snapshot; nil otherwise, and the panel opens on the tab bar.
    private static func initialCursor() -> (stop: Int, slot: Int)? {
        guard let raw = ProcessInfo.processInfo.environment["HANDZOFF_SNAPSHOT_CURSOR"] else { return nil }
        let parts = raw.split(separator: ":").compactMap { Int($0) }
        guard let stop = parts.first else { return nil }
        return (max(stop, 0), parts.count > 1 ? parts[1] : 0)
    }

    /// What the list area shows in place of the list.
    private enum Placeholder {
        case noSections, inboxClear, archiveEmpty, loading
    }

    private var placeholder: Placeholder? {
        guard !onlineMode else { return nil }
        if viewMode == .board && !searching && store.sections.isEmpty
            && store.manualSectionTickets.isEmpty && store.snoozedTickets.isEmpty {
            return .noSections
        }
        if viewMode == .inbox && !searching && store.inboxCount == 0 { return .inboxClear }
        if viewMode == .archive && !searching && store.settledArchiveTickets.isEmpty { return .archiveEmpty }
        if viewMode == .board && store.sectionResults.isEmpty && !store.sections.isEmpty { return .loading }
        return nil
    }

    // MARK: Keyboard

    /// One stop of the keyboard cursor. Ticket rows run their own actions
    /// (`run` is nil, see `activation`); every other stop is run from here.
    private struct Stop {
        let nav: NavStop
        var run: ((Int) -> Void)?
    }

    /// The cursor's slot on the stop `id`, nil when the cursor is elsewhere.
    private func slot(_ id: String) -> Int? {
        cursor?.id == id ? cursor?.slot : nil
    }

    /// Every stop of the list on screen, top to bottom. Built from the same
    /// helpers as the views, so the cursor only visits what is drawn.
    private func stops() -> [Stop] {
        guard placeholder == nil else { return [] }
        func ticketStops(_ tickets: [Ticket], _ section: String) -> [Stop] {
            tickets.map {
                let row = ticketRow($0, section: section)
                return Stop(nav: NavStop(id: Self.stopID(section, $0.key), actions: row.keyboardActions.count,
                                         leading: row.hasLeadingAction))
            }
        }
        func sectionStops(_ tickets: [Ticket], _ section: String) -> [Stop] {
            shownGroups(tickets, sectionKey: section).flatMap { group -> [Stop] in
                let fold = group.fold == nil ? [] : [Stop(nav: NavStop(id: Self.foldID(section, group.title))) { _ in
                    toggleQueued(section)
                }]
                return fold + ticketStops(group.shown, section)
            }
        }
        if onlineMode {
            guard store.searchError == nil else { return [] }
            return store.searchResults.map { ticket in
                Stop(nav: NavStop(id: Self.stopID("search", ticket.key))) { _ in
                    if !store.isLocal(ticket.key) { store.addTicket(ticket) }
                }
            }
        }
        switch viewMode {
        case .inbox:
            return ticketStops(store.sortedByUrgency(inboxMatches(query)), "inbox")
        case .archive:
            return ticketStops(store.sortedBySettled(archiveMatches(query)), "archive")
        case .prs:
            let list = store.pullRequestList
            func rows(_ section: String, _ rows: [ListedPullRequest],
                      _ state: KeyPath<ListedPullRequest, ListedState>) -> [Stop] {
                let matching = rows.filter { query.isEmpty || $0.matches(query) }
                let ordered = matching.filter { $0[keyPath: state].needsYou }
                    + matching.filter { !$0[keyPath: state].needsYou }
                return ordered.map { listed in
                    let slots = pullRequestSlots(listed, section: section)
                    return Stop(nav: NavStop(id: Self.stopID(section, listed.id), actions: slots.count)) { slot in
                        runPullRequest(listed, slots.indices.contains(slot - 1) ? slots[slot - 1] : .row)
                    }
                }
            }
            return PullRequestOrder.stored(pullRequestOrder).sections.flatMap { section in
                section == "review"
                    ? rows("review", list.sortedReview, \.reviewState)
                    : rows("mine", list.sortedMine, \.ownState)
            }
        case .board:
            let (results, manual, snoozed) = boardMatches(query)
            var stops: [Stop] = []
            for result in results {
                let collapsed = result.section.collapsible
                    && store.collapsedSections.contains(result.section.id)
                if result.error == nil && !collapsed {
                    stops += sectionStops(store.sortedByUrgency(result.tickets), result.section.id.uuidString)
                }
            }
            if !manual.isEmpty { stops += sectionStops(store.sortedByUrgency(manual), "manual") }
            if !snoozed.isEmpty {
                let id = Store.snoozedSection.id
                if !store.collapsedSections.contains(id) {
                    stops += sectionStops(store.sortedByUrgency(snoozed), id.uuidString)
                }
            }
            return stops
        }
    }

    private static func stopID(_ section: String, _ key: String) -> String { "row/\(section)/\(key)" }
    private static func foldID(_ section: String, _ group: String) -> String { "fold/\(section)/\(group)" }

    private func handle(_ key: PanelKey) {
        switch key {
        case let .tab(index):
            guard PanelMode.allCases.indices.contains(index) else { return }
            switchMode(PanelMode.allCases[index])
        case .search, .type:
            focusSearch()
        case .escape:
            // first the search, then the panel
            if searchText.isEmpty { keyboard?.onClose() } else { searchText = "" }
        case .activate:
            let stops = stops()
            // Return on a tab steps into its list
            if onTabs { move(.down, in: stops); return }
            guard let cursor, let stop = stops.first(where: { $0.nav.id == cursor.id }) else {
                // the selected row left the list: select its successor, run nothing
                move(.down, in: stops)
                return
            }
            if let run = stop.run { run(cursor.slot) } else { activation += 1 }
        case let .move(direction):
            move(direction, in: stops())
        }
    }

    /// The arrow chain, top to bottom: search field, tab bar, list.
    private func move(_ direction: NavDirection, in stops: [Stop]) {
        if searchFocused {
            // only the down arrow leaves the field
            guard direction == .down else { return }
            focusTabs()
            return
        }
        if onTabs {
            switch direction {
            case .up:
                focusSearch()
                return
            case .left, .right:
                let modes = PanelMode.allCases
                let index = modes.firstIndex(of: viewMode) ?? 0
                let next = modes[PanelNavigation.tab(direction, from: index, count: modes.count)]
                if next != viewMode { showMode(next) }
                return
            case .down:
                break
            }
        }
        let navs = stops.map(\.nav)
        switch PanelNavigation.move(direction, from: onTabs ? nil : cursor, in: navs,
                                    lastIndex: cursorIndex) {
        case let .cursor(next):
            onTabs = false
            cursor = next
            cursorIndex = navs.firstIndex { $0.id == next.id }
        case .leave:
            focusTabs()
        case .stay:
            break
        }
    }

    private func focusSearch() {
        cursor = nil
        cursorIndex = nil
        onTabs = false
        searchFocused = true
    }

    private func focusTabs() {
        cursor = nil
        cursorIndex = nil
        searchFocused = false
        keyboard?.endEditing()
        onTabs = true
    }

    private func openRequestedFindings() {
        guard let key = store.requestedFindings else { return }
        store.requestedFindings = nil
        guard store.reviews.entries[key] != nil else { return }
        if viewMode != .prs { switchMode(.prs) }
        findingsReview = ReviewSheetItem(id: key)
    }

    /// A tab chosen by a click or its shortcut: the keyboard starts over in
    /// the new list.
    private func switchMode(_ mode: PanelMode) {
        searchFocused = false
        keyboard?.endEditing()
        onTabs = false
        showMode(mode)
    }

    private func showMode(_ mode: PanelMode) {
        viewMode = mode
        cursor = nil
        cursorIndex = nil
        // the list is only as fresh as the last poll; looking at it asks again
        if mode == .prs { store.syncPullRequestList(atMostEvery: 60) }
    }

    private func toggleQueued(_ sectionKey: String) {
        if expandedQueued.contains(sectionKey) { expandedQueued.remove(sectionKey) }
        else { expandedQueued.insert(sectionKey) }
    }

    private func modeButton(_ mode: PanelMode, title: String, count: Int?) -> some View {
        let selected = viewMode == mode
        // a tab with no search hits fades so the ones with hits stand out
        let dimmed = searching && count == 0 && !selected
        return Button {
            switchMode(mode)
        } label: {
            HStack(spacing: 5) {
                Text(title)
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .foregroundStyle(.primary)
                        .background(Capsule().fill(selected
                                                   ? Color.primary.opacity(0.22)
                                                   : Color.secondary.opacity(0.25)))
                }
            }
            .font(.caption)
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .opacity(dimmed ? 0.5 : 1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 5)
                .fill(selected ? Color.secondary.opacity(0.26) : Color.clear))
            .background(CursorHighlight(shown: onTabs && selected, cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(title) (⌘\((PanelMode.allCases.firstIndex(of: mode) ?? 0) + 1))")
    }

    private func matches(_ ticket: Ticket, _ query: String) -> Bool {
        ticket.summary.localizedCaseInsensitiveContains(query)
            || ticket.key.localizedCaseInsensitiveContains(query)
    }

    private var query: String { searchText.trimmingCharacters(in: .whitespaces) }
    private var searching: Bool { !query.isEmpty }

    /// Board tickets the query matches, grouped as the Board tab shows them.
    private func boardMatches(_ query: String)
        -> (results: [SectionResult], manual: [Ticket], snoozed: [Ticket]) {
        let results = store.sectionResults.compactMap { result -> SectionResult? in
            var copy = result
            copy.tickets = result.tickets.filter {
                !store.settledKeys.contains($0.key)
                    && !store.hiddenKeys.contains($0.key)
                    && !store.isSnoozed($0.key)
                    && (query.isEmpty || matches($0, query))
            }
            guard !copy.tickets.isEmpty || copy.error != nil else { return nil }
            return copy
        }
        let manual = store.manualSectionTickets.filter { query.isEmpty || matches($0, query) }
        let snoozed = store.snoozedTickets.filter { query.isEmpty || matches($0, query) }
        return (results, manual, snoozed)
    }

    private func inboxMatches(_ query: String) -> [Ticket] {
        store.inboxTickets.filter { query.isEmpty || matches($0, query) }
    }

    private func archiveMatches(_ query: String) -> [Ticket] {
        store.settledArchiveTickets.filter {
            !store.hiddenKeys.contains($0.key) && (query.isEmpty || matches($0, query))
        }
    }

    /// Distinct tickets matching the current query in a tab (a ticket can sit
    /// in several Board sections; it counts once).
    private func matchCount(_ mode: PanelMode) -> Int {
        switch mode {
        case .inbox: return Set(inboxMatches(query).map(\.key)).count
        case .archive: return Set(archiveMatches(query).map(\.key)).count
        case .prs:
            let list = store.pullRequestList
            return (list.review + list.mine).count { $0.matches(query) }
        case .board:
            let board = boardMatches(query)
            let keys = board.results.flatMap(\.tickets).map(\.key)
                + board.manual.map(\.key) + board.snoozed.map(\.key)
            return Set(keys).count
        }
    }

    /// Under a tab's search results: the other tabs that also have hits, each
    /// a link that switches to it.
    @ViewBuilder
    private var otherTabMatches: some View {
        let others: [(PanelMode, String, Int)] = [
            (.inbox, "Inbox"), (.board, "Board"), (.prs, "PRs"), (.archive, "Archive"),
        ].compactMap { mode, title in
            guard mode != viewMode else { return nil }
            let count = matchCount(mode)
            return count > 0 ? (mode, title, count) : nil
        }
        if !others.isEmpty {
            HStack(spacing: 10) {
                Text("Also matches in")
                    .foregroundStyle(.secondary)
                ForEach(others, id: \.0) { mode, title, count in
                    Button("\(title) (\(count))") {
                        viewMode = mode
                        searchFocused = false
                    }
                    .buttonStyle(.link)
                }
                Spacer()
            }
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.top, 8)
        }
    }

    private func runOnlineSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        onlineMode = true
        Task { await store.searchJira(query: query) }
    }

    @ViewBuilder
    private var localTickets: some View {
        let (results, manual, snoozed) = boardMatches(query)
        if results.isEmpty && manual.isEmpty && snoozed.isEmpty {
            Text(query.isEmpty ? "No tickets" : "No matching tickets")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
        } else {
            ForEach(results) { result in
                let tickets = store.sortedByUrgency(result.tickets)
                let collapsed = result.section.collapsible
                    && store.collapsedSections.contains(result.section.id)
                if result.section.collapsible {
                    Button {
                        store.toggleSectionCollapsed(result.section.id)
                    } label: {
                        sectionHeader(result.section.name, tickets: tickets,
                                      chevron: collapsed ? "chevron.right" : "chevron.down",
                                      cached: result.cachedAt != nil)
                    }
                    .buttonStyle(.plain)
                } else {
                    sectionHeader(result.section.name, tickets: tickets,
                                  cached: result.cachedAt != nil)
                }
                if let error = result.error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .padding(.bottom, 4)
                } else if !collapsed {
                    sectionRows(tickets, sectionKey: result.section.id.uuidString)
                }
            }
            if !manual.isEmpty {
                let tickets = store.sortedByUrgency(manual)
                sectionHeader("Added manually", tickets: tickets)
                sectionRows(tickets, sectionKey: "manual")
            }
            if !snoozed.isEmpty {
                collapsibleSection("Snoozed", tickets: snoozed, id: Store.snoozedSection.id)
            }
        }
    }

    @ViewBuilder
    private func collapsibleSection(_ name: String, tickets: [Ticket], id: UUID) -> some View {
        let sorted = store.sortedByUrgency(tickets)
        let collapsed = store.collapsedSections.contains(id)
        Button {
            store.toggleSectionCollapsed(id)
        } label: {
            sectionHeader(name, tickets: sorted,
                          chevron: collapsed ? "chevron.right" : "chevron.down")
        }
        .buttonStyle(.plain)
        if !collapsed {
            sectionRows(sorted, sectionKey: id.uuidString)
        }
    }

    @ViewBuilder
    private var inboxView: some View {
        let tickets = inboxMatches(query)
        if tickets.isEmpty {
            Text(query.isEmpty ? inboxEmptyText : "No matching tickets")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
        } else {
            let sorted = store.sortedByUrgency(tickets)
            let usual = Self.usualStatus(sorted)
            // the tab already names the list; the header keeps only the counts
            sectionHeader("Needs you", tickets: sorted, showCount: false, showTitle: false)
            ForEach(sorted) { row($0, usualStatus: usual, section: "inbox") }
        }
    }

    @ViewBuilder
    private var archiveView: some View {
        let tickets = archiveMatches(query)
        if tickets.isEmpty {
            Text(query.isEmpty ? "Archive is empty." : "No matching settled tickets")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
        } else {
            let sorted = store.sortedBySettled(tickets)
            sectionHeader("Archive", tickets: sorted, showCount: false, showStates: false)
            sectionRows(sorted, grouped: false, sectionKey: "archive")
        }
    }

    /// The user's pull requests on the forge: the ones waiting for their
    /// review and their own, in the order Settings picks
    /// (`PullRequestOrder`). Each list leads with what needs them.
    @ViewBuilder
    private var pullRequestsView: some View {
        let list = store.pullRequestList
        let review = list.sortedReview.filter { query.isEmpty || $0.matches(query) }
        let mine = list.sortedMine.filter { query.isEmpty || $0.matches(query) }
        if !list.error.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(list.syncedAt.isEmpty
                     ? "GitHub could not be read: \(list.error)"
                     : "Showing the last list GitHub gave. \(list.error)")
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
        if review.isEmpty && mine.isEmpty {
            Text(pullRequestsEmptyText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
        } else {
            ForEach(PullRequestOrder.stored(pullRequestOrder).sections, id: \.self) { section in
                if section == "review", !review.isEmpty {
                    pullRequestSection("To review", section: "review", review, state: \.reviewState, showsAuthor: true)
                } else if section == "mine", !mine.isEmpty {
                    pullRequestSection("Mine", section: "mine", mine, state: \.ownState, showsAuthor: false)
                }
            }
            if list.truncated {
                Text("Long lists are cut: only the most recently updated pull requests are shown.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
            }
        }
    }

    private var pullRequestsEmptyText: String {
        let list = store.pullRequestList
        if !query.isEmpty { return "No matching pull requests" }
        if !list.error.isEmpty { return "" }
        return list.syncedAt.isEmpty ? "Loading pull requests…" : "No open pull requests."
    }

    /// One list of the PRs tab, its rows grouped like a board section's: who
    /// must act next.
    @ViewBuilder
    private func pullRequestSection(_ title: String, section: String, _ rows: [ListedPullRequest],
                                    state: KeyPath<ListedPullRequest, ListedState>,
                                    showsAuthor: Bool) -> some View {
        let yours = rows.filter { $0[keyPath: state].needsYou }
        let others = rows.filter { !$0[keyPath: state].needsYou }
        HStack(spacing: 6) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
            Text("\(rows.count)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.top, 12)
        .padding(.bottom, 4)
        .padding(.horizontal, 8)
        if !yours.isEmpty {
            groupCaption("Needs you", count: yours.count, fold: nil, toggle: {})
            ForEach(yours) { pullRequestRow($0, state: $0[keyPath: state], showsAuthor: showsAuthor, section: section) }
        }
        if !others.isEmpty {
            groupCaption("Waiting on others", count: others.count, fold: nil, toggle: {})
            ForEach(others) { pullRequestRow($0, state: $0[keyPath: state], showsAuthor: showsAuthor, section: section) }
        }
    }

    /// What the keyboard reaches to the right of a pull request row, in the
    /// order the row draws it: the ticket chip, the agent's findings, the
    /// review button. Only pull requests the user reviews offer the last two.
    private func pullRequestSlots(_ listed: ListedPullRequest, section: String) -> [PullRequestRow.Focus] {
        var slots: [PullRequestRow.Focus] = []
        if store.ticketKey(for: listed) != nil { slots.append(.ticket) }
        guard section == "review" else { return slots }
        let review = store.agentReview(for: listed)
        if case .ready = review { slots.append(.findings) }
        if store.agentMayReview(listed), review.offersStart { slots.append(.review) }
        if listed.offersApproval { slots.append(.approve) }
        return slots
    }

    /// Runs what the cursor or the pointer is on in a pull request row.
    private func runPullRequest(_ listed: ListedPullRequest, _ focus: PullRequestRow.Focus) {
        switch focus {
        case .row: store.openPullRequest(listed.pr)
        case .ticket: if let ticket = store.ticketKey(for: listed) { showTicket(ticket) }
        case .findings: if let key = store.reviewKey(for: listed) { findingsReview = ReviewSheetItem(id: key) }
        case .review: store.startReview(listed)
        case .approve: if listed.offersApproval { approvalTarget = listed }
        }
    }

    private func pullRequestRow(_ listed: ListedPullRequest, state: ListedState,
                                showsAuthor: Bool, section: String) -> some View {
        let ticket = store.ticketKey(for: listed)
        let id = Self.stopID(section, listed.id)
        let reviewable = section == "review"
        let mayReview = reviewable && store.agentMayReview(listed)
        let reviewKey = reviewable ? store.reviewKey(for: listed) : nil
        let slots = pullRequestSlots(listed, section: section)
        return PullRequestRow(
            listed: listed,
            state: state,
            ticket: ticket,
            showsAuthor: showsAuthor,
            age: ShortAge.text(since: listed.updatedAt),
            onOpen: { store.openPullRequest(listed.pr) },
            onTicket: { if let ticket { showTicket(ticket) } },
            onCopyLink: {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(listed.pr.url, forType: .string)
            },
            review: reviewable ? store.agentReview(for: listed) : .none,
            offersReview: mayReview,
            reviewRefusal: reviewable && !mayReview
                ? "No agent review: the author is outside the repository's team" : "",
            reviewProgress: reviewKey.flatMap { store.logTails[$0] } ?? "",
            onReview: { runPullRequest(listed, .review) },
            onFindings: { runPullRequest(listed, .findings) },
            onReviewLog: { if let reviewKey { store.openReviewLog(reviewKey) } },
            onDiscardReview: { if let reviewKey { store.discardReview(reviewKey) } },
            offersApproval: reviewable && listed.offersApproval,
            approving: store.approvingPullRequests.contains(listed.id),
            onApprove: { runPullRequest(listed, .approve) },
            focus: slot(id).map { slots.indices.contains($0 - 1) ? slots[$0 - 1] : .row }
        )
        .scrollStop(id)
    }

    /// Finds a ticket in the panel: searches for its key and switches to the
    /// first tab that has it. A ticket the panel does not hold opens in Jira.
    private func showTicket(_ key: String) {
        let board = boardMatches(key)
        let target: PanelMode?
        if !inboxMatches(key).isEmpty {
            target = .inbox
        } else if board.results.contains(where: { !$0.tickets.isEmpty }) || !board.manual.isEmpty
                    || !board.snoozed.isEmpty {
            target = .board
        } else if !archiveMatches(key).isEmpty {
            target = .archive
        } else {
            target = nil
        }
        guard let target else {
            store.openJira(key)
            return
        }
        searchText = key
        viewMode = target
    }

    @ViewBuilder
    private var onlineSearchResults: some View {
        if store.isSearching && store.searchResults.isEmpty {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Searching Jira…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        } else if let error = store.searchError {
            Text(error)
                .font(.callout)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
        } else if store.searchResults.isEmpty {
            Text("No Jira results for \(searchText.trimmingCharacters(in: .whitespacesAndNewlines))")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
        } else {
            HStack(spacing: 6) {
                Text("JIRA SEARCH")
                    .font(.caption2.bold())
                Text("\(store.searchResults.count)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.top, 8)
            .padding(.bottom, 2)
            .padding(.horizontal, 4)
            ForEach(store.searchResults) { ticket in
                SearchResultRow(
                    ticket: ticket,
                    added: store.isLocal(ticket.key),
                    onAdd: { store.addTicket(ticket) },
                    selected: slot(Self.stopID("search", ticket.key)) != nil
                )
                .scrollStop(Self.stopID("search", ticket.key))
            }
        }
    }

    // Both footer action buttons use the same icon box so the bordered shapes
    // come out exactly the same size.
    private static let footerIconWidth: CGFloat = 20

    private var lastRefreshTooltip: String {
        guard let date = store.lastRefresh else { return "Refresh" }
        let time = date.formatted(date: .omitted, time: .shortened)
        return "Last refresh \(time) — click to refresh"
    }

    private var inboxEmptyText: String {
        store.settledArchiveCount > 0
            ? "You're clear — \(store.settledArchiveCount) settled."
            : "You're clear — nothing needs you."
    }

    /// Opaque fallback for systems without Liquid Glass. With glass, the content
    /// must stay transparent or it paints over the material and hides it.
    private var panelBackground: Color {
        LiquidGlass.isAvailable ? .clear : Color(nsColor: .windowBackgroundColor)
    }

    /// One labelled cluster of a section's rows.
    private struct RowGroup: Identifiable {
        let title: String
        var tickets: [Ticket]
        var id: String { title }
    }

    /// Board grouping: who must act next, in the sort order. Rows arrive
    /// sorted by urgency, so each group is one consecutive run.
    private func groupTitle(_ state: TicketState) -> String {
        if state.needsYou { return "Needs you" }
        switch state {
        case .inReview: return "In review"
        case .tested: return "Verified"
        case .analyzing, .implementing, .testing: return "Running"
        case .settled: return "Settled"
        default: return "Not started"
        }
    }

    private func rowGroups(_ tickets: [Ticket]) -> [RowGroup] {
        var groups: [RowGroup] = []
        for ticket in tickets {
            let title = groupTitle(store.state(for: ticket))
            if groups.last?.title == title {
                groups[groups.count - 1].tickets.append(ticket)
            } else {
                groups.append(RowGroup(title: title, tickets: [ticket]))
            }
        }
        return groups
    }

    /// Untouched rows fold away once there are more than this many, so the
    /// work in progress stays above the fold.
    private static let queuedFoldThreshold = 2

    /// A section's rows under small group captions ("Needs you", "Running",
    /// …). The "Not started" group folds its plain queued rows; new tickets
    /// stay visible. Archive passes `grouped: false` — it is one group.
    @ViewBuilder
    private func sectionRows(_ tickets: [Ticket], grouped: Bool = true, sectionKey: String) -> some View {
        let usual = Self.usualStatus(tickets)
        if !grouped {
            ForEach(tickets) { row($0, usualStatus: usual, section: sectionKey) }
        } else {
            ForEach(shownGroups(tickets, sectionKey: sectionKey)) { group in
                groupCaption(group.title, count: group.count, fold: group.fold,
                             selected: slot(Self.foldID(sectionKey, group.title)) != nil,
                             toggle: { toggleQueued(sectionKey) })
                    .scrollStop(Self.foldID(sectionKey, group.title))
                ForEach(group.shown) { row($0, usualStatus: usual, section: sectionKey) }
            }
        }
    }

    /// A row group as the list draws it: its caption, whether it folds, and
    /// the rows left visible. Shared with the keyboard cursor's `stops`.
    private struct ShownGroup: Identifiable {
        let title: String
        let count: Int
        let fold: (hidden: Int, expanded: Bool)?
        let shown: [Ticket]
        var id: String { title }
    }

    private func shownGroups(_ tickets: [Ticket], sectionKey: String) -> [ShownGroup] {
        rowGroups(tickets).map { group in
            let queued = group.tickets.filter { store.state(for: $0) == .idle }
            let foldable = group.title == "Not started"
                && queued.count > Self.queuedFoldThreshold && !searching
            let expanded = expandedQueued.contains(sectionKey)
            return ShownGroup(
                title: group.title, count: group.tickets.count,
                fold: foldable ? (hidden: queued.count, expanded: expanded) : nil,
                shown: foldable && !expanded
                    ? group.tickets.filter { store.state(for: $0) != .idle }
                    : group.tickets)
        }
    }

    /// Subordinate to the section header: sentence case, aligned with the
    /// rows' text column. A folded group offers to show what it hides.
    private func groupCaption(_ title: String, count: Int,
                              fold: (hidden: Int, expanded: Bool)?,
                              selected: Bool = false,
                              toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
            Spacer()
            if let fold {
                Button(action: toggle) {
                    HStack(spacing: 3) {
                        Text(fold.expanded ? "Hide \(fold.hidden) queued" : "Show \(fold.hidden) queued")
                        Image(systemName: fold.expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    // a capsule so the fold reads as a control, not a caption
                    .background(Capsule().fill(Color.secondary.opacity(0.16)))
                    .background(CursorHighlight(shown: selected, cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        // the rows' text column: padding 8 + meter 3 + 8 + icon 18 + 8
        .padding(.leading, 45)
        .padding(.trailing, 8)
        .padding(.top, 6)
        .padding(.bottom, 1)
    }

    /// The Jira status most of a group shares, when it is the majority; rows
    /// in that status hide their pill so only the exceptions show one.
    static func usualStatus(_ tickets: [Ticket]) -> String? {
        guard tickets.count > 1 else { return nil }
        let counts = Dictionary(grouping: tickets.map(\.status).filter { !$0.isEmpty }, by: { $0 })
            .mapValues(\.count)
        guard let top = counts.max(by: { $0.value < $1.value }),
              top.value * 2 > tickets.count else { return nil }
        return top.key
    }

    private static let countDotLift: CGFloat = 1.5

    private func sectionHeader(_ title: String, tickets: [Ticket],
                               chevron: String? = nil, cached: Bool = false,
                               showCount: Bool = true, showStates: Bool = true,
                               showTitle: Bool = true) -> some View {
        let working = tickets.count {
            store.activeAgents.contains($0.key) || store.pendingActions[$0.key] != nil
        }
        let failed = tickets.count { store.failedAgents.contains($0.key) }
        let inconclusive = tickets.count { store.inconclusiveAgents.contains($0.key) }
        let waiting = tickets.count { store.waitingAgents.contains($0.key) && !store.settledKeys.contains($0.key) }
        let review = tickets.count { store.state(for: $0) == .needsReview }
        let blocked = tickets.count { store.state(for: $0) == .prFailing }
        let feedback = tickets.count { store.state(for: $0) == .prFeedback }
        let inReview = tickets.count { store.state(for: $0) == .inReview }
        let analysed = tickets.count { store.state(for: $0) == .analyzed }
        let pausedCount = tickets.count { store.state(for: $0) == .paused }
        var parts: [(String, Color)] = []
        if failed > 0 { parts.append(("\(failed) failed", TicketState.failed.color)) }
        if blocked > 0 { parts.append(("\(blocked) PR blocked", TicketState.prFailing.color)) }
        if inconclusive > 0 { parts.append(("\(inconclusive) inconclusive", TicketState.inconclusive.color)) }
        if waiting > 0 { parts.append(("\(waiting) input", TicketState.needsInput.color)) }
        if feedback > 0 { parts.append(("\(feedback) PR feedback", TicketState.prFeedback.color)) }
        if review > 0 { parts.append(("\(review) review", TicketState.needsReview.color)) }
        if analysed > 0 { parts.append(("\(analysed) analysed", TicketState.analyzed.color)) }
        if pausedCount > 0 { parts.append(("\(pausedCount) paused", TicketState.paused.color)) }
        if working > 0 { parts.append(("\(working) running", TicketState.implementing.color)) }
        if inReview > 0 { parts.append(("\(inReview) in review", TicketState.inReview.color)) }
        if !showStates { parts = [] }

        // each count carries the tone of the rows it counts, so the header
        // speaks the same language as the list and no number borrows a
        // neighbouring status's hue
        // a coloured dot keys each count to its rows' tone; the words stay
        // secondary so the header does not out-shout the list
        func countsText(_ parts: [(String, Color)], more: Int) -> Text {
            var counts = Text("")
            for (index, part) in parts.enumerated() {
                if index > 0 { counts = counts + Text("  ") }
                counts = counts
                    // a 6 pt symbol centres on its own small font, below the
                    // 10 pt label's midline; lift it onto the label's centre
                    + Text(Image(systemName: "circle.fill")).font(.system(size: 6))
                        .baselineOffset(Self.countDotLift).foregroundColor(part.1)
                    + Text(" " + part.0).foregroundColor(.secondary)
            }
            if more > 0 { counts = counts + Text("  +\(more) more").foregroundColor(.secondary) }
            return counts
        }
        let counts = countsText(parts, more: 0)
        let cappedCounts = countsText(Array(parts.prefix(3)), more: max(0, parts.count - 3))

        return HStack(spacing: 6) {
            if showTitle {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
            }
            if cached {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .help("Cached — last successful fetch")
            }
            if showCount {
                Text("\(tickets.count)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if !parts.isEmpty {
                // one line, always: with every tone present the counts used
                // to wrap under the section title
                // to wrap; when they do not fit, show three and "+N more"
                ViewThatFits(in: .horizontal) {
                    counts.font(.caption2).lineLimit(1).fixedSize()
                    cappedCounts.font(.caption2).lineLimit(1).fixedSize()
                    cappedCounts.font(.caption2).lineLimit(1).truncationMode(.tail)
                }
                .layoutPriority(-1)
            }
            Spacer()
            // trailing, so section titles line up with the Inbox's
            if let chevron {
                Image(systemName: chevron)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 4)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
    }

    private func row(_ ticket: Ticket, usualStatus: String? = nil, section: String) -> some View {
        ticketRow(ticket, usualStatus: usualStatus, section: section)
            .scrollStop(Self.stopID(section, ticket.key))
    }

    private func ticketRow(_ ticket: Ticket, usualStatus: String? = nil, section: String) -> TicketRow {
        TicketRow(
            ticket: ticket,
            state: store.state(for: ticket),
            isNew: store.newKeys.contains(ticket.key),
            settled: store.settledKeys.contains(ticket.key),
            settledAge: store.settledAge(for: ticket.key),
            snoozed: store.isSnoozed(ticket.key),
            logTail: store.logTails[ticket.key],
            progress: store.progress(for: ticket),
            paused: store.pausedAgents.contains(ticket.key),
            media: store.mediaAttachments[ticket.key] ?? MediaInfo(photos: 0, videos: 0),
            onAnalyze: { store.startAnalyze(ticket) },
            onImplement: { store.startImplement(ticket) },
            onTest: { store.startTest(ticket) },
            onPrompt: { promptTicket = ticket },
            onJira: { store.openJira(ticket.key) },
            onToggleSettled: { store.toggleSettled(ticket) },
            onSnooze: { store.snooze(ticket, hours: $0) },
            onUnsnooze: { store.unsnooze(ticket.key) },
            onTap: {
                let state = store.state(for: ticket)
                if state == .needsInput {
                    questionTicket = ticket
                } else if state == .needsReview || state == .tested || state == .inReview
                            || state == .prFeedback || state == .prFailing {
                    summaryTicket = ticket
                } else if store.state(for: ticket) == .failed {
                    errorPopupTicket = ticket
                } else if store.state(for: ticket) == .inconclusive,
                          store.path(.testReport, ticket.key) != nil {
                    store.openTestReport(ticket)
                } else {
                    store.rowTapped(ticket)
                }
            },
            onPauseToggle: {
                if store.pausedAgents.contains(ticket.key) {
                    store.resumeAgent(ticket)
                } else {
                    store.pauseAgent(ticket)
                }
            },
            onRetry: { store.retryFailingPhase(ticket) },
            onOpenLog: { store.openLog(ticket) },
            onOpenAnalysis: { store.openAnalysis(ticket) },
            onCopyForJira: { store.copyAnalysisForJira(ticket) },
            onOpenSummary: { store.openSummary(ticket) },
            onRefetch: { store.refetchContext(ticket) },
            onOpenInOpenCode: { store.openInOpenCode(ticket) },
            onOpenInT3: { store.openInT3(ticket) },
            hasWorktree: !store.worktreeOptions(ticket).isEmpty,
            onContinueSession: { store.continueSession(ticket) },
            onViewTranscript: { store.viewTranscript(ticket) },
            hasSession: store.sessionExists(ticket.key),
            onOpenWorktree: { store.openWorktree(ticket) },
            onRevealWorktree: { store.revealWorktreesInFinder(ticket) },
            onDeleteWorktrees: { store.deleteWorktrees(ticket) },
            onDeleteRow: { store.deleteRow(ticket) },
            questionHeader: store.pendingQuestion(ticket.key)?.header,
            onAnswer: { questionTicket = ticket },
            isAnalysis: store.isAnalysisTicket(ticket.key),
            hasAnalysis: store.path(.analysis, ticket.key) != nil,
            hasSummary: store.path(.summary, ticket.key) != nil,
            hasTestReport: store.path(.testReport, ticket.key) != nil,
            onOpenTestReport: { store.openTestReport(ticket) },
            failurePhase: store.errorPhase(for: ticket.key)?.rawValue,
            pullRequest: store.pullRequestStatus(ticket.key),
            canPublish: store.canPublish(ticket),
            publishing: store.publishingKeys.contains(ticket.key),
            onPublish: { summaryTicket = ticket },
            onOpenPullRequest: { store.openPullRequests(ticket) },
            onFixChecks: { store.fixFailingChecks(ticket) },
            onAddressReview: { store.addressReviewComments(ticket) },
            quietStatus: usualStatus != nil && ticket.status == usualStatus,
            cursor: slot(Self.stopID(section, ticket.key)),
            activation: activation
        )
    }
}

struct SearchResultRow: View {
    let ticket: Ticket
    let added: Bool
    let onAdd: () -> Void
    var selected = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(ticket.key)
                    .font(.caption.bold())
                Text(ticket.summary)
                    .font(.caption)
                    .lineLimit(2)
                Text(ticket.status)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: onAdd) {
                Image(systemName: added ? "checkmark.circle.fill" : "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(added ? Color.green : Color.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(added)
            .help(added ? "Already in local tickets" : "Add to local tickets")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.06)))
        .background(CursorHighlight(shown: selected))
    }
}

struct TicketRow: View {
    let ticket: Ticket
    let state: TicketState
    let isNew: Bool
    let settled: Bool
    let settledAge: String?
    let snoozed: Bool
    let logTail: String?
    let progress: CGFloat
    let paused: Bool
    let media: MediaInfo
    let onAnalyze: () -> Void
    let onImplement: () -> Void
    let onTest: () -> Void
    let onPrompt: () -> Void
    let onJira: () -> Void
    let onToggleSettled: () -> Void
    let onSnooze: (Double) -> Void
    let onUnsnooze: () -> Void
    let onTap: () -> Void
    let onPauseToggle: () -> Void
    let onRetry: () -> Void
    let onOpenLog: () -> Void
    let onOpenAnalysis: () -> Void
    let onCopyForJira: () -> Void
    let onOpenSummary: () -> Void
    let onRefetch: () -> Void
    let onOpenInOpenCode: () -> Void
    let onOpenInT3: () -> Void
    let hasWorktree: Bool
    let onContinueSession: () -> Void
    let onViewTranscript: () -> Void
    let hasSession: Bool
    let onOpenWorktree: () -> Void
    let onRevealWorktree: () -> Void
    let onDeleteWorktrees: () -> Void
    let onDeleteRow: () -> Void
    let questionHeader: String?
    let onAnswer: () -> Void
    let isAnalysis: Bool
    let hasAnalysis: Bool
    let hasSummary: Bool
    let hasTestReport: Bool
    let onOpenTestReport: () -> Void
    /// Phase that failed (`analysis`, `implementation`, `testing`); the raw
    /// error stays in the popup, the row only says what failed.
    let failurePhase: String?
    /// The ticket's pull requests, when it has any.
    var pullRequest: PullRequestStatus?
    /// There is finished work to publish: no pull request yet, or one that
    /// lacks what is in the worktrees.
    var canPublish = false
    var publishing = false
    var onPublish: () -> Void = {}
    var onOpenPullRequest: () -> Void = {}
    var onFixChecks: () -> Void = {}
    var onAddressReview: () -> Void = {}
    /// The ticket's Jira status is the one most of its section shares; the
    /// pill would only repeat it, so it collapses.
    var quietStatus: Bool = false
    /// The keyboard cursor, when it is on this row: 0 = the row, -1 = the
    /// state icon's action, 1…n = the n-th visible action.
    var cursor: Int?
    /// Changes when Return is pressed; the row under the cursor then runs
    /// what the cursor is on.
    var activation = 0
    // HANDZOFF_SNAPSHOT_HOVER=1 renders every row hovered, so the autotest
    // snapshot can show the hover state
    @UState private var pointerOver = ProcessInfo.processInfo.environment["HANDZOFF_SNAPSHOT_HOVER"] == "1"
    @UState private var shimmer = false
    @UState private var pendingDelete: Bool?   // nil = none, true = worktrees, false = row
    @UState private var menuAnchor = MenuAnchorBox()

    /// Under the pointer or the keyboard cursor: either reveals the actions.
    private var hovering: Bool { pointerOver || cursor != nil }

    /// The action buttons a row can show, in the order they are drawn.
    enum Action {
        case analyze, implement, test, publish, prompt, settle, more
    }

    /// The actions visible for the row's state: what the right arrow walks.
    var keyboardActions: [Action] {
        var actions: [Action] = []
        if showAnalyze { actions.append(.analyze) }
        if showImplement { actions.append(.implement) }
        if showTest { actions.append(.test) }
        if showPublish { actions.append(.publish) }
        actions.append(.prompt)
        if showSettle { actions.append(.settle) }
        actions.append(.more)
        return actions
    }

    private func focused(_ action: Action) -> Bool {
        guard let cursor, keyboardActions.indices.contains(cursor - 1) else { return false }
        return keyboardActions[cursor - 1] == action
    }

    /// The state icon doubles as the row's next action (pause, resume, retry,
    /// implement): what the left arrow reaches.
    var hasLeadingAction: Bool {
        working || pausedState || failed || state == .analyzed || state == .inconclusive
    }

    private func runLeadingAction() {
        if state == .analyzed { onImplement() }
        else if failed { onRetry() }
        else if state == .inconclusive { onTest() }
        else if working || pausedState { onPauseToggle() }
    }

    /// Return on the row: the same as a click on whatever the cursor is on.
    private func runCursor() {
        guard let cursor else { return }
        if cursor == 0 { onTap(); return }
        if cursor < 0 { runLeadingAction(); return }
        guard keyboardActions.indices.contains(cursor - 1) else { return }
        switch keyboardActions[cursor - 1] {
        case .analyze: onAnalyze()
        case .implement: onImplement()
        case .test: onTest()
        case .publish: onPublish()
        case .prompt: onPrompt()
        case .settle: onToggleSettled()
        // from the keyboard the menu is the whole right-click menu, opened
        // at the button rather than at the pointer
        case .more:
            let entries = primaryMenuEntries + [.divider] + moreMenuEntries
            let anchor = menuAnchor
            // not from here: this runs inside a view update, where a menu
            // tracks the keyboard but never draws its window
            DispatchQueue.main.async { RowMenuEntry.popUp(entries, at: anchor.view) }
        }
    }

    private var working: Bool {
        state == .implementing || state == .analyzing || state == .testing
    }
    private var failed: Bool { state == .failed }
    private var pausedState: Bool { state == .paused }
    private var needsInput: Bool { state == .needsInput }

    var body: some View {
        HStack(spacing: 8) {
            // Tone and pipeline position in one element: hue says who must act
            // next, the three segments (bottom to top: analyse, implement,
            // test) say which phases are done. Full = done, half = running or
            // stopped there, grey = not reached.
            // Once a pull request carries the work the phases are all done:
            // one full bar in the pull request's tone takes their place, as on
            // the PRs tab, solid when it needs the user. Both stay in the
            // tree and swap by opacity (insertion crashed AttributeGraph).
            ZStack {
                VStack(spacing: 2) {
                    ForEach([2, 1, 0], id: \.self) { phase in
                        Capsule()
                            .fill(segmentColor(phase))
                            .frame(width: 3, height: 8)
                    }
                }
                .opacity(pullRequestStage ? 0 : 1)
                Capsule()
                    .fill(state.color)
                    .frame(width: 3, height: 28)
                    .opacity(pullRequestStage ? (state.needsYou ? 1 : 0.35) : 0)
            }
            .frame(width: 3, height: 28)
            .opacity(settled ? 0 : 1)
            .help(pullRequestStage ? (pullRequest?.summary ?? state.label)
                  : "Analyse · implement · test — full = done, half = in progress")

            // on hover the state icon becomes the row's next action: pause a
            // running agent, resume a paused one, or start implementing a
            // finished analysis — otherwise it stays the plain state symbol
            Button(action: {
                guard hovering else { return }
                runLeadingAction()
            }) {
                SymbolImage(hoverIcon)
                    .font(.callout)
                    .foregroundStyle(state.color)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(state.color.opacity(hasHoverAction ? (cursor == -1 ? 0.34 : 0.16) : 0)))
                    .overlay(Circle().stroke(state.color.opacity(cursor == -1 ? 0.9 : 0), lineWidth: 1)
                        .padding(-2))
            }
            .buttonStyle(.plain)
            .opacity(settled ? 0.4 : 1)
            .help(state.label)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 0) {
                    Text(ticket.key)
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(keyColor)
                    // Analysis workitems are document deliverables, not code.
                    // Badge stays in the tree (collapsed via width/opacity) —
                    // structural insertion here crashed AttributeGraph.
                    Text("Analysis")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.14)))
                        .padding(.leading, 5)
                        .fixedSize()
                        .frame(width: isAnalysis ? nil : 0, alignment: .leading)
                        .clipped()
                        .opacity(isAnalysis ? 1 : 0)
                    // media icons always in the tree — hidden via opacity.
                    // Conditional insertion here crashed AttributeGraph.
                    Image(systemName: "photo")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 5)
                        .frame(width: media.hasPhotos ? nil : 0)
                        .clipped()
                        .opacity(media.hasPhotos ? 1 : 0)
                    Image(systemName: "film")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 5)
                        .frame(width: media.hasVideos ? nil : 0)
                        .clipped()
                        .opacity(media.hasVideos ? 1 : 0)
                    Image(systemName: "zzz")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 5)
                        .frame(width: snoozed ? nil : 0)
                        .clipped()
                        .opacity(snoozed ? 1 : 0)
                    // NEW badge is always in the tree — hidden via opacity.
                    // Conditional insertion here crashed AttributeGraph.
                    // Neutral, not blue: blue is the running tone, and this
                    // badge is a flag on a queued row, not a status.
                    Text("New")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.22)))
                        .padding(.leading, 5)
                        .opacity(isNew && !settled && !working && !failed && state != .analyzed ? 1 : 0)
                    // Archive: when it was settled sits on the key line, so a
                    // settled row needs no detail line of its own
                    Spacer(minLength: 8)
                    // archived with merged pull requests: their number stays,
                    // faded, beside the age (the pill is gone with the row's tone)
                    Text(archivedReference)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondary.opacity(0.7))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.trailing, archivedReference.isEmpty ? 0 : 6)
                        .opacity(archivedReference.isEmpty || hovering ? 0 : 1)
                    Text(settledAge ?? "")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .opacity(settledAge == nil || hovering ? 0 : 1)
                }
                Text(ticket.summary)
                    .font(.body)
                    .lineLimit(1)
                    .foregroundStyle(summaryColor)
                    .help(ticket.summary)
                // log tail line: always present (fixed height), content/opacity
                // change only — structural insertion here crashed AttributeGraph
                Text(detailText)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(working ? .head : .tail)
                    .foregroundStyle(detailColor)
                    // collapsed (not removed) when there is nothing to say, so
                    // idle rows stay two lines tall
                    .frame(height: hasDetail ? 16 : 0, alignment: .top)
                    .clipped()
                    .opacity(hasDetail ? 1 : 0)
            }
            Spacer(minLength: 0)

            // Only the next steps that fit the row's state; the full set is
            // in the "…" and right-click menus. Hidden buttons stay in the
            // tree, collapsed (removing them crashed AttributeGraph).
            HStack(spacing: 2) {
                Button(action: onAnalyze) { Image(systemName: "doc.text.magnifyingglass") }
                    .rowActionHover(tint: .primary, focused: focused(.analyze))
                    .help("Analyze")
                    .rowActionShown(showAnalyze)
                Button(action: onImplement) { Image(systemName: "hammer") }
                    .rowActionHover(tint: .primary, focused: focused(.implement))
                    .help("Implement")
                    .rowActionShown(showImplement)
                Button(action: onTest) { Image(systemName: "testtube.2") }
                    .rowActionHover(tint: .primary, focused: focused(.test))
                    .help("Run tests")
                    .rowActionShown(showTest)
                Button(action: onPublish) { SymbolImage(AppSymbol.pullRequest) }
                    .rowActionHover(tint: .primary, focused: focused(.publish))
                    .help(publishTitle)
                    .rowActionShown(showPublish)
                Button(action: onPrompt) { Image(systemName: "text.bubble") }
                    .rowActionHover(tint: .primary, focused: focused(.prompt))
                    .help("Prompt the agent")
                Button(action: onToggleSettled) {
                    Image(systemName: settled ? "checkmark.rectangle.stack.fill" : "checkmark.rectangle.stack")
                }
                .rowActionHover(tint: .primary, focused: focused(.settle))
                .help(settled ? "Unsettle" : "Settle")
                .rowActionShown(showSettle)
                // A SwiftUI Menu here is a live native pop-up button: every row
                // redraw (the pointer leaving the button changes hover state)
                // re-syncs its items and closes any open submenu. A menu built
                // per click stays put, like the right-click menu.
                Button {
                    RowMenuEntry.popUp(moreMenuEntries)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .rowActionHover(tint: .primary, focused: focused(.more))
                .background(MenuAnchor(box: menuAnchor).allowsHitTesting(false))
                .help("More actions")
            }
            .buttonStyle(RowActionStyle())
            .font(.system(size: RowActionStyle.iconSize))
            .foregroundStyle(.primary)
            .fixedSize()
            // in the row's flow, collapsed to zero width until hover
            .frame(width: hovering ? nil : 0, alignment: .trailing)
            .clipped()
            .opacity(hovering ? 1 : 0)
            // a collapsed column also gives back the stack spacing
            .padding(.leading, hovering ? 0 : -8)

            // While a pull request carries the work it takes the Jira
            // status's place (that status says little then: in review). It
            // stays under the pointer: it is how the row reaches the pull
            // request. Grey while local work it lacks is pending.
            Button(action: onOpenPullRequest) {
                HStack(spacing: 3) {
                    SymbolImage(AppSymbol.pullRequest)
                    Text(pullRequest?.pillReference ?? "")
                        .monospacedDigit()
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(pullRequestPillColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .overlay(Capsule().stroke(pullRequestPillColor.opacity(0.55), lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .frame(width: showsPullRequestPill ? nil : 0, alignment: .trailing)
            .clipped()
            .opacity(showsPullRequestPill ? 1 : 0)
            .padding(.leading, showsPullRequestPill ? 0 : -8)
            .help(pullRequestTooltip)

            if !ticket.status.isEmpty {
                Text(ticket.status)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay(Capsule().stroke(Color.secondary.opacity(0.28), lineWidth: 1))
                    .fixedSize()
                    // steps aside on hover, so every row's actions end at
                    // the same edge
                    .frame(width: statusHidden ? 0 : nil, alignment: .trailing)
                    .clipped()
                    .opacity(statusHidden ? 0 : (settled ? 0.55 : 1))
                    .padding(.leading, statusHidden ? -8 : 0)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            ZStack(alignment: .leading) {
                // work exists on disk or in flight: the row keeps its tone as a
                // faint wash, so parked work does not read as inert
                RoundedRectangle(cornerRadius: 6)
                    .fill(state.washColor.opacity(progress > 0 ? StateTone.rowWashOpacity : 0))
                // an agent is running: a slow sweep crosses the wash, so
                // stillness means "nothing is executing"
                GeometryReader { geo in
                    LinearGradient(colors: [.clear, state.color.opacity(0.10), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * 0.45)
                        .offset(x: shimmer ? geo.size.width : -geo.size.width * 0.45)
                        .opacity(working ? 1 : 0)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .allowsHitTesting(false)
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(pointerOver ? 0.07 : 0))
                CursorHighlight(shown: cursor != nil)
            }
        }
        .contentShape(Rectangle())
        .onHover { pointerOver = $0 }
        .onTapGesture { onTap() }
        .onChange(of: activation) { _ in runCursor() }
        .contextMenu {
            RowMenuContent(entries: primaryMenuEntries + [.divider] + moreMenuEntries)
        }
        .confirmationDialog(
            pendingDelete == true ? "Delete worktrees for \(ticket.key)?" : "Delete row \(ticket.key)?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if pendingDelete == true { onDeleteWorktrees() } else { onDeleteRow() }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text(pendingDelete == true
                ? "Removes the ticket's worktrees in all repos. Branches are kept."
                : "Removes worktrees and hides the ticket from the list permanently.")
        }
        .onAppear { updateShimmer() }
        .onChange(of: state) { _ in updateShimmer() }
    }

    /// Runs the background sweep only while an agent is executing, so a still
    /// row always means "nothing is happening in the background".
    private func updateShimmer() {
        guard working else {
            withAnimation(.none) { shimmer = false }
            return
        }
        withAnimation(.linear(duration: 2.2).repeatForever(autoreverses: false)) {
            shimmer = true
        }
    }

    /// Run actions, plus whatever the row's state asks for right now.
    private var primaryMenuEntries: [RowMenuEntry] {
        var entries: [RowMenuEntry] = []
        if needsInput { entries.append(.action("Answer question…", symbol: "questionmark.bubble", onAnswer)) }
        if failed { entries.append(.action("Retry", symbol: "arrow.clockwise", onRetry)) }
        if working || pausedState {
            entries.append(.action(pausedState ? "Resume" : "Pause",
                                   symbol: pausedState ? "play.fill" : "pause.fill", onPauseToggle))
        }
        entries.append(.action("Analyze", symbol: "doc.text.magnifyingglass", onAnalyze))
        // Analysis workitems only ever run analysis
        if !isAnalysis {
            entries.append(.action("Implement", symbol: "hammer", onImplement))
            entries.append(.action("Run tests", symbol: "testtube.2", onTest))
        }
        entries.append(.action("Prompt…", symbol: "text.bubble", onPrompt))
        if showPublish {
            entries.append(.action(publishTitle + "…", symbol: AppSymbol.pullRequest, onPublish))
        }
        if !working, pullRequest?.hasFailingChecks == true {
            entries.append(.action("Fix failing checks", symbol: "wrench.and.screwdriver", onFixChecks))
        }
        if !working, pullRequest?.hasFeedback == true {
            entries.append(.action("Address review comments", symbol: "text.bubble.fill", onAddressReview))
        }
        return entries
    }

    /// Everything else, grouped so the menu stays short: shared by the
    /// right-click menu and the row's "…" button.
    private var moreMenuEntries: [RowMenuEntry] {
        var entries: [RowMenuEntry] = [
            .submenu("Open", symbol: "arrow.up.forward.app", [
                .action("Analysis", symbol: "doc.text.magnifyingglass", enabled: hasAnalysis, onOpenAnalysis),
                .action("Implementation summary", symbol: "doc.text", enabled: hasSummary, onOpenSummary),
                .action("Test report", symbol: "testtube.2", enabled: hasTestReport, onOpenTestReport),
                .action("Agent log", symbol: "list.bullet.rectangle", onOpenLog),
                .divider,
                .action("Worktree in VS Code", symbol: "chevron.left.forwardslash.chevron.right",
                        enabled: hasWorktree, onOpenWorktree),
                .action("Worktree in Finder", symbol: "folder", enabled: hasWorktree, onRevealWorktree),
                .action("Worktree in OpenCode", symbol: "terminal", enabled: hasWorktree, onOpenInOpenCode),
                .action("Worktree in T3 Code", symbol: "macwindow", enabled: hasWorktree, onOpenInT3),
            ]),
            .submenu("Session", symbol: "bubble.left.and.bubble.right", enabled: hasSession, [
                .action("Continue session", symbol: "play", onContinueSession),
                .action("View transcript", symbol: "text.alignleft", onViewTranscript),
            ]),
            .action("Open in Jira", symbol: "arrow.up.right.square", onJira),
            .action(pullRequestMenuTitle, symbol: AppSymbol.pullRequest, enabled: showsPullRequest, onOpenPullRequest),
            .action("Copy analysis for Jira", symbol: "doc.on.doc", enabled: hasAnalysis, onCopyForJira),
            .divider,
            .action(settled ? "Unsettle" : "Settle",
                    symbol: settled ? "checkmark.rectangle.stack.fill" : "checkmark.rectangle.stack", onToggleSettled),
        ]
        if !settled {
            if snoozed {
                entries.append(.action("Unsnooze", symbol: "bell", onUnsnooze))
            } else {
                entries.append(.submenu("Snooze", symbol: "moon.zzz", [
                    .action("1 hour", symbol: "clock") { onSnooze(1) },
                    .action("Until tomorrow", symbol: "sunrise") { onSnooze(24) },
                    .action("One week", symbol: "calendar") { onSnooze(168) },
                ]))
            }
        }
        let confirmDelete = $pendingDelete
        entries += [
            .divider,
            .submenu("Maintenance", symbol: "gearshape", [
                .action("Re-fetch ticket context", symbol: "arrow.down.circle", onRefetch),
                .divider,
                .action("Delete worktrees…", symbol: "trash", destructive: true) { confirmDelete.wrappedValue = true },
                .action("Delete row…", symbol: "xmark.bin", destructive: true) { confirmDelete.wrappedValue = false },
            ]),
        ]
        return entries
    }

    /// The pull request is where the ticket stands: no local work it lacks.
    private var pullRequestStage: Bool {
        state == .inReview || state == .prFeedback || state == .prFailing
    }

    private func segmentColor(_ phase: Int) -> Color {
        let segments = PhaseSegments(progress: progress)
        if phase < segments.done { return state.color }
        if phase == segments.active { return state.color.opacity(0.5) }
        return Color.secondary.opacity(0.2)
    }

    // Untouched work: start it. Analysis workitems only ever analyse.
    private var showAnalyze: Bool {
        !settled && (state == .new || state == .idle || state == .inconclusive)
    }
    private var showImplement: Bool {
        !settled && !isAnalysis
            && (state == .new || state == .idle || state == .analyzed || state == .inconclusive)
    }
    private var showTest: Bool {
        !settled && !isAnalysis && (state == .needsReview || state == .tested)
    }
    private var showPublish: Bool { !settled && canPublish && !publishing }
    private var publishTitle: String {
        pullRequest?.isOpen == true ? "Push to the pull request" : "Open a pull request"
    }
    /// A pull request to point at: an open one, or the merged ones.
    private var showsPullRequest: Bool {
        guard let pullRequest else { return false }
        return pullRequest.hasLink
    }
    /// "Open pull request #12", or "Open pull requests #7, #12" for a
    /// ticket spanning repositories (each opens in its own tab).
    private var pullRequestMenuTitle: String {
        guard let pullRequest, showsPullRequest else { return "Open pull request" }
        let count = pullRequest.isOpen ? pullRequest.open.count : pullRequest.merged.count
        return (count > 1 ? "Open pull requests " : "Open pull request ") + pullRequest.reference
    }
    /// The pull request pill stands where the Jira status would.
    private var showsPullRequestPill: Bool { showsPullRequest && !settled && pullRequest?.isOpen == true }
    private var statusHidden: Bool { quietStatus || hovering || showsPullRequestPill }
    private var pullRequestPillColor: Color { pullRequestStage ? pullRequestColor : .secondary }
    /// "#215" beside an archived row's age, for merged pull requests.
    private var archivedReference: String {
        guard settled, let pullRequest, showsPullRequest else { return "" }
        return pullRequest.pillReference
    }
    private var pullRequestColor: Color {
        guard let pullRequest, pullRequest.isOpen else { return .secondary }
        return (pullRequest.ticketState ?? .inReview).color
    }
    private var pullRequestTooltip: String {
        guard let pullRequest, showsPullRequest else { return "" }
        let lines = (pullRequest.isOpen ? pullRequest.open : pullRequest.merged).map(\.statusLine)
        return (lines + ["Click to open in the browser"]).joined(separator: "\n")
    }
    /// Settling is for finished or abandoned work; running and untouched rows
    /// keep it in the menus only.
    private var showSettle: Bool {
        settled || !(working || state == .new || state == .idle)
    }

    private var failureText: String {
        "\((failurePhase ?? "run").capitalized) failed — click for details"
    }

    /// Every state line reads "<State> — <what a click does>".
    private var detailText: String {
        if failed { return failureText }
        if working {
            // until the agent writes its first line the row still says it runs
            let tail = (logTail ?? "").trimmingCharacters(in: .whitespaces)
            return tail.isEmpty ? "Starting…" : tail
        }
        if publishing { return "Publishing — committing, pushing, opening the pull request" }
        switch state {
        case .needsInput:
            return "\(questionHeader ?? "Question waiting") — click to answer"
        case .inconclusive:
            return hasTestReport ? "Tests inconclusive — click for the test report"
                : "Tests inconclusive — click to open the worktree"
        case .paused: return "Paused — click ▶ to resume"
        case .analyzed: return "Analysis ready — click ▶ to implement"
        case .needsReview:
            return pullRequest?.isOpen == true
                ? "Changes ready — click to review and push them"
                : "Ready for review — click to open the summary"
        case .tested:
            return pullRequest?.isOpen == true
                ? "Tests passed — click to review and push the changes"
                : "Tests passed — click to review and open a pull request"
        case .inReview, .prFeedback, .prFailing:
            return "\(pullRequest?.rowLine ?? "Pull request open") — click for details"
        default: return " "
        }
    }

    /// Two lines mean not started or archived; every state in the pipeline
    /// has a line, so a row does not shrink and grow as it moves along.
    private var hasDetail: Bool {
        if publishing || failed { return true }
        if settled { return false }
        switch state {
        case .new, .idle, .settled: return false
        default: return true
        }
    }

    /// Failures speak in their tone; otherwise the line is the grey of the
    /// key above it, so both lines of metadata read as one.
    private var detailColor: Color {
        if failed { return state.color }
        return settled ? Color.secondary.opacity(0.55) : .secondary
    }

    /// Neutral at rest; under the pointer the key takes the state icon's
    /// colour, tying the row's identifier to its state.
    private var keyColor: Color {
        if hovering { return state.color }
        return settled ? Color.secondary.opacity(0.55) : .secondary
    }

    /// The state icon doubles as the row's next action on hover.
    private var hasHoverAction: Bool { hovering && hasLeadingAction }

    private var hoverIcon: String {
        guard hovering else { return state.symbol }
        if pausedState || state == .analyzed { return "play.fill" }
        if working { return "pause.fill" }
        if failed { return "arrow.clockwise" }
        if state == .inconclusive { return "arrow.clockwise" }
        return state.symbol
    }

    private var summaryColor: Color {
        if settled { return Color.primary.opacity(0.7) }
        return .primary
    }
}

struct ErrorPopupView: View {
    let ticket: Ticket
    @UEnvironmentObject var store: Store
    @UEnvironment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title)
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.errorPhase(for: ticket.key)
                         .map { "\(phaseDescription(for: $0).capitalized) failed" } ?? "Agent run failed")
                        .font(.headline)
                    Text("\(ticket.key) · \(ticket.summary)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            Divider()
            if let errorMessage = store.errorMessage(for: ticket.key) {
                ScrollView {
                    Text(errorMessage)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(12)
                        .background(Color.red.opacity(0.1))
                        .cornerRadius(8)
                }
            } else {
                Text("No error details available")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Spacer()
                Button("Retry") {
                    store.retryFailingPhase(ticket)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                Button("Open Log") {
                    store.openLog(ticket)
                }
                .buttonStyle(.bordered)
                Button("Open Worktree") {
                    store.openWorktree(ticket)
                }
                .buttonStyle(.bordered)
                Button("Dismiss") {
                    dismiss()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .frame(width: 400)
    }

    private func phaseDescription(for phase: ErrorPhase) -> String {
        switch phase {
        case .analysis: return "analysis"
        case .implementation: return "implementation"
        case .testing: return "testing"
        case .review: return "review"
        }
    }
}

/// Hover actions in a row: a fixed 22 pt hit target with a soft highlight
/// under the pointer, so each icon reads as a button rather than a glyph.
extension View {
    /// Collapses a row action to zero width instead of removing it, so the
    /// row's view tree never changes shape.
    func rowActionShown(_ shown: Bool) -> some View {
        self.fixedSize()
            .frame(width: shown ? nil : 0)
            .clipped()
            .opacity(shown ? 1 : 0)
            .disabled(!shown)
    }
}

struct RowActionStyle: ButtonStyle {
    /// Hover action glyphs sit at the title's size, matching the state icon.
    static let iconSize: CGFloat = 14
    static let boxSize: CGFloat = 24
    func makeBody(configuration: Configuration) -> some View {
        RowActionLabel(configuration: configuration)
    }

    private struct RowActionLabel: View {
        let configuration: ButtonStyle.Configuration
        @UEnvironment(\.isEnabled) private var isEnabled

        // hover is drawn by `rowActionHover` alone; this only marks a press
        var body: some View {
            configuration.label
                .frame(width: RowActionStyle.boxSize, height: RowActionStyle.boxSize)
                .background(RoundedRectangle(cornerRadius: 5)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.16 : 0)))
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.35)
        }
    }
}

/// One row-menu item as data, so the right-click menu (SwiftUI) and the "…"
/// button (a native menu built per click) show the same items.
indirect enum RowMenuEntry {
    case item(title: String, symbol: String?, enabled: Bool, destructive: Bool, run: () -> Void)
    case submenu(title: String, symbol: String?, enabled: Bool, children: [RowMenuEntry])
    case divider

    static func action(_ title: String, symbol: String? = nil, enabled: Bool = true,
                       destructive: Bool = false, _ run: @escaping () -> Void) -> RowMenuEntry {
        .item(title: title, symbol: symbol, enabled: enabled, destructive: destructive, run: run)
    }

    static func submenu(_ title: String, symbol: String? = nil, enabled: Bool = true,
                        _ children: [RowMenuEntry]) -> RowMenuEntry {
        .submenu(title: title, symbol: symbol, enabled: enabled, children: children)
    }

    /// Shows the entries as a native menu: under `anchor` when one is given
    /// (the keyboard opened it), else at the pointer. The menu is built once
    /// and never updated while open.
    @MainActor
    static func popUp(_ entries: [RowMenuEntry], at anchor: NSView? = nil) {
        let menu = nsMenu(entries)
        guard let anchor, anchor.window != nil else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            return
        }
        let below = anchor.isFlipped ? anchor.bounds.maxY + 4 : anchor.bounds.minY - 4
        menu.popUp(positioning: nil, at: NSPoint(x: anchor.bounds.minX, y: below), in: anchor)
    }

    @MainActor
    private static func nsMenu(_ entries: [RowMenuEntry]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in entries {
            switch entry {
            case .divider:
                menu.addItem(.separator())
            case let .item(title, symbol, enabled, _, run):
                let item = ClosureMenuItem(title: title, run: run)
                item.isEnabled = enabled
                setSymbol(symbol, on: item)
                menu.addItem(item)
            case let .submenu(title, symbol, enabled, children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = nsMenu(children)
                setSymbol(symbol, on: item)
                item.isEnabled = enabled
                menu.addItem(item)
            }
        }
        return menu
    }

    @MainActor
    private static func setSymbol(_ symbol: String?, on item: NSMenuItem) { item.setSymbol(symbol) }
}

extension NSMenuItem {
    /// From the macOS 27 SDK on, AppKit hides menu item images unless the
    /// item asks to show them.
    @MainActor
    func setSymbol(_ symbol: String?) {
        guard let symbol else { return }
        image = AppSymbol.nsImage(symbol)
        if #available(macOS 27.0, *) { preferredImageVisibility = .visible }
    }
}

/// NSMenuItem that runs a closure; the item retains its own target.
private final class ClosureMenuItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}

/// SwiftUI rendering of row-menu entries, for `.contextMenu`.
struct RowMenuContent: View {
    let entries: [RowMenuEntry]

    var body: some View {
        ForEach(entries.indices, id: \.self) { index in
            entryView(entries[index])
        }
    }

    @ViewBuilder
    private func entryView(_ entry: RowMenuEntry) -> some View {
        switch entry {
        case .divider:
            Divider()
        case let .item(title, symbol, enabled, destructive, run):
            Button(role: destructive ? .destructive : nil, action: run) {
                // linked against the macOS 26+ SDK, menus show a Label's
                // title only unless asked for the icon
                if let symbol { Label { Text(title) } icon: { AppSymbol.menuImage(symbol) }.labelStyle(.titleAndIcon) } else { Text(title) }
            }
            .disabled(!enabled)
        case let .submenu(title, symbol, enabled, children):
            Menu {
                RowMenuContent(entries: children)
            } label: {
                if let symbol { Label { Text(title) } icon: { AppSymbol.menuImage(symbol) }.labelStyle(.titleAndIcon) } else { Text(title) }
            }
            .disabled(!enabled)
        }
    }
}

private extension View {
    /// Names this view for the list's `scrollTo`. An explicit `.id` inside a
    /// `ForEach` is not found by `scrollTo` (macOS 26), a `ForEach`'s own
    /// identity is, so the view sits in a one-element `ForEach` keyed by `id`.
    func scrollStop(_ id: String) -> some View {
        ForEach([id], id: \.self) { _ in self }
    }
}
