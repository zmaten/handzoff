import Foundation

/// A named JQL query rendered as one board section. The list order is the
/// board order.
public struct TicketSection: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var jql: String
    public var collapsible: Bool

    public init(id: UUID = UUID(), name: String, jql: String, collapsible: Bool = true) {
        self.id = id
        self.name = name
        self.jql = jql
        self.collapsible = collapsible
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, jql, collapsible
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        jql = try container.decode(String.self, forKey: .jql)
        // sections saved before the setting existed stay collapsible
        collapsible = try container.decodeIfPresent(Bool.self, forKey: .collapsible) ?? true
    }
}

public extension TicketSection {
    /// Defaults for a fresh install: the three groups the board used to derive
    /// locally, expressed as independent JQL queries.
    static let defaults: [TicketSection] = [
        .init(name: "Current sprint",
              jql: "assignee = currentUser() AND statusCategory != Done AND sprint in openSprints()"),
        .init(name: "Started",
              jql: #"assignee = currentUser() AND statusCategory = "In Progress" AND (sprint not in openSprints() OR sprint is EMPTY)"#),
        .init(name: "Backlog",
              jql: #"assignee = currentUser() AND statusCategory = "To Do" AND (sprint not in openSprints() OR sprint is EMPTY)"#),
    ]
}
