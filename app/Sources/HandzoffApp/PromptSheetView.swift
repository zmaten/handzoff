import SwiftUI
import HandzoffCore

/// Starts a fresh agent session with a user-written prompt, in the ticket's
/// existing worktree.
struct PromptSheetView: View {
    let ticket: Ticket
    @UEnvironmentObject var store: Store
    @UEnvironment(\.dismiss) private var dismiss
    @UState private var prompt = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "text.bubble")
                    .foregroundStyle(.secondary)
                Text(ticket.key)
                    .font(.headline)
                Text(ticket.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
            }
            Divider()
            HStack {
                Text("Tell the agent what to do. This starts a new session in the ticket worktree.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if !store.promptTemplates.isEmpty {
                    Menu("Templates") {
                        ForEach(Array(store.promptTemplates.enumerated()), id: \.offset) { item in
                            Button(item.element) { prompt = item.element }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .font(.caption)
                }
            }
            ZStack(alignment: .topLeading) {
                if prompt.isEmpty {
                    Text("e.g. Review the failing test and fix the root cause…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $prompt)
                    .font(.callout)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 6)
                        .fill(Color.secondary.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.2)))
            }
            .frame(minHeight: 150)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Start") {
                    store.startPrompt(ticket, prompt: prompt)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(16)
        .frame(width: 520, height: 340)
    }
}
