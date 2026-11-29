import SwiftUI
import HandzoffCore

/// Shown when an agent has stopped to ask a question. The agent writes
/// `<KEY>-question.json` in its worktree; the script surfaces it in the context
/// dir and the app renders it here. Answering resumes the agent's session.
struct QuestionSheetView: View {
    let ticket: Ticket
    @UEnvironmentObject var store: Store
    @UEnvironment(\.dismiss) private var dismiss
    @UState private var question: AgentQuestion?
    @UState private var selected: Set<String> = []
    @UState private var customText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "questionmark.bubble.fill")
                    .foregroundStyle(StateTone.attention.color)
                Text(ticket.key)
                    .font(.headline)
                Text(ticket.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            Divider()
            if let q = question {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(q.header)
                            .font(.subheadline.bold())
                            .foregroundStyle(.secondary)
                        MarkdownText(source: q.question)
                        ForEach(q.options, id: \.label) { option in
                            let isSelected = selected.contains(option.label)
                            Button {
                                choose(option.label, q)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Image(systemName: isSelected
                                              ? "checkmark.circle.fill" : "circle")
                                        Text(option.label)
                                            .bold()
                                            .fixedSize(horizontal: false, vertical: true)
                                            .multilineTextAlignment(.leading)
                                    }
                                    Text(option.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .multilineTextAlignment(.leading)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(Color.secondary.opacity(isSelected ? 0.18 : 0.10))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(isSelected ? Color.accentColor : Color.clear,
                                                lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if q.allowsMultiple, !q.options.isEmpty {
                    HStack {
                        Spacer()
                        Button("Submit selection") {
                            answer(selected.sorted().joined(separator: ", "))
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(selected.isEmpty)
                    }
                }
                if q.allowsCustom {
                    Divider()
                    HStack {
                        TextField("Type your own answer…", text: $customText, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1...4)
                        Button("Send") { answer(customText) }
                            .buttonStyle(.borderedProminent)
                            .disabled(customText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } else {
                Text("This question is no longer pending.")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 540, height: 520)
        .onAppear { question = store.pendingQuestion(ticket.key) }
    }

    private func choose(_ label: String, _ q: AgentQuestion) {
        if q.allowsMultiple {
            if selected.contains(label) { selected.remove(label) } else { selected.insert(label) }
        } else {
            answer(label)
        }
    }

    private func answer(_ text: String) {
        store.answerQuestion(ticket, answer: text)
        dismiss()
    }
}
