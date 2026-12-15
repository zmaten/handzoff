import SwiftUI
import HandzoffCore

/// Minimal native Markdown renderer: headings, bullets, code fences, tables
/// (a grid; monospaced text when the lines are not a table) and inline
/// formatting via AttributedString(markdown:).
struct MarkdownText: View {
    let source: String

    struct Block {
        enum Kind: Equatable { case paragraph, heading(Int), code, table, bullet }
        let kind: Kind
        let text: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks().enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func blocks() -> [Block] {
        var result: [Block] = []
        var buffer: [String] = []
        var kind: Block.Kind = .paragraph
        var inCode = false

        func flush() {
            guard !buffer.isEmpty else { return }
            result.append(Block(kind: kind, text: buffer.joined(separator: "\n")))
            buffer = []
        }

        for rawLine in source.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCode {
                    flush()
                    inCode = false
                    kind = .paragraph
                } else {
                    flush()
                    inCode = true
                    kind = .code
                }
                continue
            }
            if inCode {
                buffer.append(line)
                continue
            }
            if trimmed.isEmpty {
                flush()
                continue
            }
            if trimmed.hasPrefix("|") {
                if kind != .table { flush(); kind = .table }
                buffer.append(trimmed)
                continue
            }
            if kind == .table { flush(); kind = .paragraph }
            if let level = headingLevel(trimmed) {
                flush()
                result.append(Block(kind: .heading(level), text: String(trimmed.dropFirst(level))))
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                flush()
                result.append(Block(kind: .bullet, text: String(trimmed.dropFirst(2))))
                continue
            }
            kind = .paragraph
            buffer.append(trimmed)
        }
        flush()
        return result
    }

    private func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix(while: { $0 == "#" })
        guard (1...6).contains(hashes.count),
              line.count > hashes.count,
              line.hasPrefix(hashes),
              line.dropFirst(hashes.count).hasPrefix(" ") else { return nil }
        return hashes.count
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block.kind {
        case .heading(let level):
            Text(inline(block.text))
                .font(headingFont(level))
                .padding(.top, 4)
        case .code:
            Text(block.text)
                .font(.system(size: 10, design: .monospaced))
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.12)))
        case .table:
            if let table = MarkdownTable.parse(block.text.components(separatedBy: "\n")) {
                tableView(table)
            } else {
                Text(block.text)
                    .font(.system(size: 9, design: .monospaced))
            }
        case .bullet:
            HStack(alignment: .top, spacing: 6) {
                Text("•").foregroundStyle(.secondary)
                Text(inline(block.text))
            }
        case .paragraph:
            Text(inline(block.text))
        }
    }

    /// Header in bold over a rule, a faint rule between rows; cells wrap and
    /// keep their inline Markdown.
    private func tableView(_ table: MarkdownTable) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 5) {
            GridRow {
                ForEach(0..<table.columns, id: \.self) { column in
                    tableCell(table.header[column], table.alignments[column])
                        .fontWeight(.semibold)
                }
            }
            Divider()
            ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
                GridRow {
                    ForEach(0..<table.columns, id: \.self) { column in
                        tableCell(row[column], table.alignments[column])
                    }
                }
                if index < table.rows.count - 1 {
                    Divider().opacity(0.5)
                }
            }
        }
        .font(.callout)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
    }

    private func tableCell(_ text: String, _ alignment: MarkdownTable.Alignment) -> some View {
        Text(inline(text))
            .multilineTextAlignment(alignment == .center ? .center : alignment == .trailing ? .trailing : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .gridColumnAlignment(alignment == .center ? .center : alignment == .trailing ? .trailing : .leading)
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(
            markdown: s,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(s)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title3.bold()
        case 2: return .headline
        default: return .subheadline.bold()
        }
    }
}

/// Shown when clicking a ticket that waits for review or has a pull request:
/// the agent's implementation summary, the changed files per repo, and the
/// pull request — opening one, pushing to it, or handing its feedback back to
/// the agent. Publishing only ever starts from a button here.
struct SummarySheetView: View {
    let ticket: Ticket
    @UEnvironmentObject var store: Store
    @UEnvironment(\.dismiss) private var dismiss
    @UState private var text = ""
    @UState private var repos: [(name: String, files: [String])] = []
    @UState private var title = ""
    /// The description a new pull request would get, as the engine builds it.
    @UState private var body_ = ""
    @UState private var showsPullRequest = false
    /// A publish was started from this sheet, so its outcome is shown here.
    @UState private var published = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(ticket.key)
                    .font(.headline)
                    .foregroundStyle(store.state(for: ticket).color)
                Text(ticket.summary)
                    .font(.callout)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            if offersNewPullRequest {
                Picker("", selection: $showsPullRequest) {
                    Text("Summary").tag(false)
                    Text("Pull request description").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if showsPullRequest && offersNewPullRequest {
                        if body_.isEmpty {
                            ProgressView().controlSize(.small)
                        } else {
                            MarkdownText(source: body_)
                        }
                    } else if !text.isEmpty {
                        MarkdownText(source: text)
                    } else {
                        Text("No summary written by the agent.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(showsPullRequest && offersNewPullRequest ? [] : repos, id: \.name) { repo in
                        Text(repo.name)
                            .font(.caption.bold())
                            .padding(.top, 4)
                        ForEach(repo.files, id: \.self) { file in
                            Text("  " + file)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !store.isAnalysisTicket(ticket.key) {
                Divider()
                pullRequestSection
            }
            Divider()
            HStack {
                Button("Open worktree") {
                    store.openWorktree(ticket)
                    dismiss()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Open log") {
                    store.openLog(ticket)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Open in Jira") {
                    store.openJira(ticket.key)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                // collapsed, not removed, until a pull request exists
                Button("Open pull request") {
                    store.openPullRequests(ticket)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .frame(width: hasPullRequest ? nil : 0)
                .clipped()
                .opacity(hasPullRequest ? 1 : 0)
                .disabled(!hasPullRequest)
                Spacer()
                Text("\(ticket.status)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 480, height: 520)
        .onAppear {
            let summary = store.implementationSummary(ticket)
            text = summary?.text ?? ""
            repos = summary?.repos ?? []
            let key = ticket.key
            Task {
                let proposed = await store.proposedPullRequestTitle(key)
                if title.isEmpty { title = proposed }
                body_ = await store.proposedPullRequestBody(key)
            }
        }
    }

    private var status: PullRequestStatus? { store.pullRequestStatus(ticket.key) }
    /// What the agent has not drafted, and what stands in for it.
    private var missingDraftNote: String {
        let noTitle = store.path(.pullRequestTitle, ticket.key) == nil
        let noBody = store.path(.pullRequestBody, ticket.key) == nil
        switch (noTitle, noBody) {
        case (true, false): return "No title from the agent: the ticket title stands in."
        case (false, true): return "No description from the agent: the summary stands in."
        default: return "No draft from the agent: the ticket title and the summary stand in."
        }
    }

    /// The sheet would open a new pull request, so its description is worth
    /// a look.
    private var offersNewPullRequest: Bool {
        status?.isOpen != true && store.canPublish(ticket) && !store.isAnalysisTicket(ticket.key)
    }
    private var hasPullRequest: Bool { status?.hasLink ?? false }
    private var publishing: Bool { store.publishingKeys.contains(ticket.key) }
    private var agentBusy: Bool {
        store.activeAgents.contains(ticket.key) || store.pendingActions[ticket.key] != nil
    }

    @ViewBuilder
    private var pullRequestSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            let listed = (status?.open ?? []) + (status?.merged ?? [])
            ForEach(listed) { pr in
                HStack(spacing: 6) {
                    SymbolImage(AppSymbol.pullRequest)
                        .font(.caption)
                        .foregroundStyle(tint(pr))
                    Text(pr.statusLine)
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    Button("Open") { store.openPullRequest(pr) }
                        .buttonStyle(.link)
                        .controlSize(.small)
                }
            }
            if publishing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Publishing: committing, pushing, opening the pull request…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if status?.isOpen == true {
                HStack {
                    if store.canPublish(ticket) {
                        Button("Push changes to the pull request") { publish() }
                            .buttonStyle(.borderedProminent)
                    }
                    if status?.hasFailingChecks == true {
                        Button("Fix failing checks") {
                            store.fixFailingChecks(ticket)
                            dismiss()
                        }
                        .disabled(agentBusy)
                        .help("The agent gets the failing checks and their logs. It changes the worktree only; you push.")
                    }
                    if status?.hasFeedback == true {
                        Button("Address review comments") {
                            store.addressReviewComments(ticket)
                            dismiss()
                        }
                        .disabled(agentBusy)
                        .help("The agent gets the unresolved review threads. It changes the worktree only; you push.")
                    }
                    if let reply = store.reviewReplyPath(ticket.key) {
                        Button("Reply notes") { store.openPath(reply) }
                            .help("What the agent did about each review thread")
                    }
                }
                .controlSize(.small)
            } else if store.canPublish(ticket) {
                HStack {
                    TextField("Pull request title", text: $title)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    Button(store.config.pullRequestDraft ? "Open draft pull request" : "Open pull request") {
                        publish()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Commits the changes above, pushes the ticket branch and opens the pull request.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if store.lacksPullRequestText(ticket.key) {
                    HStack(spacing: 6) {
                        Text(missingDraftNote)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Button("Draft with the agent") {
                            store.draftPullRequestText(ticket)
                            dismiss()
                        }
                        .buttonStyle(.link)
                        .controlSize(.small)
                        .disabled(agentBusy)
                        .help("The agent writes the pull request's title and description. It changes no code.")
                    }
                }
            } else if listed.isEmpty {
                Text(agentBusy ? "An agent is working on this ticket."
                               : "Nothing to publish yet: no finished changes in the worktrees.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if published, !publishing, let script = store.scriptStatus, script.exit != 0 {
                Text(script.error.isEmpty ? "Publishing failed (exit \(script.exit))." : script.error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
        }
    }

    private func publish() {
        published = true
        store.publish(ticket, title: status?.isOpen == true ? "" : title)
    }

    private func tint(_ pr: PullRequest) -> Color {
        guard pr.state == .open else { return .secondary }
        return (PullRequestStatus([pr]).ticketState ?? .inReview).color
    }
}
