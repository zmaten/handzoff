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
    /// The keyboard cursor, when it is on this row: 0 = the row, 1 = its
    /// ticket chip.
    var cursor: Int?
    @UState private var hovering = ProcessInfo.processInfo.environment["HANDZOFF_SNAPSHOT_HOVER"] == "1"

    /// Under the title: what it waits for, then who wrote it and how big it is.
    private var detail: String {
        var parts = [state.label]
        if showsAuthor, !listed.author.isEmpty { parts.append(listed.author) }
        if !listed.size.isEmpty { parts.append(listed.size) }
        return parts.joined(separator: " · ")
    }

    /// "Draft" is worth a badge only when the state does not already say it.
    private var showsDraft: Bool { listed.pr.draft && state != .draft }

    var body: some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(state.color)
                .frame(width: 3, height: 28)
                .opacity(state.needsYou ? 1 : 0.35)
            Image(systemName: state.symbol)
                .font(.callout)
                .foregroundStyle(state.color)
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 0) {
                    Text(listed.reference)
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Button(action: onTicket) {
                        Text(ticket ?? "")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.18)))
                            .background(CursorHighlight(shown: cursor == 1, cornerRadius: 8))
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
                Text(listed.pr.title)
                    .font(.body)
                    .lineLimit(1)
                    .help(listed.pr.title)
                Text(detail)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(state.needsYou ? state.color : Color.secondary)
            }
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
                CursorHighlight(shown: cursor != nil)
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
            ])
        }
    }
}
