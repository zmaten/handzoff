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
/// summary and its findings by file. The sheet posts nothing; the findings
/// leave it as text the user pastes into their own review.
struct FindingsSheetView: View {
    let key: String
    @UEnvironmentObject var store: Store
    @UEnvironment(\.dismiss) private var dismiss
    @UState private var copied = false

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
                            MarkdownText(source: findings.summary)
                                .font(.callout)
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
            HStack {
                Button(copied ? "Copied" : "Copy as Markdown") {
                    store.copyReviewMarkdown(key)
                    copied = true
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(record?.findings == nil)
                .help("The findings as text, to paste into your review")
                Button("Open pull request") {
                    if let url = record?.url { store.openWebPage(url) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Open checkout") { store.openReviewWorktree(key) }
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
            Text("Nothing here is posted: what you agree with goes into your own review on the forge.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 520, height: 560)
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
                .foregroundStyle(findings.color)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(findings.color.opacity(0.16)))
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

    private func fileSection(_ path: String, _ comments: [ReviewFindings.Comment],
                             record: ReviewRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(path.isEmpty ? "General" : path)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.head)
                .padding(.top, 2)
            ForEach(Array(comments.enumerated()), id: \.offset) { _, comment in
                HStack(alignment: .top, spacing: 8) {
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
            }
        }
    }
}
