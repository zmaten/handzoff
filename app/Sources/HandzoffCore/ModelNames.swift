import Foundation

/// Friendly model names ("Opus 5.5") from the OpenCode background service —
/// the names the OpenCode desktop app shows. `opencode models` prints ids only,
/// and short aliases such as `claude-agent/opus` don't say which model they
/// currently point to.
public enum ModelNames {
    /// Where to reach the running OpenCode service.
    public struct Service: Equatable, Sendable {
        public let url: URL
        public let password: String
        public init(url: URL, password: String) { self.url = url; self.password = password }
    }

    /// Reads the service location from OpenCode's state file
    /// (`~/.local/state/opencode/service.json`: url, password). The password
    /// falls back to `~/.config/opencode/service.json`.
    public static func service(stateFile: Data?, configFile: Data?) -> Service? {
        func object(_ data: Data?) -> [String: Any]? {
            data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        guard let state = object(stateFile),
              let urlString = state["url"] as? String, let url = URL(string: urlString),
              let host = url.host, host == "127.0.0.1" || host == "localhost",
              let password = (state["password"] as? String) ?? (object(configFile)?["password"] as? String),
              !password.isEmpty
        else { return nil }
        return Service(url: url, password: password)
    }

    public static func service(home: String = NSHomeDirectory()) -> Service? {
        service(stateFile: FileManager.default.contents(atPath: home + "/.local/state/opencode/service.json"),
                configFile: FileManager.default.contents(atPath: home + "/.config/opencode/service.json"))
    }

    /// Parses the service's `/api/model` response into `provider/id` → name.
    /// Names that only repeat the id add nothing and are left out.
    public static func parse(_ data: Data) -> [String: String] {
        guard let root = try? JSONSerialization.jsonObject(with: data),
              let models = ((root as? [String: Any])?["data"] ?? root) as? [[String: Any]]
        else { return [:] }
        var names: [String: String] = [:]
        for model in models {
            guard let provider = model["providerID"] as? String,
                  let id = model["id"] as? String,
                  let name = (model["name"] as? String)?.trimmingCharacters(in: .whitespaces),
                  !name.isEmpty, name.caseInsensitiveCompare(id) != .orderedSame
            else { continue }
            names[provider + "/" + id] = name
        }
        return names
    }

    /// Fetches the names; empty when the service is not running.
    public static func fetch(from service: Service, timeout: TimeInterval = 3) async -> [String: String] {
        var request = URLRequest(url: service.url.appendingPathComponent("api/model"), timeoutInterval: timeout)
        let auth = Data("opencode:\(service.password)".utf8).base64EncodedString()
        request.setValue("Basic \(auth)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return [:] }
        return parse(data)
    }
}
