import Foundation

/// One provider's matching models.
public struct ModelPickerGroup: Equatable {
    public let provider: String
    public let models: [String]
    public init(provider: String, models: [String]) {
        self.provider = provider
        self.models = models
    }
}

/// What the model picker should render for a given query. Pure data so the
/// filtering and grouping rules stay unit-testable.
public struct ModelPickerModel: Equatable {
    /// Recently used models matching the query, most recent first. Models that
    /// are no longer available are dropped. Excluded from `groups` so no model
    /// appears twice.
    public let recent: [String]
    /// Provider groups matching the query, ordered by provider. Models inside a
    /// group are ordered alphabetically.
    public let groups: [ModelPickerGroup]

    public init(recent: [String], groups: [ModelPickerGroup]) {
        self.recent = recent
        self.groups = groups
    }

    /// Footer label for a model id: the model part without its provider
    /// prefix (`opencode-go/deepseek-v4.1-flash` → `deepseek-v4.1-flash`).
    /// Nested ids keep everything after the provider.
    public static func displayName(_ model: String) -> String {
        let parts = model.split(separator: "/", maxSplits: 1)
        return parts.count == 2 ? String(parts[1]) : model
    }

    public var isEmpty: Bool { recent.isEmpty && groups.isEmpty }

    /// The model a bare Return should pick: top of the recents, else the first
    /// model of the first group.
    public var firstVisible: String? { recent.first ?? groups.first?.models.first }

    public static func build(query: String,
                             available: [String],
                             recent: [String],
                             current: String? = nil,
                             names: [String: String] = [:],
                             recentLimit: Int = 5) -> ModelPickerModel {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        func provider(of model: String) -> String {
            model.split(separator: "/", maxSplits: 1).first.map(String.init) ?? model
        }
        func matches(_ model: String) -> Bool {
            guard !needle.isEmpty else { return true }
            if model.lowercased().contains(needle) { return true }
            // friendly names ("opus 5.5") are searchable too
            if names[model]?.lowercased().contains(needle) == true { return true }
            // typing a provider name ("copilot") should surface every model
            // under that provider, even when the model part doesn't match
            return provider(of: model).lowercased().contains(needle)
        }

        let matching = available.filter(matches)
        let matchingSet = Set(matching)

        // dedupe preserving order — the stored list may contain repeats
        var seenRecents = Set<String>()
        let visibleRecent = recent
            .filter { matchingSet.contains($0) }
            .filter { seenRecents.insert($0).inserted }
            .prefix(recentLimit)
        let recentSet = Set(visibleRecent)

        var byProvider: [String: [String]] = [:]
        for model in matching where !recentSet.contains(model) {
            byProvider[provider(of: model), default: []].append(model)
        }
        let groups = byProvider.keys.sorted().map {
            ModelPickerGroup(provider: $0, models: byProvider[$0]!.sorted())
        }
        return ModelPickerModel(recent: Array(visibleRecent), groups: groups)
    }
}
