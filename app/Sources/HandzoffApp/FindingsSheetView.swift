import SwiftUI
import HandzoffCore

/// Which agent review a findings sheet shows.
struct ReviewSheetItem: Identifiable {
    /// The engine's review key.
    let id: String
}

extension ReviewFindings.Severity {
    var color: Color {
        switch self {
        case .blocker: return .red
        case .major: return .orange
        case .minor: return .teal
        case .nit: return .secondary
        }
    }
}

/// What an agent found in someone else's pull request: its verdict, its
/// summary and its findings by file. The user ticks what they agree with and
/// posts it as a draft review, which only they see until they submit it on
/// the forge; or copies it as text. Nothing is posted without that click.
struct FindingsSheetView: View {
    let key: String
    @UEnvironmentObject var store: Store
    @UEnvironment(\.dismiss) private var dismiss
    @UState private var copied = false
    /// Findings the user unticked, by their place in the engine's list.
    @UState private var excluded: Set<Int> = []
    @UState private var includeSummary = true
    /// A post was started from this sheet, so its outcome is shown here.
    @UState private var attempted = false

    private var record: ReviewRecord? { store.reviews.entries[key] }

    /// The pull request as the list has it now, for its current head.
    private var listed: ListedPullRequest? {
        guard let record else { return nil }
        return store.pullRequestList.review.first {
            $0.pr.number == record.number
                && $0.repository.caseInsensitiveCompare(record.repository) == .orderedSame
        }
    }

    private var review: AgentReview {
        if let listed { return store.agentReview(for: listed) }
        return AgentReview.state(record: record, entry: store.agentStates.entries[key],
                                 live: store.activeAgents.contains(key), pending: false, head: "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(record?.reference ?? key)
                    .font(.headline)
                Text(record?.title ?? "")
                    .font(.callout)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            if let record, let findings = record.findings {
                verdictLine(findings)
                notice
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !findings.summary.isEmpty {
                            HStack(alignment: .top, spacing: 8) {
                                Toggle("", isOn: $includeSummary)
                                    .toggleStyle(.checkbox)
                                    .labelsHidden()
                                    .help("Post the summary as the text of the review")
                                MarkdownText(source: findings.summary)
                                    .font(.callout)
                                    .opacity(includeSummary ? 1 : 0.5)
                            }
                        }
                        ForEach(findings.byFile, id: \.path) { file in
                            fileSection(file.path, file.comments, record: record)
                        }
                        if findings.comments.isEmpty {
                            Text("The agent found nothing worth a comment.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                notice
                Text(placeholder)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .textSelection(.enabled)
            }
            Divider()
            postBar
            HStack {
                Button(copied ? "Copied" : "Copy as Markdown") {
                    store.copyReviewMarkdown(key, only: chosen, summary: includeSummary)
                    copied = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(record?.findings == nil)
                .help("The ticked findings as text, to paste anywhere")
                Button("Pull request") {
                    if let url = record?.url { store.openWebPage(url) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Checkout") { store.openReviewWorktree(key) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("The pull request as the agent saw it, in your editor")
                Button("Log") { store.openReviewLog(key) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Spacer()
                Button("Discard", role: .destructive) {
                    store.discardReview(key)
                    dismiss()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Removes the findings and the checkout made for the review")
            }
        }
        .padding(16)
        .frame(width: 520, height: 600)
    }

    /// The ticked findings, by their place in the engine's list.
    private var chosen: Set<Int> {
        Set((record?.findings?.comments ?? []).indices).subtracting(excluded)
    }

    private var posting: Bool { store.postingReviews.contains(key) }

    /// Findings can go to the forge when they are about the commit now at
    /// the head of the pull request, and something is ticked.
    private var canPost: Bool {
        guard let findings = record?.findings, !posting, case .ready(_, false) = review else { return false }
        return !chosen.isEmpty || (includeSummary && !findings.summary.isEmpty)
    }

    /// What a click on the post button would send.
    private var selectionText: String {
        guard let findings = record?.findings else { return "" }
        let count = "\(chosen.count) of \(findings.comments.count) finding\(findings.comments.count == 1 ? "" : "s")"
        return includeSummary && !findings.summary.isEmpty ? count + ", with the summary" : count
    }

    /// Posting, and what came of it. A draft review is the user's alone
    /// until they submit it on the forge, which is where this row sends them.
    @ViewBuilder
    private var postBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if posting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Posting the draft review…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if let posted = record?.posted {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Draft review on GitHub: \(posted.summary). Only you see it until you submit it.")
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button("Finish on GitHub") {
                        if let record { store.openWebPage(record.finishAddress) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            } else {
                HStack(spacing: 8) {
                    Button("Post as draft review") {
                        attempted = true
                        store.postReview(key, only: chosen, summary: includeSummary)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canPost)
                    .help("Creates a pending review on GitHub with the ticked findings. "
                          + "Only you see it; you read it through and submit it there.")
                    Text(selectionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Text("A draft is yours alone: nothing reaches the author until you submit it on GitHub.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if attempted, !posting, record?.posted == nil, let script = store.scriptStatus, script.exit != 0 {
                Text(script.error.isEmpty ? "Posting failed (exit \(script.exit))." : script.error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
        }
    }

    private var placeholder: String {
        switch review {
        case .starting: return "Fetching the pull request for the agent…"
        case .running: return store.logTails[key].map { "The agent is reviewing.\n\n\($0)" } ?? "The agent is reviewing."
        case .failed(let reason): return "The review failed.\n\n\(reason)"
        default: return record == nil ? "This review was discarded." : "No findings yet."
        }
    }

    private func verdictLine(_ findings: ReviewFindings) -> some View {
        HStack(spacing: 8) {
            Text(findings.verdict.label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(findings.verdict.color)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(findings.verdict.color.opacity(0.16)))
            Text(findings.countLabel)
                .font(.caption)
            Spacer()
            Text(stamp(findings))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    /// Who reviewed, and how long ago.
    private func stamp(_ findings: ReviewFindings) -> String {
        let age = ShortAge.text(since: findings.finishedAt)
        return [findings.model, age.isEmpty ? "" : (age == "now" ? "just now" : "\(age) ago")]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Above the findings: that they are about an older commit, or that a
    /// new review runs.
    @ViewBuilder
    private var notice: some View {
        switch review {
        case .ready(_, true):
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.circle.fill")
                    .foregroundStyle(.orange)
                Text("The author pushed since this review.")
                    .font(.caption)
                Spacer()
                Button("Review again") {
                    if let listed { store.startReview(listed) }
                }
                .controlSize(.small)
                .disabled(listed == nil)
            }
        case .starting, .running:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(review == .starting ? "Fetching the pull request…" : "An agent is reviewing the current commit…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed:
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text("The last review did not finish.")
                    .font(.caption)
                Spacer()
                Button("Review again") {
                    if let listed { store.startReview(listed) }
                }
                .controlSize(.small)
                .disabled(listed == nil)
            }
        case .none, .ready:
            EmptyView()
        }
    }

    private func ticked(_ index: Int) -> Binding<Bool> {
        Binding(get: { !excluded.contains(index) },
                set: { if $0 { excluded.remove(index) } else { excluded.insert(index) } })
    }

    private func fileSection(_ path: String, _ comments: [ReviewFindings.Indexed],
                             record: ReviewRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(path.isEmpty ? "General" : path)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.head)
                .padding(.top, 2)
            ForEach(comments) { indexed in
                let comment = indexed.comment
                HStack(alignment: .top, spacing: 8) {
                    Toggle("", isOn: ticked(indexed.index))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .help("Post this finding")
                    Text(comment.severity.rawValue)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(comment.severity.color)
                        .frame(width: 48, alignment: .leading)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        if comment.line > 0 {
                            Button("line \(comment.line)") {
                                if let address = record.address(of: comment) { store.openWebPage(address) }
                            }
                            .buttonStyle(.link)
                            .font(.caption2)
                            .help("Open this line on the forge, at the reviewed commit")
                        }
                        MarkdownText(source: comment.body)
                            .font(.callout)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
                .opacity(excluded.contains(indexed.index) ? 0.5 : 1)
            }
        }
    }
}
