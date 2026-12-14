import SwiftUI
import HandzoffCore

/// How a listed pull request's state looks. The hues are the board's: red
/// for something broken, teal for a review someone waits on, green for work
/// that waits on others, grey for work that asks nothing.
extension ListedState {
    var color: Color {
        switch tone {
        case .attention: return .teal
        default: return tone.color
        }
    }

    var washColor: Color {
        switch tone {
        case .attention: return Color(nsColor: .systemTeal)
        default: return tone.washColor
        }
    }

    var symbol: String {
        switch self {
        case .failingChecks: return "xmark.octagon.fill"
        case .conflicts: return "arrow.triangle.merge"
        case .changesRequested, .comments: return "text.bubble.fill"
        case .readyToMerge: return "checkmark.seal.fill"
        case .checksRunning: return "clock"
        case .waitingForReview, .answered: return "arrow.triangle.pull"
        case .draft: return "circle.dotted"
        case .draftReview: return "square.and.pencil"
        case .reviewAgain: return "arrow.triangle.2.circlepath"
        case .reviewRequested: return "eye.fill"
        case .updated: return "arrow.up.circle.fill"
        case .waitingOnAuthor: return "hourglass"
        case .approved: return "checkmark.circle.fill"
        }
    }
}

/// How an agent's review of a pull request looks in its row.
extension AgentReview {
    /// The row's review button: what a click does, or what the agent is at.
    var symbol: String {
        switch self {
        case .none, .failed: return "sparkles"
        case .starting, .running: return "ellipsis"
        case .ready: return "arrow.clockwise"
        }
    }

    var buttonHelp: String {
        switch self {
        case .none: return "Let an agent review this pull request. It reads and reports; nothing is posted."
        case .starting: return "Fetching the pull request for the agent"
        case .running: return "An agent is reviewing this pull request"
        case .failed(let reason): return "The agent review failed: \(reason)\nClick to start it again."
        case .ready: return "The author pushed since the agent's review. Click to review again."
        }
    }
}

extension ReviewFindings {
    /// The colour of the worst finding, as the sheet draws that severity,
    /// and green when the agent found nothing. A verdict of "request
    /// changes" is never drawn calmer than orange: the agent would send the
    /// pull request back, even if no single finding is worse than minor.
    var color: Color {
        switch worst {
        case .blocker: return .red
        case .major: return .orange
        case .minor, .nit, nil: return verdict == .requestChanges ? .orange : worst?.color ?? .green
        }
    }
}

extension ReviewFindings.Verdict {
    /// What the agent would do with the pull request, apart from how bad its
    /// worst finding is.
    var color: Color {
        switch self {
        case .approve: return .green
        case .comment: return .secondary
        case .requestChanges: return .red
        }
    }
}

/// One pull request in the PRs tab. The view tree is the same for every
/// state: parts a row does not have are collapsed, never removed (inserting
/// views into rows during layout crashed AttributeGraph).
struct PullRequestRow: View {
    let listed: ListedPullRequest
    let state: ListedState
    /// The ticket the pull request belongs to, when it names one.
    let ticket: String?
    /// Someone else's pull request names its author; the user's own does not.
    let showsAuthor: Bool
    /// How long ago it last changed, already worded ("3h").
    let age: String
    let onOpen: () -> Void
    let onTicket: () -> Void
    let onCopyLink: () -> Void
    /// The agent review of this pull request; `.none` where none was started.
    var review: AgentReview = .none
    /// An agent may review this pull request: it is someone else's, by an
    /// author whose text an agent may read.
    var offersReview = false
    /// Why no review is offered, for the menu; empty when one is.
    var reviewRefusal = ""
    /// The last line of the reviewing agent's log.
    var reviewProgress = ""
    var onReview: () -> Void = {}
    var onFindings: () -> Void = {}
    var onReviewLog: () -> Void = {}
    var onDiscardReview: () -> Void = {}
    /// The user may approve it from here (`ListedPullRequest.offersApproval`).
    var offersApproval = false
    /// An approval is on its way to the forge.
    var approving = false
    /// Asks to confirm, then approves.
    var onApprove: () -> Void = {}
    /// What the keyboard cursor is on, when it is on this row.
    enum Focus { case row, ticket, findings, review, approve }
    var focus: Focus?
    @UState private var hovering = ProcessInfo.processInfo.environment["HANDZOFF_SNAPSHOT_HOVER"] == "1"

    /// Under the title: who wrote it and how big it is. What it waits for
    /// is the status icon's tooltip.
    private var detail: String {
        var parts: [String] = []
        if showsAuthor, !listed.author.isEmpty { parts.append(listed.author) }
        // a review under way takes the place of the size: the row stays one line
        if let label = review.label {
            parts.append(label)
        } else if !listed.size.isEmpty {
            parts.append(listed.size)
        }
        return parts.joined(separator: " · ")
    }

    /// The labels as one text: a dot in each label's colour, names left to
    /// the tooltip. One view however many labels there are, so the row's
    /// tree never changes.
    private var labelsText: AttributedString {
        var text = AttributedString()
        for label in listed.labels {
            var dot = AttributedString(text.characters.isEmpty ? "●" : " ●")
            dot.foregroundColor = label.rgb.map { Color(red: $0.red, green: $0.green, blue: $0.blue) } ?? .secondary
            text += dot
        }
        return text
    }

    /// Under the pointer: the whole title, and the labels in full.
    private var titleHelp: String {
        listed.labels.isEmpty ? listed.pr.title : listed.pr.title + "\n" + listed.labelList
    }

    private var findings: ReviewFindings? {
        if case .ready(let findings, _) = review { return findings }
        return nil
    }

    private var outdated: Bool {
        if case .ready(_, true) = review { return true }
        return false
    }

    /// The review button shows on rows that offer a review: always while an
    /// agent is at it or has failed, else under the pointer or the cursor.
    private var showsReviewButton: Bool {
        guard offersReview else { return false }
        switch review {
        case .starting, .running, .failed: return true
        case .none: return hovering || focus != nil
        case .ready(_, let outdated): return outdated && (hovering || focus != nil)
        }
    }

    /// The approve button shows under the pointer or the cursor, and stays
    /// while the approval is on its way.
    private var showsApproveButton: Bool {
        offersApproval && (approving || hovering || focus != nil)
    }

    private var detailHelp: String {
        if review == .running, !reviewProgress.isEmpty { return reviewProgress }
        if case .failed(let reason) = review { return reason }
        return ""
    }

    private var reviewMenuTitle: String {
        if !reviewRefusal.isEmpty { return reviewRefusal }
        switch review {
        case .ready, .failed: return "Review again with an agent"
        default: return "Review with an agent"
        }
    }

    /// "Draft" is worth a badge only when the state does not already say it.
    private var showsDraft: Bool { listed.pr.draft && state != .draft }

    var body: some View {
        // No stack spacing: collapsed buttons would still cost a gap each and
        // leave dead room at the right. Each shown element brings its own.
        HStack(spacing: 0) {
            Capsule()
                .fill(state.color)
                .frame(width: 3, height: 28)
                .opacity(state.needsYou ? 1 : 0.35)
            Image(systemName: state.symbol)
                .font(.callout)
                .foregroundStyle(state.color)
                .frame(width: 18, height: 18)
                .help(state.label)
                .padding(.leading, 8)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 0) {
                    Text(listed.reference)
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Button(action: onTicket) {
                        Text(ticket ?? "")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .chipHover(tint: .secondary, rest: 0.18)
                            .background(CursorHighlight(shown: focus == .ticket, cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 5)
                    .fixedSize()
                    .frame(width: ticket == nil ? 0 : nil, alignment: .leading)
                    .clipped()
                    .opacity(ticket == nil ? 0 : 1)
                    .help("Show the ticket")
                    Text("Draft")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.14)))
                        .padding(.leading, 5)
                        .fixedSize()
                        .frame(width: showsDraft ? nil : 0, alignment: .leading)
                        .clipped()
                        .opacity(showsDraft ? 1 : 0)
                    Spacer(minLength: 8)
                    Text(age)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                HStack(spacing: 0) {
                    Text(listed.pr.title)
                        .font(.body)
                        .lineLimit(1)
                        .help(titleHelp)
                    Spacer(minLength: 8)
                    // What the agent found: collapsed until a review is done.
                    // On the title line, so age, findings and labels share one right edge.
                    Button(action: onFindings) {
                        HStack(spacing: 3) {
                            // findings from before the author's last push are marked, and dimmed
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.caption2)
                                .frame(width: outdated ? nil : 0)
                                .clipped()
                                .opacity(outdated ? 1 : 0)
                            Text(findings?.countLabel ?? "")
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(findings?.color ?? .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .chipHover(tint: findings?.color ?? .secondary)
                        .background(CursorHighlight(shown: focus == .findings, cornerRadius: 10))
                        .opacity(outdated ? 0.6 : 1)
                    }
                    .buttonStyle(.plain)
                    .help(outdated ? "The agent's findings, from before the author's last push"
                                   : "Show what the agent found")
                    .rowActionShown(findings != nil)
                    // The row's actions sit on the title line too: under the
                    // pointer they push the title, never the age or the labels.
                    // The line keeps its height; the buttons' hover box overhangs.
                    HStack(spacing: 0) {
                        // Start a review, or see that one runs. In the tree on every row,
                        // collapsed while hidden.
                        Button(action: onReview) { Image(systemName: review.symbol) }
                            // the whole box takes the click; a plain style left all but the
                            // glyph to the row, which opened the pull request
                            .buttonStyle(RowActionStyle())
                            .font(.system(size: RowActionStyle.iconSize))
                            .foregroundStyle(review.isBusy ? Color.secondary : Color.primary)
                            .rowActionHover(tint: .primary, focused: focus == .review)
                            .help(review.buttonHelp)
                            .disabled(!review.offersStart)
                            .opacity(showsReviewButton ? 1 : 0)
                            .padding(.leading, 8)
                            .frame(width: showsReviewButton ? nil : 0)
                            .clipped()
                        // Approve: asks first, then submits. Collapsed like the review button.
                        Button(action: onApprove) { Image(systemName: approving ? "ellipsis" : "checkmark.circle") }
                            // the whole box takes the click; a plain style left all but the
                            // glyph to the row, which opened the pull request
                            .buttonStyle(RowActionStyle())
                            .font(.system(size: RowActionStyle.iconSize))
                            .foregroundStyle(approving ? Color.secondary : Color.green)
                            .rowActionHover(tint: .green, focused: focus == .approve)
                            .help(approving ? "Approving…" : "Approve this pull request on GitHub")
                            .disabled(approving || !offersApproval)
                            .opacity(showsApproveButton ? 1 : 0)
                            .padding(.leading, 8)
                            .frame(width: showsApproveButton ? nil : 0)
                            .clipped()
                    }
                    .frame(height: 0)
                }
                HStack(spacing: 0) {
                    // a space keeps the line when there is nothing to say: rows stay one height
                    Text(detail.isEmpty ? " " : detail)
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                        .help(detailHelp)
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    // labels take what the line has left, and give way first
                    Text(labelsText)
                        .font(.caption2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        // the detail gives way before the dots: they are the
                        // only way to the label names
                        .layoutPriority(2)
                        // the names, with their dots, in a bubble a tooltip cannot draw
                        .onHover { inside in
                            if inside { LabelBubble.shared.show(listed.labels, owner: listed.id) }
                            else { LabelBubble.shared.hide(owner: listed.id) }
                        }
                        .onDisappear { LabelBubble.shared.hide(owner: listed.id) }
                }
            }
            .padding(.leading, 8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(state.washColor.opacity(state.needsYou ? StateTone.rowWashOpacity : 0))
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(hovering ? 0.07 : 0))
                CursorHighlight(shown: focus == .row)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { onOpen() }
        .contextMenu {
            RowMenuContent(entries: [
                .action("Open pull request", symbol: "arrow.triangle.pull", onOpen),
                .action("Copy link", symbol: "link", onCopyLink),
                .action("Show ticket \(ticket ?? "")", symbol: "ticket", enabled: ticket != nil, onTicket),
                .divider,
                .action("Approve…", symbol: "checkmark.circle", enabled: offersApproval && !approving, onApprove),
                .action(reviewMenuTitle, symbol: "sparkles", enabled: offersReview && review.offersStart, onReview),
                .action("Show the agent's findings", symbol: "list.bullet.rectangle",
                        enabled: findings != nil, onFindings),
                .action("Open the agent's log", symbol: "doc.text", enabled: review != .none && review != .starting,
                        onReviewLog),
                .action("Discard the agent review", symbol: "trash", enabled: review != .none && review != .starting,
                        destructive: true, onDiscardReview),
            ])
        }
    }
}
