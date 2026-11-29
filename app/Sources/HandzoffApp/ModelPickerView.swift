import SwiftUI
import HandzoffCore

/// Searchable model list shown in a popover from the footer button. Grouped by
/// provider with a recently-used section on top.
struct ModelPickerView: View {
    let available: [String]
    let recent: [String]
    let current: String
    /// Friendly names from the OpenCode service, `provider/id` → "Opus 5.5".
    var names: [String: String] = [:]
    let onSelect: (String) -> Void

    @UEnvironment(\.dismiss) private var dismiss
    @UState private var query = ""
    @UFocusState private var searchFocused: Bool

    private var model: ModelPickerModel {
        ModelPickerModel.build(query: query, available: available, recent: recent, names: names)
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()
            if model.isEmpty {
                emptyState
            } else {
                list
            }
        }
        .frame(width: 380, height: 340)
        .onAppear { searchFocused = true }
        .onExitCommand { dismiss() }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Search models", text: $query)
                .focused($searchFocused)
                .textFieldStyle(.plain)
                .font(.callout)
                .onSubmit { selectFirst() }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text("No models match “\(query)”")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        List {
            if !model.recent.isEmpty {
                Section("Recently used") {
                    ForEach(model.recent, id: \.self) { row($0) }
                }
            }
            ForEach(model.groups, id: \.provider) { group in
                Section(group.provider) {
                    ForEach(group.models, id: \.self) { row($0) }
                }
            }
        }
        .listStyle(.inset)
    }

    private func row(_ id: String) -> some View {
        Button {
            onSelect(id)
            dismiss()
        } label: {
            HStack(spacing: 6) {
                if let name = names[id] {
                    Text(name)
                        .font(.callout)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Text(id)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text(id)
                        .font(.system(.callout, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if id == current {
                    Image(systemName: "checkmark")
                        .font(.caption.bold())
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func selectFirst() {
        guard let first = model.firstVisible else { return }
        onSelect(first)
        dismiss()
    }
}
