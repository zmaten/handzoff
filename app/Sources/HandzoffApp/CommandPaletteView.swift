import SwiftUI
import HandzoffCore

/// Cmd+K quick switcher and command launcher.
struct CommandPaletteView: View {
    @UEnvironmentObject var store: Store
    @UEnvironment(\.dismiss) private var dismiss
    @UState private var query = ""
    @UState private var selectedKey: String?
    @FocusState private var searchFocused: Bool

    private var tickets: [Ticket] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let all = store.visibleTickets
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.key.localizedCaseInsensitiveContains(q)
                || $0.summary.localizedCaseInsensitiveContains(q)
        }
    }

    private var selected: Ticket? {
        guard let selectedKey else { return nil }
        return tickets.first { $0.key == selectedKey }
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Jump to a ticket…", text: $query)
                .textFieldStyle(.plain)
                .font(.title3)
                .padding(12)
                .focused($searchFocused)
                .onSubmit {
                    if let first = tickets.first { selectedKey = first.key }
                }
            Divider()
            List(selection: $selectedKey) {
                ForEach(tickets) { ticket in
                    HStack(spacing: 8) {
                        Text(ticket.key)
                            .font(.caption.bold())
                            .frame(width: 78, alignment: .leading)
                        Text(ticket.summary)
                            .font(.callout)
                            .lineLimit(1)
                        Spacer()
                        Text(store.state(for: ticket).label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .tag(ticket.key)
                }
            }
            .listStyle(.plain)
            Divider()
            HStack(spacing: 10) {
                Button("Analyze") { act(.analyze) }
                    .disabled(selected == nil)
                Button("Implement") { act(.implement) }
                    .disabled(selected == nil)
                Button("Test") { act(.test) }
                    .disabled(selected == nil)
                Button("Settle") { act(.settle) }
                    .disabled(selected == nil)
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .controlSize(.small)
            .padding(10)
        }
        .frame(width: 460, height: 420)
        .onAppear {
            selectedKey = tickets.first?.key
            searchFocused = true
        }
    }

    private enum Action {
        case analyze, implement, test, settle
    }

    private func act(_ action: Action) {
        guard let ticket = selected else { return }
        switch action {
        case .analyze: store.startAnalyze(ticket)
        case .implement: store.startImplement(ticket)
        case .test: store.startTest(ticket)
        case .settle: store.toggleSettled(ticket)
        }
        dismiss()
    }
}
