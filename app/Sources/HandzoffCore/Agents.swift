import Foundation

public enum ErrorPhase: String, Codable {
    case analysis
    case implementation
    case testing
    /// An agent review of someone else's pull request.
    case review
}

/// Workflow state of a ticket — the single source of truth used for row
/// rendering, sorting and progress fill. Kept free of any UI dependency so the
/// state machine can be unit-tested.
public enum TicketState: Int, CaseIterable {
    case settled = 0
    case failed = 1
    case inconclusive = 2
    case needsInput = 3
    case needsReview = 4
    case implementing = 5
    case testing = 6
    case analyzed = 7
    case analyzing = 8
    case paused = 9
    case new = 10
    case tested = 11
    case idle = 12
    /// A pull request is open and waiting on someone else: checks or reviewers.
    case inReview = 13
    /// A reviewer asked for changes, left a comment, or approved: your move.
    case prFeedback = 14
    /// Checks fail or the branch conflicts with its base.
    case prFailing = 15

    public var label: String {
        switch self {
        case .settled: return "settled"
        case .failed: return "failed"
        case .inconclusive: return "verification inconclusive"
        case .needsInput: return "needs input"
        case .needsReview: return "needs review"
        case .implementing: return "implementing"
        case .testing: return "testing"
        case .analyzing: return "analyzing"
        case .paused: return "paused"
        case .new: return "new"
        case .analyzed: return "analyzed"
        case .tested: return "tested"
        case .idle: return "queued"
        case .inReview: return "in review"
        case .prFeedback: return "pull request needs you"
        case .prFailing: return "pull request blocked"
        }
    }
}

/// A question an agent asked mid-run (written to `<KEY>-question.json` in the
/// worktree, then surfaced by the app). Mirrors opencode's native QuestionInfo
/// shape so the same payload could later be answered through its server API.
public struct AgentQuestion: Codable, Equatable {
    public struct Option: Codable, Equatable {
        public let label: String
        public let description: String
        public init(label: String, description: String) {
            self.label = label
            self.description = description
        }
    }

    public let header: String
    public let question: String
    public let options: [Option]
    public let multiple: Bool?
    public let custom: Bool?

    public init(header: String, question: String, options: [Option],
                multiple: Bool? = nil, custom: Bool? = nil) {
        self.header = header
        self.question = question
        self.options = options
        self.multiple = multiple
        self.custom = custom
    }

    public var allowsMultiple: Bool { multiple ?? false }
    public var allowsCustom: Bool { custom ?? true }

    public static func load(from path: String) -> AgentQuestion? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONDecoder().decode(AgentQuestion.self, from: data)
    }
}


public struct AgentEntry: Decodable, Equatable {
    public let pid: Int
    public let exit: Int?
    public let files: Int?
    public let mode: String?
    public let paused: Bool?
    public let waiting: Bool?
    public let testResult: String?
    public var errorPhase: ErrorPhase?
    public var errorMessage: String?

    public init(pid: Int, exit: Int?, files: Int?, mode: String? = nil, paused: Bool? = nil, waiting: Bool? = nil, testResult: String? = nil, errorPhase: ErrorPhase? = nil, errorMessage: String? = nil) {
        self.pid = pid
        self.exit = exit
        self.files = files
        self.mode = mode
        self.paused = paused
        self.waiting = waiting
        self.testResult = testResult
        self.errorPhase = errorPhase
        self.errorMessage = errorMessage
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pid = try container.decode(Int.self, forKey: .pid)
        exit = try container.decodeIfPresent(Int.self, forKey: .exit)
        files = try container.decodeIfPresent(Int.self, forKey: .files)
        mode = try container.decodeIfPresent(String.self, forKey: .mode)
        paused = try container.decodeIfPresent(Bool.self, forKey: .paused)
        waiting = try container.decodeIfPresent(Bool.self, forKey: .waiting)
        testResult = try container.decodeIfPresent(String.self, forKey: .testResult)
        // a phase a newer engine names must not cost the app the whole file
        errorPhase = try? container.decodeIfPresent(ErrorPhase.self, forKey: .errorPhase)
        errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
    }

    enum CodingKeys: String, CodingKey { case pid, exit, files, mode, paused, waiting, testResult, errorPhase, errorMessage }
}

/// Whether the process behind an agent's recorded pid is that agent:
/// opencode itself (`comm`), or the engine's zsh wrapper that holds the pid
/// while a test stack starts. A recycled pid can land on any shell, so the
/// wrapper must also name the ticket among its arguments (`handzoff test KEY`).
public func isAgentProcess(_ comm: String, arguments: String = "", key: String = "") -> Bool {
    let name = comm.lowercased()
    if name.contains("opencode") { return true }
    let shell = (name as NSString).lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "-")) == "zsh"
    return shell && !key.isEmpty && arguments.split(separator: " ").contains { $0 == key }
}

public struct AgentsFile: Equatable {
    public init() {}
    public init(entries: [String: AgentEntry]) { self.entries = entries }
    public var entries: [String: AgentEntry] = [:]

    public static func load(from dir: String) -> AgentsFile {
        guard let data = FileManager.default.contents(atPath: dir + "/agents.json") else { return .init() }
        if let decoded = try? JSONDecoder().decode([String: AgentEntry].self, from: data) {
            return .init(entries: decoded)
        }
        return .init()
    }

    /// One `ps` invocation classifies every agent: liveness + failure.
    /// PIDs get recycled by macOS, so a bare kill(pid, 0) can report a long-dead
    /// agent as alive — hence the "is it really opencode?" check on the result.
    /// While a test stack starts, the recorded pid is the engine's zsh wrapper
    /// (opencode has not started yet); a second `ps` reads the arguments of
    /// such shells, which must name the ticket.
    public static func classify(entries: [String: AgentEntry]) -> (live: Set<String>, failed: Set<String>) {
        guard !entries.isEmpty else { return ([], []) }
        var alive: Set<Int> = []
        var shells: [Int: String] = [:]
        for (pid, comm) in ps(["-o", "pid=,comm="], pids: entries.values.map(\.pid)) {
            if isAgentProcess(comm) {
                alive.insert(pid)
            } else if comm.hasSuffix("zsh") {
                shells[pid] = comm
            }
        }
        if !shells.isEmpty {
            // a zsh counts only when it is the wrapper of the ticket it is recorded for
            let keys = Dictionary(entries.map { ($0.value.pid, $0.key) }, uniquingKeysWith: { a, _ in a })
            for (pid, arguments) in ps(["-o", "pid=,args="], pids: Array(shells.keys))
            where isAgentProcess(shells[pid] ?? "", arguments: arguments, key: keys[pid] ?? "") {
                alive.insert(pid)
            }
        }

        var live: Set<String> = []
        var failed: Set<String> = []
        for (key, entry) in entries {
            let aliveNow = alive.contains(entry.pid)
            switch entry.exit {
            case .none where aliveNow:
                live.insert(key)
            case .some(let code) where code != 0 && !aliveNow:
                failed.insert(key)
            default:
                break
            }
        }
        return (live, failed)
    }

    /// `ps <fields> -p <pids>` as pid → the rest of the line.
    private static func ps(_ fields: [String], pids: [Int]) -> [Int: String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = fields + ["-p", pids.map(String.init).joined(separator: ",")]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        var result: [Int: String] = [:]
        for line in (String(data: data, encoding: .utf8) ?? "").split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
            if parts.count == 2, let pid = Int(parts[0]) {
                result[pid] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return result
    }
}

/// Outcome of the engine's last invocation (`state/script-status.json`, written
/// by the script's EXIT trap). A non-zero exit is surfaced in the panel.
public struct ScriptStatus: Decodable, Equatable, Sendable {
    public let ts: Int
    public let exit: Int
    public let error: String

    public init(ts: Int, exit: Int, error: String) {
        self.ts = ts; self.exit = exit; self.error = error
    }
}
