import Foundation

public enum ErrorPhase: String, Codable {
    case analysis
    case implementation
    case testing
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
        errorPhase = try container.decodeIfPresent(ErrorPhase.self, forKey: .errorPhase)
        errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
    }

    enum CodingKeys: String, CodingKey { case pid, exit, files, mode, paused, waiting, testResult, errorPhase, errorMessage }
}

/// `ps -o comm=` of an agent's recorded pid: opencode itself, or the zsh
/// wrapper that runs before it (test stack start-up).
public func isAgentProcess(_ comm: String) -> Bool {
    let name = comm.lowercased()
    return name.contains("opencode") || (name as NSString).lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "-")) == "zsh"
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
    /// (opencode has not started yet), so a zsh process counts as well.
    public static func classify(entries: [String: AgentEntry]) -> (live: Set<String>, failed: Set<String>) {
        guard !entries.isEmpty else { return ([], []) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-o", "pid=,comm=", "-p", entries.values.map { "\($0.pid)" }.joined(separator: ",")]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        var alive: Set<Int> = []
        if (try? process.run()) != nil {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            for line in (String(data: data, encoding: .utf8) ?? "").split(separator: "\n") {
                let parts = line.split(separator: " ", maxSplits: 1)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, let pid = Int(parts[0]),
                   isAgentProcess(parts[1]) {
                    alive.insert(pid)
                }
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
