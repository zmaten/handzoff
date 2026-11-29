import Foundation

/// The models OpenCode offers, as `provider/model` references. Agent runs keep
/// their sessions in an isolated store, but the picker should match the model
/// list of the user's normal OpenCode install.
public enum OpenCodeModels {
    /// Load the user-facing OpenCode catalogue. Agent runs use isolated data,
    /// but the picker should match the normal OpenCode desktop model list.
    public static func load() -> [String] {
        guard let binary = resolveOpenCodeBinary() else { return [] }
        // fast path: the CLI. Tolerant of plain lists, tables and JSON output.
        if let models = runOpenCodeModelsCLI(binary), !models.isEmpty { return models }
        // authoritative fallback: the v2 HTTP API exposed by `opencode serve`
        return modelIDsViaServerAPI(binary)
    }

    /// Standard tool locations. The app is launched with a minimal PATH, so
    /// ProcessInfo's environment can't be trusted for resolution.
    private static let toolSearchPaths = [
        "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
    ]

    /// Known OpenCode install locations, newest first: v1 used
    /// ~/.opencode/bin, while v2 ships via Homebrew and the desktop app bundle.
    private static let opencodeBinaryCandidates: [String] = {
        let home = NSHomeDirectory()
        return [
            home + "/.opencode/bin/opencode",
            "/opt/homebrew/bin/opencode",
            "/Applications/OpenCode.app/Contents/MacOS/OpenCode",
            "/usr/local/bin/opencode",
            home + "/.local/bin/opencode",
        ]
    }()

    private static func resolveOpenCodeBinary() -> String? {
        for candidate in opencodeBinaryCandidates
            where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        for dir in toolSearchPaths {
            let candidate = "\(dir)/opencode"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    /// Environment for a helper `opencode` process: desktop server auth must be
    /// unset (it breaks non-interactive runs) and PATH must include the
    /// standard tool locations the app itself isn't launched with.
    private static func opencodeProcessEnvironment(_ base: [String: String]) -> [String: String] {
        var env = base
        env.removeValue(forKey: "OPENCODE_SERVER_PASSWORD")
        env.removeValue(forKey: "OPENCODE_SERVER_USERNAME")
        let inherited = env["PATH"] ?? ""
        env["PATH"] = (toolSearchPaths + [inherited]).joined(separator: ":")
        return env
    }

    private static func runOpenCodeModelsCLI(_ binary: String) -> [String]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["models"]
        process.environment = opencodeProcessEnvironment(ProcessInfo.processInfo.environment)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return parse(data)
    }

    /// Extract model references (`provider/model`) from `opencode models`
    /// output regardless of shape. Accepts a plain list, an aligned table
    /// (id in the first column) and a JSON document.
    public static func parse(_ data: Data) -> [String] {
        guard let raw = String(data: data, encoding: .utf8), !raw.isEmpty else { return [] }

        if let json = parseModelReferencesFromJSON(raw) { return json }

        // strip ANSI colour codes, then take the first provider/model token per
        // line — this skips table headers, rules and description columns
        let clean = raw.replacingOccurrences(
            of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
        let id = "[A-Za-z0-9][A-Za-z0-9._-]*\\/[A-Za-z0-9][A-Za-z0-9._-]*"
        guard let leadingToken = try? NSRegularExpression(pattern: "^" + id) else { return [] }

        var result: [String] = []
        var seen = Set<String>()
        for line in clean.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = String(line).trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            // only a match starting the line counts — otherwise a description
            // column that happens to mention a model would win
            guard let found = leadingToken.firstMatch(
                    in: trimmed,
                    range: NSRange(trimmed.startIndex..., in: trimmed)),
                  let range = Range(found.range, in: trimmed) else { continue }
            let model = String(trimmed[range])
            if seen.insert(model).inserted { result.append(model) }
        }
        return result
    }

    private static func parseModelReferencesFromJSON(_ raw: String) -> [String]? {
        guard let data = raw.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else { return nil }

        func isModelID(_ value: String) -> Bool {
            // "provider/model" — no whitespace, one slash, non-empty sides
            let parts = value.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            return parts.count == 2
                && !parts[0].contains(where: \.isWhitespace)
                && !parts[1].contains(where: \.isWhitespace)
        }

        var found: [String] = []
        var seen = Set<String>()
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                // shapes with an explicit id field carry the model reference
                if let id = dict["id"] as? String, isModelID(id), seen.insert(id).inserted {
                    found.append(id)
                    return
                }
                dict.values.forEach(walk)
            } else if let array = node as? [Any] {
                array.forEach(walk)
            } else if let string = node as? String, isModelID(string),
                      seen.insert(string).inserted {
                found.append(string)
            }
        }
        walk(root)
        return found.isEmpty ? nil : found
    }

    /// Fallback that doesn't depend on CLI text format: start a short-lived
    /// `opencode serve` and read the v2 `/config/providers` endpoint, which
    /// returns configured providers each with a `models` map.
    private static func modelIDsViaServerAPI(_ binary: String) -> [String] {
        let port = 45711
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["serve", "--hostname=127.0.0.1", "--port=\(port)"]
        process.environment = opencodeProcessEnvironment(ProcessInfo.processInfo.environment)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        guard (try? process.run()) != nil else { return [] }
        defer {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }

        // the server prints "opencode server listening on http://127.0.0.1:PORT"
        let handle = pipe.fileHandleForReading
        var buffer = Data()
        let deadline = Date().addingTimeInterval(20)
        var baseURL: String?
        while Date() < deadline {
            let chunk = handle.availableData
            if chunk.isEmpty && !process.isRunning { break }
            if !chunk.isEmpty {
                buffer.append(chunk)
                if let text = String(data: buffer, encoding: .utf8),
                   let match = text.range(
                       of: "opencode server listening on (https?://[^\\s]+)",
                       options: .regularExpression) {
                    let token = text[match].split(separator: " ").last.map(String.init) ?? ""
                    if let url = URL(string: token) {
                        baseURL = url.absoluteString
                        break
                    }
                }
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard let baseURL else { return [] }

        var components = URLComponents(string: baseURL + "/config/providers")
        components?.queryItems = [URLQueryItem(name: "directory", value: NSHomeDirectory())]
        guard let url = components?.url,
              let data = try? Data(contentsOf: url) else { return [] }

        struct Provider: Decodable {
            struct Model: Decodable { let id: String }
            let id: String
            let models: [String: Model]
        }
        guard let providers = try? JSONDecoder().decode([Provider].self, from: data) else { return [] }
        var result: [String] = []
        var seen = Set<String>()
        for provider in providers where !provider.id.isEmpty {
            for key in provider.models.keys {
                let reference = "\(provider.id)/\(key)"
                if seen.insert(reference).inserted { result.append(reference) }
            }
        }
        return result
    }
}
