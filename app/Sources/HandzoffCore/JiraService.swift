import Foundation

public enum JiraService {
    struct Response: Decodable {
        struct Issue: Decodable {
            let key: String
            let fields: Fields
        }
        struct Fields: Decodable {
            let summary: String
            let status: Status
            let statusCategory: StatusCategory?
        }
        struct Status: Decodable {
            let name: String
        }
        struct StatusCategory: Decodable {
            let name: String
        }
        let issues: [Issue]
    }

    public static func fetchTickets(config: Config, jql: String) async throws -> [Ticket] {
        tickets(from: try await search(config: config, jql: jql))
    }

    /// Free-text Jira lookup for the manual add flow. A full ticket key is
    /// matched exactly; anything else searches summaries.
    public static func searchTickets(config: Config, query: String) async throws -> [Ticket] {
        guard let jql = searchJQL(for: query) else { return [] }
        return tickets(from: try await search(config: config, jql: jql))
    }

    public static func searchJQL(for query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.range(of: #"^[A-Za-z][A-Za-z0-9_]*-\d+$"#,
                         options: .regularExpression) != nil {
            return "key = \(trimmed.uppercased())"
        }
        let escaped = trimmed
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "summary ~ \"\(escaped)*\""
    }

    /// Who the account signs in as (`/rest/api/3/myself`), for the
    /// Accounts pane's connection check. Throws a readable error otherwise.
    public static func whoAmI(_ account: TrackerAccount) async throws -> String {
        guard account.isComplete,
              let url = URL(string: "https://\(account.normalizedSite)/rest/api/3/myself") else {
            throw NSError(domain: "handzoff", code: 0,
                          userInfo: [NSLocalizedDescriptionKey: "Fill in site, email and token"])
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        let email = account.email.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = account.token.trimmingCharacters(in: .whitespacesAndNewlines)
        let auth = Data("\(email):\(token)".utf8).base64EncodedString()
        request.setValue("Basic \(auth)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let reason = status == 401 || status == 403 ? "email or token rejected" : "HTTP \(status)"
            throw NSError(domain: "handzoff", code: status,
                          userInfo: [NSLocalizedDescriptionKey: "Jira: \(reason)"])
        }
        struct Me: Decodable { let displayName: String? }
        return (try? JSONDecoder().decode(Me.self, from: data))?.displayName ?? email
    }

    private static func tickets(from decoded: Response) -> [Ticket] {
        decoded.issues.map {
            Ticket(key: $0.key,
                   summary: $0.fields.summary,
                   status: $0.fields.status.name,
                   statusCategory: $0.fields.statusCategory?.name)
        }
    }

    private static func search(config: Config, jql: String) async throws -> Response {
        if ProcessInfo.processInfo.environment["HANDZOFF_FORCE_OFFLINE"] == "1" {
            throw URLError(.notConnectedToInternet)
        }
        var components = URLComponents(string: "https://\(config.site)/rest/api/3/search/jql")!
        components.queryItems = [
            URLQueryItem(name: "jql", value: jql),
            URLQueryItem(name: "fields", value: "key,summary,status,statusCategory"),
            URLQueryItem(name: "maxResults", value: "100"),
        ]
        guard let url = components.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url, timeoutInterval: 20)
        let auth = Data("\(config.email):\(config.token)".utf8).base64EncodedString()
        request.setValue("Basic \(auth)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else {
            throw NSError(domain: "handzoff", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "Jira HTTP \(http.statusCode)"])
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}
