import SwiftUI
import HandzoffCore

/// Minimal native Markdown renderer: headings, bullets, code fences, tables
/// (monospaced) and inline formatting via AttributedString(markdown:).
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
            Text(block.text)
                .font(.system(size: 9, design: .monospaced))
        case .bullet:
            HStack(alignment: .top, spacing: 6) {
                Text("•").foregroundStyle(.secondary)
                Text(inline(block.text))
            }
        case .paragraph:
            Text(inline(block.text))
        }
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

/// Shown when clicking a needs-review ticket: agent's implementation summary
/// plus the changed files per repo.
struct SummarySheetView: View {
    let ticket: Ticket
    @UEnvironmentObject var store: Store
    @UEnvironment(\.dismiss) private var dismiss
    @UState private var text = ""
    @UState private var repos: [(name: String, files: [String])] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(ticket.key)
                    .font(.headline)
                    .foregroundStyle(StateTone.attention.color)
                Text(ticket.summary)
                    .font(.callout)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !text.isEmpty {
                        MarkdownText(source: text)
                    } else {
                        Text("No summary written by the agent.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(repos, id: \.name) { repo in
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
                Spacer()
                Text("\(ticket.status)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 480, height: 440)
        .onAppear {
            let summary = store.implementationSummary(ticket)
            text = summary?.text ?? ""
            repos = summary?.repos ?? []
        }
    }
}
