import Foundation
import HandzoffCore

// Minimal assertion harness — no Swift Testing dependency. Prints PASS/FAIL per
// check and exits non-zero on any failure. Run via ./test.sh.
// Single-threaded test harness — the mutable counters are safe by construction,
// so we opt out of Swift 6's concurrency checks for them.
final class T {
    nonisolated(unsafe) static var failures = 0
    nonisolated(unsafe) static var passed = 0
}

func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
    if condition {
        T.passed += 1
    } else {
        T.failures += 1
        print("FAIL: \(name) (\(file):\(line))")
    }
}

func checkEqual<T: Equatable>(_ a: T, _ b: T, _ name: String, file: String = #file, line: Int = #line) {
    check(a == b, "\(name): \(a) == \(b)", file: file, line: line)
}

// ---- Config tests ----
func testConfig() {
    checkEqual(Config.expand("https://${JIRA_DOMAIN}", vars: ["JIRA_DOMAIN": "example.atlassian.net"]),
               "https://example.atlassian.net", "expand ${VAR}")
    checkEqual(Config.expand("${JIRA_CREDS_FILE:-$HOME/src/x}", vars: [:]),
               NSHomeDirectory() + "/src/x", "expand ${VAR:-default}")
    checkEqual(Config.expand("${A:-fallback}", vars: ["A": "real"]), "real", "fallback only when unset")
    checkEqual(Config.expand("$HOME/state"), NSHomeDirectory() + "/state", "expand plain $HOME")
    checkEqual(Config.expand("~/x"), NSHomeDirectory() + "/x", "expand tilde")

    // regression: self-referential value must not loop forever
    let selfRef = Config.expand("${JIRA_CREDS_FILE:-$HOME/def}",
                                vars: ["JIRA_CREDS_FILE": "${JIRA_CREDS_FILE:-$HOME/def}"])
    check(!selfRef.isEmpty, "no infinite loop on self-reference")

    // repo list splitting + missing dir drop
    var c = Config()
    let existing = NSTemporaryDirectory() + "handzoff-test-repo-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: existing, withIntermediateDirectories: true)
    c.repoMap["P1"] = "\(existing),/definitely/not/here"
    let repos = c.repos(for: "P1-123")
    checkEqual(repos.first, existing, "repo list first")
    checkEqual(repos.count, 1, "missing dir dropped")
    try? FileManager.default.removeItem(atPath: existing)

    // root-relative repo names resolve against workspaceRoot
    var c2 = Config()
    let root = NSTemporaryDirectory() + "handzoff-test-root-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: root + "/MyRepo", withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root) }
    c2.workspaceRoot = root
    c2.repoMap["P1"] = "MyRepo,MissingDir"
    let repos2 = c2.repos(for: "P1-1")
    checkEqual(repos2.first, root + "/MyRepo", "root-relative resolved")
    checkEqual(repos2.count, 1, "root-relative missing dropped")
}

// ---- TicketState tests ----
func testTicketState() {
    // hue is the tone: who must act next, never the individual stage
    checkEqual(TicketState.failed.tone, .error, "failed is the error tone")
    checkEqual(TicketState.inconclusive.tone, .warning, "inconclusive is the warning tone")
    checkEqual(TicketState.needsInput.tone, .attention, "needsInput is attention")
    checkEqual(TicketState.needsReview.tone, .attention, "needsReview is attention")
    checkEqual(TicketState.analyzing.tone, .running, "analyzing is running")
    checkEqual(TicketState.implementing.tone, .running, "implementing is running")
    checkEqual(TicketState.testing.tone, .running, "testing is running")
    checkEqual(TicketState.analyzed.tone, .attention, "analyzed is attention: parked on you")
    checkEqual(TicketState.paused.tone, .attention, "paused is attention: you must resume it")
    checkEqual(TicketState.new.tone, .queued, "new is queued")
    checkEqual(TicketState.idle.tone, .queued, "queued is queued")
    checkEqual(TicketState.tested.tone, .complete, "tested is complete")
    checkEqual(TicketState.settled.tone, .complete, "settled is complete")

    // the meter's phase segments follow the pipeline position
    checkEqual(PhaseSegments(progress: TicketState.progress(for: .idle)), PhaseSegments(done: 0, active: nil), "idle: no segment")
    checkEqual(PhaseSegments(progress: TicketState.progress(for: .analyzing)), PhaseSegments(done: 0, active: 0), "analyzing: analyse running")
    checkEqual(PhaseSegments(progress: TicketState.progress(for: .analyzed)), PhaseSegments(done: 1, active: nil), "analyzed: analyse done")
    checkEqual(PhaseSegments(progress: TicketState.progress(for: .implementing)), PhaseSegments(done: 1, active: 1), "implementing")
    checkEqual(PhaseSegments(progress: TicketState.progress(for: .needsReview)), PhaseSegments(done: 2, active: nil), "review: two done")
    checkEqual(PhaseSegments(progress: TicketState.progress(for: .testing)), PhaseSegments(done: 2, active: 2), "testing")
    checkEqual(PhaseSegments(progress: TicketState.progress(for: .tested)), PhaseSegments(done: 3, active: nil), "tested: all done")
    checkEqual(PhaseSegments(progress: TicketState.progress(for: .failed, phase: .analysis)), PhaseSegments(done: 0, active: 0), "failed in analysis")
    checkEqual(PhaseSegments(progress: TicketState.progress(for: .paused, mode: "test")), PhaseSegments(done: 2, active: 2), "paused in testing")

    // every state belongs to exactly one tone, and every tone is used
    let tones = TicketState.allCases.map(\.tone)
    checkEqual(tones.count, TicketState.allCases.count, "every state has a tone")
    checkEqual(Set(tones), Set(StateTone.allCases), "every tone is used")
    checkEqual(tones.filter { $0 == .error }.count, 2, "two error tone states")
    checkEqual(tones.filter { $0 == .warning }.count, 1, "one warning tone state")
    checkEqual(tones.filter { $0 == .attention }.count, 5, "five attention states")
    checkEqual(tones.filter { $0 == .running }.count, 3, "three running states")
    checkEqual(tones.filter { $0 == .queued }.count, 2, "two queued states")
    checkEqual(tones.filter { $0 == .complete }.count, 3, "three complete states")
    checkEqual(TicketState.prFailing.tone, .error, "failing checks are an error")
    checkEqual(TicketState.prFeedback.tone, .attention, "review feedback is attention")
    checkEqual(TicketState.inReview.tone, .complete, "an open pull request waits on others")

    // queued means nothing has started, so it can never sit past the origin —
    // a grey row on the board always has an empty pipeline
    for st in TicketState.allCases where st.tone == .queued {
        checkEqual(TicketState.progress(for: st), 0, "queued states sit at position zero")
    }

    // the call-to-action block is exactly the error/attention tones, and every
    // member of it sorts above every row that does not need a human
    for st in TicketState.allCases {
        checkEqual(st.needsYou, st.tone == .error || st.tone == .warning || st.tone == .attention,
                   "needsYou matches the tone table: \(st.label)")
    }
    let actionRanks = TicketState.allCases.filter { $0.needsYou }.map(\.displayRank)
    let restRanks = TicketState.allCases.filter { !$0.needsYou }.map(\.displayRank)
    checkEqual(actionRanks.max()! < restRanks.min()!, true,
               "every call-to-action row ranks above every pipeline row")

    // exact board order inside a group
    let board = TicketState.allCases.sorted { $0.displayRank < $1.displayRank }
    checkEqual(board, [.failed, .prFailing, .inconclusive, .needsInput, .prFeedback, .needsReview,
                       .analyzed, .paused, .inReview, .tested, .testing, .implementing, .analyzing,
                       .new, .idle, .settled],
               "board order: needs-you block, then the pipeline backwards")

    // the progress line reports pipeline position, monotonically
    let pipeline: [TicketState] = [.new, .analyzing, .analyzed, .implementing,
                                   .needsReview, .testing, .tested]
    let positions = pipeline.map { TicketState.progress(for: $0) }
    checkEqual(positions, [0, 0.25, 0.4, 0.55, 0.7, 0.85, 1.0], "pipeline positions")
    for i in 1..<positions.count {
        check(positions[i] > positions[i - 1], "position increases along the pipeline")
    }
    checkEqual(TicketState.progress(for: .idle), 0, "queued has no progress")
    checkEqual(TicketState.progress(for: .settled), 0, "settled has no progress line")

    // interrupted runs sit where they stopped, not at a fixed 75%/100%
    checkEqual(TicketState.progress(for: .paused, mode: "analyze"), 0.25, "paused in analysis")
    checkEqual(TicketState.progress(for: .paused, mode: "test"), 0.85, "paused in testing")
    checkEqual(TicketState.progress(for: .paused, mode: nil), 0.55, "paused falls back to implementation")
    checkEqual(TicketState.progress(for: .needsInput, mode: "analyze"), 0.25, "question in analysis")
    checkEqual(TicketState.progress(for: .failed, mode: "implement", phase: .analysis), 0.25, "failed during analysis")
    checkEqual(TicketState.progress(for: .failed, mode: "test", phase: .testing), 0.85, "failed during testing")
    checkEqual(TicketState.progress(for: .failed, mode: "test", phase: nil), 0.85, "failed falls back to its mode")

    checkEqual(TicketState.needsReview.label, "needs review", "label needs review")
    checkEqual(TicketState.needsInput.label, "needs input", "label needs input")
    checkEqual(TicketState.tested.label, "tested", "label tested")
    checkEqual(TicketState.failed.label, "failed", "label failed")

    check(TicketState.failed.rawValue < TicketState.needsInput.rawValue, "sort: failed < needsInput")
    check(TicketState.needsInput.rawValue < TicketState.needsReview.rawValue, "sort: needsInput < needsReview")

    check(TicketState.failed.rawValue < TicketState.needsReview.rawValue, "sort: failed < needsReview")
    check(TicketState.needsReview.rawValue < TicketState.implementing.rawValue, "sort: needsReview < implementing")
    check(TicketState.implementing.rawValue < TicketState.testing.rawValue, "sort: implementing < testing")
    check(TicketState.testing.rawValue < TicketState.analyzed.rawValue, "sort: testing < analyzed")
    check(TicketState.implementing.rawValue < TicketState.analyzed.rawValue, "sort: implementing < analyzed")
    check(TicketState.analyzed.rawValue < TicketState.analyzing.rawValue, "sort: analyzed < analyzing")
    check(TicketState.analyzing.rawValue < TicketState.paused.rawValue, "sort: analyzing < paused")
    check(TicketState.paused.rawValue < TicketState.new.rawValue, "sort: paused < new")
    check(TicketState.new.rawValue < TicketState.idle.rawValue, "sort: new < idle")
    check(TicketState.new.rawValue < TicketState.tested.rawValue, "sort: new < tested")
    check(TicketState.tested.rawValue < TicketState.idle.rawValue, "sort: tested < idle")
}

// ---- AgentsFile decode tests ----
private func writeTemp(_ json: String) -> String {
    let dir = NSTemporaryDirectory() + "handzoff-agents-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try! json.write(toFile: dir + "/agents.json", atomically: true, encoding: .utf8)
    return dir
}

func testAgentsDecode() {
    let v2 = writeTemp("""
    {"ABC-1": {"pid": 10, "exit": null, "files": 0, "mode": "analyze",
               "paused": false, "errorPhase": null, "errorMessage": null},
     "ABC-2": {"pid": 11, "exit": 1, "files": 0, "mode": "implement",
               "errorPhase": "implementation", "errorMessage": "boom"}}
    """)
    defer { try? FileManager.default.removeItem(atPath: v2) }
    let file = AgentsFile.load(from: v2)
    checkEqual(file.entries.count, 2, "v2 decode count")
    checkEqual(file.entries["ABC-1"]?.mode, "analyze", "v2 mode")
    checkEqual(file.entries["ABC-2"]?.errorPhase, .implementation, "v2 errorPhase")
    checkEqual(file.entries["ABC-2"]?.errorMessage, "boom", "v2 errorMessage")

    let partial = writeTemp(#"{"ABC-1": {"pid": 5}}"#)
    defer { try? FileManager.default.removeItem(atPath: partial) }
    let p = AgentsFile.load(from: partial)
    check(p.entries["ABC-1"]?.exit == nil, "partial exit nil")

    let missing = NSTemporaryDirectory() + "handzoff-noagents-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: missing) }
    check(AgentsFile.load(from: missing).entries.isEmpty, "missing file empty")
}

// ---- AgentQuestion decode tests ----
func testQuestion() {
    let json = """
    {"header":"Pick a direction","question":"Do A or B?",
     "options":[{"label":"A","description":"do a"},{"label":"B","description":"do b"}],
     "multiple":true,"custom":true}
    """
    let dir = NSTemporaryDirectory() + "handzoff-q-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let path = dir + "/ABC-1-question.json"
    try! json.write(toFile: path, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: dir) }

    let q = AgentQuestion.load(from: path)
    check(q != nil, "question decodes")
    checkEqual(q?.header, "Pick a direction", "question header")
    checkEqual(q?.question, "Do A or B?", "question text")
    checkEqual(q?.options.count, 2, "question option count")
    checkEqual(q?.options.first?.label, "A", "question option label")
    checkEqual(q?.options.first?.description, "do a", "question option description")
    checkEqual(q?.allowsMultiple, true, "question multiple")
    checkEqual(q?.allowsCustom, true, "question custom")
    check(AgentQuestion.load(from: dir + "/nope.json") == nil, "missing question nil")

    // waiting flag decodes and defaults to nil for older entries
    let w = writeTemp(#"{"ABC-1":{"pid":1,"exit":0,"files":0,"waiting":true}}"#)
    defer { try? FileManager.default.removeItem(atPath: w) }
    checkEqual(AgentsFile.load(from: w).entries["ABC-1"]?.waiting, true, "waiting decodes")
    let now = writeTemp(#"{"ABC-1":{"pid":1,"exit":0,"files":0}}"#)
    defer { try? FileManager.default.removeItem(atPath: now) }
    check(AgentsFile.load(from: now).entries["ABC-1"]?.waiting == nil, "waiting defaults nil")

    // test verdict decodes and defaults to nil for older entries
    let t = writeTemp(#"{"ABC-1":{"pid":1,"exit":0,"files":1,"mode":"test","testResult":"pass"}}"#)
    defer { try? FileManager.default.removeItem(atPath: t) }
    checkEqual(AgentsFile.load(from: t).entries["ABC-1"]?.testResult, "pass", "testResult decodes")
    let t2 = writeTemp(#"{"ABC-1":{"pid":1,"exit":0,"files":0}}"#)
    defer { try? FileManager.default.removeItem(atPath: t2) }
    check(AgentsFile.load(from: t2).entries["ABC-1"]?.testResult == nil, "testResult defaults nil")
}

testConfig()
testTicketState()
testAgentsDecode()
testQuestion()
testModelPicker()
testModelNames()
testTicketKind()
testMediaScanner()
testT3()
testEngineSessions()
testJiraSearch()
testTicketSections()
testSettlingStatuses()
testAppPaths()
testEngineSettings()
testTicketArtifacts()
testOpenCodeModels()
testContractFixtures()
testSVGPath()
testPullRequests()
testPullRequestList()
testReviews()
testPanelNavigation()
testStatusMenu()
testMarkdownTable()
testProperties()

print("== \(T.passed) passed, \(T.failures) failed ==")
exit(T.failures == 0 ? 0 : 1)

// ---- ModelPicker filtering tests ----
func testModelNames() {
    let state = Data(#"{"id":"x","url":"http://127.0.0.1:49374","pid":1,"password":"s3cret"}"#.utf8)
    checkEqual(ModelNames.service(stateFile: state, configFile: nil),
               ModelNames.Service(url: URL(string: "http://127.0.0.1:49374")!, password: "s3cret"),
               "service from the state file")
    let noPassword = Data(#"{"url":"http://127.0.0.1:1"}"#.utf8)
    checkEqual(ModelNames.service(stateFile: noPassword, configFile: Data(#"{"password":"p"}"#.utf8))?.password,
               "p", "password falls back to the config file")
    check(ModelNames.service(stateFile: Data(#"{"url":"http://example.com","password":"p"}"#.utf8),
                             configFile: nil) == nil, "only a local service is trusted with the password")
    check(ModelNames.service(stateFile: nil, configFile: nil) == nil, "no service")

    let response = Data(#"""
    {"location":{},"data":[
      {"id":"opus","providerID":"claude-agent","name":"Opus 5.5"},
      {"id":"claude-opus-5","providerID":"claude-agent","name":"Opus 5"},
      {"id":"gpt-6","providerID":"openai","name":"gpt-6"},
      {"id":"nameless","providerID":"openai"}]}
    """#.utf8)
    let names = ModelNames.parse(response)
    checkEqual(names["claude-agent/opus"], "Opus 5.5", "alias gets the name of the model it points to")
    checkEqual(names["claude-agent/claude-opus-5"], "Opus 5", "pinned model name")
    check(names["openai/gpt-6"] == nil, "name repeating the id is dropped")
    checkEqual(names.count, 2, "nameless model skipped")
    checkEqual(ModelNames.parse(Data("<html>".utf8)), [:], "non-JSON is empty")

    let picker = ModelPickerModel.build(query: "opus 5.5",
                                        available: ["claude-agent/opus", "claude-agent/claude-opus-5"],
                                        recent: [], names: names)
    checkEqual(picker.groups.flatMap(\.models), ["claude-agent/opus"], "search matches the friendly name")
}

func testModelPicker() {
    let catalogue = [
        "github-copilot/claude-opus-4.8",
        "github-copilot/gpt-6.1-sol",
        "anthropic/claude-opus-4-5",
        "openai/gpt-5.4",
        "nvidia/meta/llama-3.3-70b-instruct",
    ]

    // empty query keeps everything, grouped and sorted
    let all = ModelPickerModel.build(query: "", available: catalogue, recent: [])
    checkEqual(all.groups.map(\.provider), ["anthropic", "github-copilot", "nvidia", "openai"], "groups sorted by provider")
    checkEqual(all.groups.first(where: { $0.provider == "nvidia" })?.models,
               ["nvidia/meta/llama-3.3-70b-instruct"], "group models")
    check(all.recent.isEmpty, "no recents")

    checkEqual(ModelPickerModel.displayName("opencode-go/deepseek-v4.1-flash"), "deepseek-v4.1-flash", "display name drops provider")
    checkEqual(ModelPickerModel.displayName("nvidia/meta/llama-3.3-70b-instruct"), "meta/llama-3.3-70b-instruct", "display name keeps nested model")
    checkEqual(ModelPickerModel.displayName("bare-model"), "bare-model", "display name without provider")

    // substring match applies to the model part
    let sol = ModelPickerModel.build(query: "sol", available: catalogue, recent: [])
    checkEqual(sol.groups.flatMap(\.models), ["github-copilot/gpt-6.1-sol"], "model part match")

    // provider-name match surfaces the whole provider even if no model matches
    let copilot = ModelPickerModel.build(query: "COPILOT", available: catalogue, recent: [])
    checkEqual(copilot.groups.flatMap(\.models).count, 2, "provider match count")
    checkEqual(copilot.groups.map(\.provider), ["github-copilot"], "provider match grouping")

    // case-insensitivity and whitespace
    checkEqual(ModelPickerModel.build(query: "  OpUs ", available: catalogue, recent: []).groups.flatMap(\.models).count, 2,
               "case-insensitive + trimmed")

    // no match yields an empty model
    check(ModelPickerModel.build(query: "zzzz", available: catalogue, recent: []).isEmpty, "no match empty")

    // recents: capped, ordered, pruned when unavailable, and never duplicated
    let recent = [
        "openai/gpt-5.4",
        "openai/gpt-5.3",           // not in catalogue -> dropped
        "github-copilot/gpt-6.1-sol",
        "anthropic/claude-opus-4-5",
        "nvidia/meta/llama-3.3-70b-instruct",
        "openai/gpt-5.4",           // dupe -> deduped
        "openai/gpt-5.1",           // beyond the cap -> trimmed
    ]
    let withRecents = ModelPickerModel.build(query: "", available: catalogue, recent: recent)
    checkEqual(withRecents.recent,
               ["openai/gpt-5.4", "github-copilot/gpt-6.1-sol", "anthropic/claude-opus-4-5",
                "nvidia/meta/llama-3.3-70b-instruct"],
               "recents pruned, deduped, newest first")
    check(!withRecents.groups.flatMap(\.models).contains("openai/gpt-5.4"),
          "recents excluded from groups")
    check(withRecents.groups.flatMap(\.models).contains("github-copilot/claude-opus-4.8"),
          "non-recent models stay in groups")
    checkEqual(withRecents.groups.map(\.provider), ["github-copilot"], "groups emptied by recents are dropped")

    // explicit cap
    let capped = ModelPickerModel.build(query: "", available: catalogue, recent: recent, recentLimit: 2)
    checkEqual(capped.recent, ["openai/gpt-5.4", "github-copilot/gpt-6.1-sol"], "recent limit applied")
    check(capped.groups.flatMap(\.models).contains("anthropic/claude-opus-4-5"),
          "beyond-cap recents stay in their group")

    // recents honour the query — the matching model moves into recents and is
    // therefore excluded from the group below it
    let filteredRecents = ModelPickerModel.build(query: "anthropic", available: catalogue, recent: recent)
    checkEqual(filteredRecents.recent, ["anthropic/claude-opus-4-5"], "recents filtered by query")
    checkEqual(filteredRecents.groups, [], "model promoted to recents leaves its group empty")

    // Return picks the topmost visible model
    checkEqual(withRecents.firstVisible, "openai/gpt-5.4", "firstVisible prefers recents")
    checkEqual(all.firstVisible, "anthropic/claude-opus-4-5", "firstVisible falls back to first group")
    checkEqual(ModelPickerModel.build(query: "zzzz", available: catalogue, recent: []).firstVisible, nil,
               "firstVisible nil when empty")
}

// ---- TicketKind tests ----
func testTicketKind() {
    check(TicketKind.isAnalysis("Analysis"), "exact Analysis")
    check(TicketKind.isAnalysis("analysis"), "lowercase analysis")
    check(TicketKind.isAnalysis("  Analysis Task  "), "Analysis prefix, trimmed")
    check(!TicketKind.isAnalysis("Bug"), "Bug is not Analysis")
    check(!TicketKind.isAnalysis("RFC Task"), "RFC Task is not Analysis")
    check(!TicketKind.isAnalysis("Task"), "Task is not Analysis")
    check(!TicketKind.isAnalysis(""), "empty is not Analysis")
    check(!TicketKind.isAnalysis(nil), "nil is not Analysis")
}

// ---- MediaScanner tests ----
func testMediaScanner() {
    let dir = NSTemporaryDirectory() + "handzoff-media-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: dir) }

    let fm = FileManager.default
    // ticket dir with mixed media
    let t1 = dir + "/ABC-1"
    try! fm.createDirectory(atPath: t1, withIntermediateDirectories: true)
    for f in ["a.png", "b.jpg", "clip.mp4", "notes.docx", "ABC-1.md"] {
        fm.createFile(atPath: t1 + "/" + f, contents: Data())
    }
    // video-only ticket
    let t2 = dir + "/ABC-2"
    try! fm.createDirectory(atPath: t2, withIntermediateDirectories: true)
    fm.createFile(atPath: t2 + "/movie.mov", contents: Data())
    // stray non-ticket file in context root (must be ignored)
    fm.createFile(atPath: dir + "/ABC-1-summary.md", contents: Data())
    fm.createFile(atPath: dir + "/ABC-1.type", contents: Data())

    let result = MediaScanner.scan(contextDir: dir)
    checkEqual(result["ABC-1"]?.photos, 2, "photos counted")
    checkEqual(result["ABC-1"]?.videos, 1, "videos counted")
    checkEqual(result["ABC-2"]?.videos, 1, "video-only ticket")
    check(result["ABC-2"]?.hasPhotos == false, "no photos in video-only ticket")
    check(result.count == 2, "stray files ignored (only 2 ticket dirs)")
    check(result["ABC-1"]?.hasPhotos == true, "hasPhotos")
    check(result["ABC-1"]?.hasVideos == true, "hasVideos")
    check(result["ABC-1"]?.isEmpty == false, "not empty")

    // missing context dir -> empty
    let missing = NSTemporaryDirectory() + "handzoff-nomedia-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: missing) }
    check(MediaScanner.scan(contextDir: missing).isEmpty, "missing dir empty")
}

func testT3() {
    // `t3 thread list --json` is newest first: the first complete record is the
    // conversation the ticket was last worked in
    let listing = """
    [{"threadId":"t-new","projectId":"p1","title":"second"},
     {"threadId":"t-old","projectId":"p1","title":"first"}]
    """.data(using: .utf8)!
    checkEqual(T3.newestThread(fromJSON: listing)?.threadID, "t-new", "newest thread wins")
    checkEqual(T3.newestThread(fromJSON: listing)?.projectID, "p1", "project read from the row")

    // a row without both ids cannot be addressed, so it is skipped rather than
    // producing a broken deep link
    let partial = """
    [{"threadId":"","projectId":"p1"},{"threadId":"t2","projectId":"p2"}]
    """.data(using: .utf8)!
    checkEqual(T3.newestThread(fromJSON: partial)?.projectID, "p2", "incomplete row skipped")

    // fallbacks: the caller opens the folder as a project instead
    check(T3.newestThread(fromJSON: Data("not json".utf8)) == nil, "garbage listing is nil")
    check(T3.newestThread(fromJSON: Data("[]".utf8)) == nil, "empty listing is nil")
    check(T3.newestThread(fromJSON: Data("{}".utf8)) == nil, "object instead of list is nil")

    checkEqual(T3.link(for: T3Thread(projectID: "p1", threadID: "t2")),
               "t3code://threads/p1/t2", "thread deep link")

    // the app's link parser only accepts host `threads` + /<project>/<thread>
    let link = T3.link(for: T3Thread(projectID: "p1", threadID: "t2"))
    check(URL(string: link)?.host == "threads", "link host is threads")
    check(URL(string: link)?.pathComponents.dropFirst().count == 2, "link carries two ids")

    // an imported thread is addressed by the id T3 derives from the session id, so
    // the ticket's opencode session can be found without matching titles
    let session = "ses_eeab905c7ffelOWnWmypALwVEf"
    let derived = T3.importedThreadIDs(session: session)
    checkEqual(derived.first,
               "thread:provider:opencode:provider-instance:opencode:native-thread:\(session)",
               "imported thread id carries the provider instance")
    checkEqual(derived.last,
               "thread:provider:opencode:native-thread:\(session)",
               "older derivation without the instance is tried too")

    // segments are percent-encoded the way the app's joinId does it
    check(T3.importedThreadIDs(session: "a b:c").first?.contains("a%20b%3Ac") == true,
          "session id segments are encoded")
    check(T3.importedThreadIDs(session: "ses_ü").first?.hasSuffix("ses_%C3%BC") == true,
          "non-ascii is percent-encoded as UTF-8")

    let importedListing = """
    [{"threadId":"thread:provider:opencode:native-thread:x","projectId":"p1"},
     {"threadId":"thread:provider:opencode:provider-instance:opencode:native-thread:\(session)","projectId":"p9"}]
    """.data(using: .utf8)!
    let match = T3.thread(matching: T3.importedThreadIDs(session: session), fromJSON: importedListing)
    checkEqual(match?.projectID, "p9", "imported thread found by session")
    checkEqual(match?.threadID,
               "thread:provider:opencode:provider-instance:opencode:native-thread:\(session)",
               "matched row is the imported thread")
    check(T3.thread(matching: T3.importedThreadIDs(session: "ses_other"), fromJSON: importedListing) == nil,
          "unknown session matches nothing")
    check(T3.thread(matching: T3.importedThreadIDs(session: session), fromJSON: Data("[]".utf8)) == nil,
          "no threads matches nothing")
}

// ---- engine session registry ----
func testEngineSessions() {
    let json = """
    {"ABC-1":{"sessionId":"ses_a","worktree":"/repo/.worktrees/ABC-1","stale":false},
     "ABC-2":{"sessionId":"ses_b","worktree":"/repo/.worktrees/ABC-2","stale":true},
     "ABC-3":{"sessionId":"","worktree":"/repo/.worktrees/ABC-3","stale":false}}
    """.data(using: .utf8)!

    checkEqual(EngineSessions.record(for: "ABC-1", fromJSON: json)?.sessionID, "ses_a", "session id read")
    checkEqual(EngineSessions.record(for: "ABC-1", fromJSON: json)?.stale, false, "fresh record")
    checkEqual(EngineSessions.record(for: "ABC-2", fromJSON: json)?.stale, true, "stale flag read")
    check(EngineSessions.record(for: "ABC-3", fromJSON: json) == nil, "empty session id is no record")
    check(EngineSessions.record(for: "ABC-9", fromJSON: json) == nil, "unknown ticket is no record")

    // only a fresh record for *this* worktree may be followed; a ticket whose
    // worktree was rebuilt elsewhere keeps the old session id around
    checkEqual(EngineSessions.record(for: "ABC-1", worktree: "/repo/.worktrees/ABC-1", fromJSON: json)?.sessionID,
               "ses_a", "worktree match accepted")
    checkEqual(EngineSessions.record(for: "ABC-1", worktree: "/repo/.worktrees/ABC-1/", fromJSON: json)?.sessionID,
               "ses_a", "trailing slash still matches")
    check(EngineSessions.record(for: "ABC-1", worktree: "/repo/.worktrees/ABC-1-renamed", fromJSON: json) == nil,
          "other worktree rejected")
    check(EngineSessions.record(for: "ABC-2", worktree: "/repo/.worktrees/ABC-2", fromJSON: json) == nil,
          "stale record rejected")
    check(EngineSessions.record(for: "ABC-1", worktree: "/repo/.worktrees/ABC-1",
                              fromJSON: Data("not json".utf8)) == nil, "garbage rejected")
}

// ---- SVG path parser (menu bar hands) ----
func testSVGPath() {
    let square = SVGPath.cgPath("M0 0 L10 0 L10 10 L0 10 Z", flipHeight: 10)
    checkEqual(square?.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 10, height: 10), "square parses")
    let flipped = SVGPath.cgPath("M0 0 L4 0 L4 2 Z", flipHeight: 10)
    checkEqual(flipped?.boundingBoxOfPath.minY, 8, "y flipped into bottom-up space")
    check(SVGPath.cgPath("M0 0 C1 1 2 2 3 3 Z") != nil, "cubic curve")
    check(SVGPath.cgPath("M0 0 Q1 1 2 2 Z") == nil, "unsupported command rejected")
    check(SVGPath.cgPath("M0 0 C1 1 2 Z") == nil, "short curve rejected")
    check(SVGPath.cgPath("") == nil, "empty rejected")

    // the generated artwork: two hands, wider than tall, inside the 409 viewBox
    let hands = SVGPath.cgPath(HandsGlyph.pathData, flipHeight: CGFloat(HandsGlyph.viewBoxHeight))
    check(hands != nil, "hands artwork parses")
    if let b = hands?.boundingBoxOfPath {
        check(abs(b.width - 249) < 2 && abs(b.height - 125) < 2, "hands bounds match the source (\(b))")
        check(abs(b.minX - 85) < 2 && abs(b.minY - 145) < 2, "hands position matches the source")
    }
}

// ---- Engine ↔ app contract (fixtures written by tests/contract/run.sh) ----
func testContractFixtures() {
    let dir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("tests/contract/fixtures").path
    check(FileManager.default.fileExists(atPath: dir + "/agents.json"), "contract fixtures present at \(dir)")

    // test-report verdicts: the app must read every sample the way the engine did
    struct VerdictSample: Decodable { let report: String; let verdict: String }
    let samples = (FileManager.default.contents(atPath: dir + "/verdicts.json"))
        .flatMap { try? JSONDecoder().decode([VerdictSample].self, from: $0) } ?? []
    check(samples.count >= 5, "verdict samples present")
    for sample in samples {
        checkEqual(TestVerdict.read(report: sample.report) ?? "", sample.verdict,
                   "verdict agrees with the engine for \(sample.report.debugDescription)")
    }

    // agents.json decodes as a whole — one bad entry would empty the board
    let agents = AgentsFile.load(from: dir).entries
    checkEqual(agents.count, 10, "every engine state decodes")
    check(agents["ABC-FORGOTTEN"] == nil, "forgotten agent removed")
    checkEqual(agents["ABC-RUN"]?.exit, nil, "running agent has no exit")
    checkEqual(agents["ABC-ANALYZED"]?.pid, 202, "agent pid")
    checkEqual(agents["ABC-ANALYZED"]?.mode, "analyze", "mode carried")
    checkEqual(agents["ABC-PASS"]?.testResult, "pass", "test pass")
    checkEqual(agents["ABC-INCONCLUSIVE"]?.testResult, "inconclusive", "test inconclusive")
    checkEqual(agents["ABC-FAILED"]?.errorPhase, .implementation, "failure phase")
    checkEqual(agents["ABC-FAILED"]?.errorMessage, #"build failed: "MyType" not found in C:\src"#,
               "quotes and backslashes survive")
    checkEqual(agents["ABC-TESTFAIL"]?.errorPhase, .testing, "test failure phase")
    checkEqual(agents["ABC-TESTFAIL"]?.testResult, "fail", "test fail")
    checkEqual(agents["ABC-PAUSED"]?.paused, true, "paused")
    checkEqual(agents["ABC-RESUMED"]?.paused, false, "resumed clears paused")
    checkEqual(agents["ABC-RESUMED"]?.pid, 208, "resumed pid")
    checkEqual(agents["ABC-WAITING"]?.waiting, true, "waiting for an answer")
    checkEqual(agents["ABC-WAITING"]?.mode, "prompt", "prompt mode")
    checkEqual(agents["ABC-ANSWERED"]?.waiting, false, "answered")
    let classified = AgentsFile.classify(entries: agents)
    check(classified.failed.contains("ABC-FAILED") && classified.failed.contains("ABC-TESTFAIL"),
          "non-zero exits classify as failed")
    check(!classified.failed.contains("ABC-PASS"), "passing run is not failed")

    // sessions.json
    let sessions = FileManager.default.contents(atPath: dir + "/sessions.json") ?? Data()
    checkEqual(EngineSessions.record(for: "ABC-ANALYZED", fromJSON: sessions)?.sessionID, "ses_fresh", "session id")
    checkEqual(EngineSessions.record(for: "ABC-ANALYZED", worktree: "/repo/.worktrees/ABC-ANALYZED",
                                   fromJSON: sessions)?.sessionID, "ses_fresh", "session for its worktree")
    check(EngineSessions.record(for: "ABC-OLD", worktree: "/repo/.worktrees/ABC-OLD", fromJSON: sessions) == nil,
          "stale session not followed")

    // question file: the shape agents are told to write
    let question = AgentQuestion.load(from: dir + "/question.json")
    check(question != nil, "question shape from the prompt decodes")
    checkEqual(question?.options.count, 1, "question options")
    checkEqual(question?.allowsMultiple, false, "single choice")
    checkEqual(question?.allowsCustom, true, "custom answer allowed")

    // prs.json: every state the engine's parser produces
    let prs = PullRequestsFile.load(from: dir)
    checkEqual(prs.entries.count, 4, "tickets with pull requests decode")
    let answered = prs.status(for: "ABC-ANSWERED")
    checkEqual(answered?.open.first?.answered, true, "a push after the review answers it")
    checkEqual(answered?.need, nil, "answered feedback asks nothing more of you")
    checkEqual(answered?.ticketState, .inReview, "answered: back to waiting on the reviewer")
    checkEqual(answered?.summary, "Waiting for another look on #9", "answered summary")
    check(prs.entries["ABC-ANALYZED"] == nil, "a branch without a pull request has no record")
    check(prs.entries["ABC-FORGOTTEN"] == nil, "a removed record is gone")
    let ready = prs.status(for: "ABC-PASS")
    checkEqual(ready?.open.map(\.number), [7], "the open pull request wins over a closed one on the branch")
    checkEqual(ready?.merged.map(\.number), [4], "a fork's pull request is ignored; the merged one is kept")
    checkEqual(ready?.open.first?.title, #"fix: ABC-1 "quoted" title"#, "title survives escaping")
    checkEqual(ready?.open.first.map { [$0.base, $0.head] }, ["main", "0123abc"], "base branch and head commit")
    check(prs.entries.values.joined().contains { !$0.feedbackAt.isEmpty }, "feedback time decodes")
    checkEqual(ready?.need, .readyToMerge, "approved with passing checks is ready to merge")
    checkEqual(ready?.ticketState, .prFeedback, "ready to merge is your move")
    let blocked = prs.status(for: "ABC-RUN")
    checkEqual(blocked?.open.first?.draft, true, "draft flag")
    checkEqual(blocked?.open.first?.checks, .fail, "failing checks")
    checkEqual(blocked?.open.first?.review, .changesRequested, "changes requested")
    checkEqual(blocked?.open.first?.mergeable, .conflicting, "conflict")
    checkEqual(blocked?.unresolvedThreads, 2, "unresolved threads counted, resolved ones not")
    checkEqual(blocked?.open.first?.answered, false, "a thread newer than the last push is unanswered")
    check(blocked?.hasFeedback == true, "unanswered feedback")
    checkEqual(blocked?.need, .failingChecks, "failing checks are reported first")
    checkEqual(blocked?.ticketState, .prFailing, "failing checks block the row")
    let waiting = prs.status(for: "ABC-PAUSED")
    checkEqual(waiting?.open.first?.checks, .pending, "pending checks")
    checkEqual(waiting?.need, nil, "a pull request waiting for review asks nothing of you")
    checkEqual(waiting?.ticketState, .inReview, "waiting on others")

    // pr-list.json: the user's own pull requests and the ones they review
    let list = PullRequestList.load(from: dir)
    checkEqual([list.login, list.syncedAt, list.error], ["me", "2026-01-02T03:04:05Z", ""], "list header")
    checkEqual(list.truncated, true, "a search with more results than the limit is marked as cut")
    checkEqual(list.mine.map(\.id), ["acme/web#21", "acme/tools#22", "acme/tools#23"], "own pull requests")
    checkEqual(list.mine.map(\.ticket), ["ABC-7", "", "XYZ-9"],
               "ticket: a mapped project in any case, none for a bare UTF-8, a key leading the title")
    checkEqual(list.mine.first?.pr.title, #"Export "CSV""#, "listed title survives escaping")
    checkEqual(list.mine.first.map { [$0.pr.repo, $0.repository, $0.author] }, ["web", "acme/web", "me"],
               "repository by name and with its owner")
    checkEqual(list.mine.first.map { [$0.additions, $0.deletions, $0.files] }, [10, 2, 3], "size")
    checkEqual(list.mine.map(\.ownState), [.failingChecks, .draft, .waitingForReview], "own states")
    checkEqual(list.review.map(\.pr.number), [31, 32, 36, 37, 33, 34, 35],
               "requested first; a pull request both requested and reviewed is listed once")
    checkEqual(list.review.map(\.reviewState),
               [.reviewRequested, .reviewAgain, .reviewRequested, .draftReview, .waitingOnAuthor, .updated, .approved],
               "review states; the user's pending review comes from the forge's pending reviews")
    checkEqual(list.review.filter(\.offersApproval).map(\.pr.number), [31, 32, 36, 34],
               "approve: requested and updated, not over the user's pending review")
    checkEqual(list.review.first { $0.pr.number == 36 }.map { "\($0.association) \($0.fork)" }, "none true",
               "an outsider's pull request from a fork is marked")
    checkEqual(list.review.first { $0.pr.number == 31 }?.updatedAt, "2026-01-02T03:04:05Z", "update time")
    checkEqual(list.needsYouCount, 6, "failing checks, three requests, a pending review and one update need the user")
    check(list.review.allSatisfy { !$0.isPrivate }, "a public repository is not private")
    let titled = list.mine.first { $0.pr.number == 23 }
    checkEqual(titled.map { [$0.lastReviewBy, $0.lastReviewState, $0.lastReviewAt] },
               ["alice", "commented", "2026-01-04T00:00:00Z"],
               "the newest review by someone else; the user's own later one does not count")
    checkEqual(list.mine.first?.lastReviewAt, "", "nobody reviewed")
    let labelled = list.review.first { $0.pr.number == 31 }
    checkEqual(labelled?.labels.map(\.name), ["work-in-progress", #"needs "QA""#], "labels, in the forge's order")
    checkEqual(labelled?.labelList, #"Labels: work-in-progress, needs "QA""#, "labels as one line")
    check(labelled?.matches("in-progress") == true && labelled?.matches("qa") == true, "search reads labels")
    check(list.mine.allSatisfy { $0.labels.isEmpty && $0.labelList.isEmpty }, "no labels, nothing to say")
    checkEqual(PullRequestLabel("x", color: "FBCA04").rgb.map { [$0.red, $0.green, $0.blue].map { Int($0 * 255 + 0.5) } },
               [251, 202, 4], "a label's colour, whatever its case")
    check(PullRequestLabel("x", color: "#0052cc").rgb != nil && PullRequestLabel("x", color: "nope").rgb == nil
          && PullRequestLabel("x").rgb == nil, "a colour that cannot be read is none")
    checkEqual(ListedPullRequest(PullRequest(repo: "web", number: 1), repository: "acme/web",
                                 labels: [PullRequestLabel("bug")]).labelList, "Label: bug", "one label")
    checkEqual(list.review.filter { $0.agentMayReview(anyAuthor: false) }.map(\.pr.number), [31, 32, 37, 33, 34, 35],
               "an agent may read members' pull requests, not an outsider's")

    // reviews.json: agent reviews, started and finished
    let reviews = ReviewsFile.load(from: dir)
    checkEqual(reviews.entries.keys.sorted(), ["rv_acme_web-31", "rv_acme_web-32", "rv_acme_web-35"], "review keys")
    let started = reviews.entries["rv_acme_web-31"]
    checkEqual(started.map { [$0.repository, "\($0.number)", $0.author, $0.ticket, $0.head, $0.worktree] },
               ["acme/web", "31", "alice", "ABC-31", "0123abc", "/src/web/.worktrees/rv_acme_web-31"],
               "a started review")
    checkEqual(started?.title, #"ABC-31 Login "redirect""#, "review title survives escaping")
    check(started?.findings == nil && started?.cached == false, "no findings yet, in the user's checkout")
    let found = reviews.entries["rv_acme_web-32"]
    check(found?.cached == true, "a review in a clone handzoff keeps")
    checkEqual(found?.findings.map { [$0.verdict.rawValue, $0.summary, $0.head, $0.model] },
               ["request_changes", "Paging skips the last page.", "0000old", "acme/model"], "findings header")
    checkEqual(found?.findings?.comments.map { "\($0.location) \($0.severity.rawValue)" },
               ["src/page.ts:42 blocker", "README.md minor"],
               "comments: a severity the engine did not know reads as minor, a line that is no number as none")
    checkEqual(found?.posted.map { "\($0.comments) \($0.inBody) \($0.url)" },
               "1 1 https://github.com/acme/web/pull/32#pullrequestreview-7", "findings posted as a draft review")
    check(started?.posted == nil, "nothing posted before the findings are there")
    checkEqual(found?.findings?.comments.first?.body, #"Off by one: `<` drops the "last" page."#, "comment text")
    checkEqual(reviews.entries["rv_acme_web-35"]?.findings.map { "\($0.verdict.rawValue) \($0.comments.count)" },
               "approve 0", "an approval without comments")
    checkEqual(reviews.review(of: "ACME/Web", number: 32)?.key, "rv_acme_web-32",
               "a pull request finds its review whatever the case of its name")
    check(reviews.review(of: "acme/web", number: 99) == nil, "no review, no key")

    // script-status.json
    let statusData = FileManager.default.contents(atPath: dir + "/script-status.json") ?? Data()
    let status = try? JSONDecoder().decode(ScriptStatus.self, from: statusData)
    checkEqual(status?.exit, 3, "script exit code")
    check(status?.error.contains(#""401" from C:\api"#) == true, "script error text survives escaping")
}

// ---- Engine/app shared locations ----
func testAppPaths() {
    let home = "/Users/x"
    checkEqual(AppPaths.config(env: [:], home: home), "/Users/x/.config/handzoff/config.env", "default config")
    checkEqual(AppPaths.dataDir(env: [:], home: home), "/Users/x/.local/share/handzoff", "default data dir")
    checkEqual(AppPaths.stateDir(env: [:], home: home), "/Users/x/.local/share/handzoff/state", "default state dir")
    check(!AppPaths.stateDir(env: [:], home: home).contains(" "), "state path has no spaces (engine splices it into shell strings)")
    checkEqual(AppPaths.stateDir(env: ["HANDZOFF_HOME": "/tmp/h"], home: home), "/tmp/h/state", "state follows HANDZOFF_HOME")
    checkEqual(AppPaths.stateDir(env: ["HANDZOFF_HOME": "/tmp/h", "HANDZOFF_STATE": "/tmp/s"], home: home), "/tmp/s",
               "HANDZOFF_STATE wins")
    checkEqual(AppPaths.config(env: ["HANDZOFF_CONFIG": "/tmp/c.env"], home: home), "/tmp/c.env", "config override")

    checkEqual(AppPaths.cli(env: ["HANDZOFF_CLI": "/opt/hz"], home: home, isExecutable: { _ in true }), "/opt/hz",
               "explicit CLI wins")
    checkEqual(AppPaths.cli(env: ["PATH": "/a:/b"], home: home, isExecutable: { $0 == "/Users/x/.local/bin/handzoff" || $0 == "/b/handzoff" }),
               "/Users/x/.local/bin/handzoff", "installer symlink preferred over PATH")
    checkEqual(AppPaths.cli(env: ["PATH": "/a:/b"], home: home, isExecutable: { $0 == "/b/handzoff" }),
               "/b/handzoff", "falls back to PATH")
    checkEqual(AppPaths.cli(env: [:], home: home, isExecutable: { _ in false }), "/Users/x/.local/bin/handzoff",
               "missing CLI reports the expected install path")
}

// ---- Settling statuses ----
func testSettlingStatuses() {
    let done = Ticket(key: "ABC-1", summary: "One", status: "Hotovo", statusCategory: "Done")
    check(done.settlesBoard(extraStatuses: []), "Done category settles without configuration")

    let legacy = Ticket(key: "ABC-2", summary: "Two", status: "Done")
    check(legacy.settlesBoard(extraStatuses: []), "status literally named Done settles")

    // a handoff status Jira keeps in the In Progress category only settles
    // when the user names it
    let test = Ticket(key: "ABC-3", summary: "Three", status: "Test", statusCategory: "In Progress")
    check(!test.settlesBoard(extraStatuses: []), "open status does not settle by default")
    check(test.settlesBoard(extraStatuses: ["Test"]), "configured status settles")
    check(test.settlesBoard(extraStatuses: ["test"]), "status match ignores case")

    let review = Ticket(key: "ABC-4", summary: "Four", status: "Code review", statusCategory: "In Progress")
    check(!review.settlesBoard(extraStatuses: ["Test"]), "only configured statuses settle")

    let backlog = Ticket(key: "ABC-5", summary: "Five", status: "Backlog", statusCategory: "To Do")
    check(!backlog.settlesBoard(extraStatuses: ["Test"]), "unrelated open statuses stay on the board")
}

// ---- Jira search + manual ticket persistence ----
func testJiraSearch() {
    checkEqual(JiraService.searchJQL(for: "ABC-1234") ?? "nil",
               "key = ABC-1234", "full key matches exactly")
    checkEqual(JiraService.searchJQL(for: " abc-1234 ") ?? "nil",
               "key = ABC-1234", "key is trimmed and uppercased")
    checkEqual(JiraService.searchJQL(for: "onboarding flow") ?? "nil",
               "summary ~ \"onboarding flow*\"", "text searches summaries")
    checkEqual(JiraService.searchJQL(for: "say \"hi\" \\ bye") ?? "nil",
               "summary ~ \"say \\\"hi\\\" \\\\ bye*\"", "quotes and backslashes are escaped")
    check(JiraService.searchJQL(for: "   ") == nil, "empty query has no JQL")

    let ticket = Ticket(key: "ABC-1", summary: "One", status: "Backlog")
    let data = try! JSONEncoder().encode([ticket])
    let decoded = try! JSONDecoder().decode([Ticket].self, from: data)
    checkEqual(decoded, [ticket], "ticket round-trips through local persistence")
}

// ---- configurable sections ----
func testTicketSections() {
    checkEqual(TicketSection.defaults.count, 3, "three default sections")
    check(TicketSection.defaults.allSatisfy { !$0.name.isEmpty && !$0.jql.isEmpty },
          "defaults are named and queryable")
    check(Set(TicketSection.defaults.map(\.name)).count == 3, "default names are distinct")
    check(TicketSection.defaults.allSatisfy { $0.collapsible }, "defaults are collapsible")

    let sections = [TicketSection(name: "Mine", jql: "assignee = currentUser()")]
    let data = try! JSONEncoder().encode(sections)
    let decoded = try! JSONDecoder().decode([TicketSection].self, from: data)
    checkEqual(decoded, sections, "sections round-trip through persistence")

    let locked = [TicketSection(name: "Locked", jql: "assignee = currentUser()", collapsible: false)]
    let lockedData = try! JSONEncoder().encode(locked)
    let lockedDecoded = try! JSONDecoder().decode([TicketSection].self, from: lockedData)
    check(lockedDecoded.first?.collapsible == false, "collapsible setting round-trips")

    let legacy = """
    [{"id":"00000000-0000-0000-0000-000000000001","name":"Mine","jql":"assignee = currentUser()"}]
    """.data(using: .utf8)!
    let legacyDecoded = try! JSONDecoder().decode([TicketSection].self, from: legacy)
    check(legacyDecoded.first?.collapsible == true, "legacy sections default to collapsible")
}

// ---- Settings shared with the engine (config.env + state/ui_* overrides) ----
func testEngineSettings() {
    let fm = FileManager.default
    let dir = NSTemporaryDirectory() + "handzoff-test-settings-\(UUID().uuidString)"
    let state = dir + "/state"
    try! fm.createDirectory(atPath: state, withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: dir) }

    checkEqual(RepoMap.parse("AB = one, two\n\nCD=three\nbroken line\nEF="), ["AB": "one,two", "CD": "three"],
               "repo map text: one project per line, blanks and junk skipped")
    checkEqual(RepoMap.format(["CD": "three", "AB": "one,two"]), "AB=one,two\nCD=three", "repo map formats sorted")

    let config = dir + "/config.env"
    try! """
    export JIRA_SITE="https://example.atlassian.net" JIRA_EMAIL="me@example.com" JIRA_API_TOKEN="t"
    JQL='assignee = currentUser()'
    WORKSPACE_ROOT="\(dir)/work"
    typeset -A REPO_MAP
    REPO_MAP[AB]="one,two"
    # REPO_MAP[OLD]="gone"
    REPO_MAP[CD]="/abs/three"
    MAX_PARALLEL=3
    AGENT_PROMPT='Work on $KEY'
    """.write(toFile: config, atomically: true, encoding: .utf8)

    var c = Config.load(configPath: config, stateDir: state, env: [:])
    check(c.isValid, "config with site, email, token and query is valid")
    checkEqual(c.site, "example.atlassian.net", "site without scheme")
    checkEqual(c.workspaceRoot, dir + "/work", "workspace root from config.env")
    checkEqual(c.contextDir, dir + "/work/.jira-context", "context defaults under the root")
    checkEqual(c.repoMap, ["AB": "one,two", "CD": "/abs/three"], "every project mapped, comments skipped")
    checkEqual(c.maxParallel, "3", "plain value")
    checkEqual(c.agentPrompt, "Work on $KEY", "single-quoted prompt kept verbatim")
    checkEqual(Config.load(configPath: config, stateDir: state, env: ["HANDZOFF_CONTEXT_DIR": "/ctx"]).contextDir,
               "/ctx", "HANDZOFF_CONTEXT_DIR moves the context default")

    // overrides win, exactly as the engine applies them
    EngineOverride.maxParallel.write("5", base: c.fileValues[.maxParallel], stateDir: state)
    EngineOverride.workspaceRoot.write("/elsewhere", base: c.fileValues[.workspaceRoot], stateDir: state)
    EngineOverride.repoMap.write("ZZ=only", base: c.fileValues[.repoMap], stateDir: state)
    c = Config.load(configPath: config, stateDir: state, env: [:])
    checkEqual(c.maxParallel, "5", "override wins over config.env")
    checkEqual(c.workspaceRoot, "/elsewhere", "root override")
    checkEqual(c.contextDir, "/elsewhere/.jira-context", "context default follows the overridden root")
    checkEqual(c.repoMap, ["ZZ": "only"], "repo map override replaces the whole map")
    checkEqual(c.fileValues[.maxParallel], "3", "config.env value still known")

    // a value equal to config.env clears the override instead of shadowing it
    EngineOverride.maxParallel.write("3", base: c.fileValues[.maxParallel], stateDir: state)
    check(!fm.fileExists(atPath: state + "/ui_MAX_PARALLEL"), "override equal to config.env is removed")
    EngineOverride.repoMap.write("", base: c.fileValues[.repoMap], stateDir: state)
    check(EngineOverride.repoMap.read(stateDir: state) == nil, "empty value removes the override")
    try! "7\n".write(toFile: state + "/ui_POLL_INTERVAL", atomically: true, encoding: .utf8)
    checkEqual(EngineOverride.pollInterval.read(stateDir: state), "7", "trailing newline dropped, as the shell reads it")
    try! "".write(toFile: state + "/ui_TEST_PROMPT", atomically: true, encoding: .utf8)
    check(EngineOverride.testPrompt.read(stateDir: state) == nil, "empty file is no override")

    // pass-through settings: config.env, else the engine's default
    c = Config.load(configPath: config, stateDir: state, env: [:])
    checkEqual(c.engine[.prTitle], "$TYPE: $KEY $TITLE", "engine default when config.env is silent")
    checkEqual(c.engine[.prDraft], "1", "flag default on")
    checkEqual(c.engine[.prText], "agent", "the agent drafts the pull request text by default")
    check(c.pullRequestTextByAgent, "agent-drafted pull request text on by default")
    checkEqual(c.engine[.testStackPortFirst], "5100", "port range default")
    checkEqual(c.engine[.prFixPrompt], "", "a long built-in prompt stays empty")
    check(c.pullRequestDraft && !c.reviewAnyAuthor, "draft on, outside authors off by default")
    EngineOverride.prDraft.write("0", base: c.fileValues[.prDraft], stateDir: state)
    EngineOverride.reviewAnyAuthor.write("1", base: c.fileValues[.reviewAnyAuthor], stateDir: state)
    EngineOverride.prTitle.write("$TYPE: $KEY $TITLE", base: c.fileValues[.prTitle], stateDir: state)
    c = Config.load(configPath: config, stateDir: state, env: [:])
    check(!c.pullRequestDraft && c.reviewAnyAuthor, "flag overrides reach the app's own reads")
    check(!fm.fileExists(atPath: state + "/ui_PR_TITLE"), "saving the engine default leaves no override")
    let applied = engineOverrideNames()
    for setting in EngineOverride.allCases where setting.rawValue.uppercased() == setting.rawValue {
        check(applied.contains(setting.rawValue), "engine applies the \(setting.rawValue) override")
    }

    checkEqual(Config.folderList(" $HOME/.cargo, ~/x ,, /abs"),
               "\(NSHomeDirectory())/.cargo,\(NSHomeDirectory())/x,/abs", "folder list expanded and tidied")

    // credentials file: keys replaced in place, the rest kept, secrets quoted
    let creds = """
    # jarkdown
    export JIRA_DOMAIN=old.atlassian.net
    JIRA_EMAIL=old@example.com
    AGENT_MODEL=opencode/x
    """
    let account = TrackerAccount(site: "https://new.atlassian.net/", email: "me@example.com", token: "a b'c")
    checkEqual(EnvFile.upsert(creds, account.jiraAssignments), """
    # jarkdown
    export JIRA_DOMAIN=new.atlassian.net
    JIRA_EMAIL=me@example.com
    AGENT_MODEL=opencode/x
    JIRA_API_TOKEN="a b'c"

    """, "credentials upsert keeps other lines and export, appends missing keys")
    let credsPath = dir + "/creds/credentials.env"
    try! EnvFile.write(account.jiraAssignments, to: credsPath)
    let mode = (try? fm.attributesOfItem(atPath: credsPath)[.posixPermissions] as? Int) ?? 0
    checkEqual(mode, 0o600, "credentials file readable by the user only")
    try! "JIRA_CREDS_FILE=\"\(credsPath)\"\nJQL='x'\n".write(toFile: config, atomically: true, encoding: .utf8)
    let fromCreds = Config.load(configPath: config, stateDir: state, env: [:])
    checkEqual(TrackerAccount(jiraFrom: fromCreds), TrackerAccount(site: "new.atlassian.net", email: "me@example.com",
                                                                   token: "a b'c"),
               "the written account reads back")

    let suite = UserDefaults(suiteName: "handzoff-test-\(UUID().uuidString)")!
    check(NotificationKind.newTicket.isEnabled(suite), "notifications on until turned off")
    suite.set(false, forKey: NotificationKind.newTicket.key)
    check(!NotificationKind.newTicket.isEnabled(suite), "a switch turns its kind off")
}

/// The variables the engine's `_override` loop applies, read from its source.
func engineOverrideNames() -> Set<String> {
    let source = (try? String(contentsOfFile: #filePath.components(separatedBy: "/app/")[0]
                              + "/engine/bin/handzoff", encoding: .utf8)) ?? ""
    guard let start = source.range(of: "for _var in MAX_PARALLEL"),
          let end = source.range(of: "; do", range: start.upperBound..<source.endIndex) else { return [] }
    let list = source[start.lowerBound..<end.lowerBound].replacingOccurrences(of: "for _var in", with: "")
    return Set(list.split(whereSeparator: { $0 == " " || $0 == "\\" || $0.isNewline }).map(String.init))
}

// ---- Generated ticket files ----
func testTicketArtifacts() {
    let fm = FileManager.default
    let dir = NSTemporaryDirectory() + "handzoff-test-artifacts-\(UUID().uuidString)"
    let worktree = dir + "/Repo/.worktrees/AB-1"
    try! fm.createDirectory(atPath: worktree, withIntermediateDirectories: true)
    try! fm.createDirectory(atPath: dir + "/ctx", withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: dir) }
    var c = Config()
    c.workspaceRoot = dir
    c.repoMap["AB"] = "Repo,Missing"

    checkEqual(c.worktrees(for: "AB-1").map(\.path), [worktree], "existing worktrees only")
    check(TicketArtifact.analysis.path(for: "AB-1", contextDir: dir + "/ctx", config: c) == nil, "no artifact yet")
    fm.createFile(atPath: worktree + "/AB-1-analysis.md", contents: Data())
    checkEqual(TicketArtifact.analysis.path(for: "AB-1", contextDir: dir + "/ctx", config: c),
               worktree + "/AB-1-analysis.md", "worktree copy found")
    fm.createFile(atPath: dir + "/ctx/AB-1-analysis.md", contents: Data())
    checkEqual(TicketArtifact.analysis.path(for: "AB-1", contextDir: dir + "/ctx", config: c),
               dir + "/ctx/AB-1-analysis.md", "central copy wins")
    checkEqual(TicketArtifact.question.fileName(for: "AB-1"), "AB-1-question.json", "question file name")

    checkEqual(TestVerdict.read(report: "# Report\n\nVerdict: PASS\n"), "pass", "pass verdict")
    checkEqual(TestVerdict.read(report: "Result: FAIL\nthe login test asserts the wrong title"), "fail", "fail verdict")
    checkEqual(TestVerdict.read(report: "FAIL\nPlaywright could not run in this sandbox"), "inconclusive",
               "a failure caused by blocked checks is inconclusive")
    checkEqual(TestVerdict.read(report: "first PASS then\nfinal: INCONCLUSIVE"), "inconclusive", "last verdict word wins")
    check(TestVerdict.read(report: "passed everything, probably") == nil, "no verdict word, no verdict")
    check(TestVerdict.read(report: String(repeating: "line\n", count: 40) + "PASS") == nil,
          "verdict must be in the first 30 lines")
}

// ---- `opencode models` output ----
func testOpenCodeModels() {
    checkEqual(OpenCodeModels.parse(Data("anthropic/claude-x\nopencode/free-model\nanthropic/claude-x\n".utf8)),
               ["anthropic/claude-x", "opencode/free-model"], "plain list, duplicates dropped")
    let table = "\u{1B}[1mMODEL            DESCRIPTION\u{1B}[0m\n---------\nacme/fast-1      like other/slow-2 but faster\n"
    checkEqual(OpenCodeModels.parse(Data(table.utf8)), ["acme/fast-1"],
               "table: only the id starting a line counts, colour codes ignored")
    checkEqual(OpenCodeModels.parse(Data(#"{"models":[{"id":"acme/a","name":"A"},{"id":"acme/b"}]}"#.utf8)),
               ["acme/a", "acme/b"], "JSON document")
    check(OpenCodeModels.parse(Data()).isEmpty, "empty output")
}

// ---- Pull requests ----
func testPullRequests() {
    func pr(_ repo: String = "web", _ number: Int = 1, state: PullRequest.State = .open, draft: Bool = false,
            checks: PullRequest.Checks = .none, review: PullRequest.Review = .none,
            mergeable: PullRequest.Mergeable = .mergeable, threads: Int = 0,
            answered: Bool = false) -> PullRequest {
        PullRequest(repo: repo, number: number, state: state, draft: draft, checks: checks,
                    review: review, mergeable: mergeable, threads: threads, answered: answered)
    }
    func status(_ prs: PullRequest...) -> PullRequestStatus { PullRequestStatus(prs) }

    // what the row says, worst news first
    checkEqual(status(pr(draft: true)).summary, "Draft #1, mark it ready when you are", "draft")
    checkEqual(status(pr(checks: .pending)).summary, "Checks running on #1", "pending checks")
    checkEqual(status(pr(review: .reviewRequired)).summary, "Waiting for review on #1", "waiting")
    checkEqual(status(pr(checks: .fail, review: .changesRequested, threads: 3)).need, .failingChecks,
               "failing checks outrank feedback")
    checkEqual(status(pr(review: .changesRequested, mergeable: .conflicting)).need, .conflicts,
               "a conflict outranks requested changes")
    checkEqual(status(pr(review: .changesRequested, threads: 2)).need, .changesRequested, "changes requested")
    checkEqual(status(pr(threads: 1)).summary, "1 unresolved comment on #1", "one comment, singular")
    checkEqual(status(pr(threads: 2)).need, .comments(2), "open threads alone are feedback")
    let pushed = status(pr(review: .changesRequested, threads: 2, answered: true))
    check(pushed.need == nil && !pushed.hasFeedback, "feedback you already answered is the reviewer's move")
    checkEqual(status(pr("web", 1, threads: 1, answered: true), pr("api", 2, threads: 3)).need, .comments(3),
               "only unanswered threads are counted")
    checkEqual(status(pr(checks: .pass, review: .approved)).need, .readyToMerge, "approved and green")
    checkEqual(status(pr(draft: true, checks: .pass, review: .approved)).need, nil, "a draft is never ready to merge")
    checkEqual(status(pr(checks: .pending, review: .approved)).need, nil, "not ready while checks run")

    // several repositories: the ticket is as blocked as its worst pull request
    let two = status(pr("web", 12, checks: .pass, review: .approved), pr("api", 7, checks: .fail))
    checkEqual(two.need, .failingChecks, "one failing pull request blocks the ticket")
    checkEqual(two.reference, "#7, #12", "references sorted by repository")
    checkEqual(two.summary, "Checks failing on #7", "the line names the failing pull request only")
    checkEqual(two.rowLine, "Checks failing on #7", "with several pull requests the row line still names one")
    checkEqual(two.pillReference, "#7 +1", "the pill names the first and counts the rest")
    let one = status(pr(checks: .pass, review: .approved))
    checkEqual(one.rowLine, "Approved, ready to merge", "one pull request: the pill names it, the line does not")
    checkEqual(one.summary, "Approved #1, ready to merge", "notifications still name it")
    checkEqual(one.pillReference, "#1", "one pull request on the pill")
    checkEqual(status(pr(threads: 2)).rowLine, "2 unresolved comments", "comments without the number")
    checkEqual(two.ticketState, .prFailing, "blocked row")
    check(two.hasFailingChecks && !two.hasFeedback, "failing checks are not review feedback")

    // merged and closed
    let half = status(pr("web", 12, state: .merged), pr("api", 7))
    check(half.isOpen && !half.allMerged, "one open pull request keeps the ticket in review")
    checkEqual(half.ticketState, .inReview, "still in review")
    let done = status(pr("web", 12, state: .merged), pr("api", 7, state: .merged))
    check(done.allMerged && done.ticketState == nil, "all merged: no pull request state, the ticket settles")
    checkEqual(done.summary, "Merged #7, #12", "merged summary")
    let abandoned = status(pr(state: .closed))
    check(!abandoned.allMerged && !abandoned.isOpen, "a closed pull request neither settles nor blocks")
    let partly = status(pr("web", 12, state: .merged), pr("api", 7, state: .closed))
    check(!partly.allMerged, "merged next to closed: one repository was not delivered, no settling")
    check(partly.hasLink && !abandoned.hasLink, "a merged pull request can still be opened")
    check(PullRequestsFile().status(for: "ABC-1") == nil, "no record, no status")

    // what the app remembers announcing: a second reviewer is news, a check run is not
    let asked = PullRequest(repo: "web", number: 1, review: .changesRequested, feedbackAt: "2026-01-01T00:00:00Z")
    let askedAgain = PullRequest(repo: "web", number: 1, review: .changesRequested, feedbackAt: "2026-01-02T00:00:00Z")
    let askedGreen = PullRequest(repo: "web", number: 1, checks: .pass, review: .changesRequested,
                                 feedbackAt: "2026-01-01T00:00:00Z")
    checkEqual(status(asked).mark, "changesRequested@2026-01-01T00:00:00Z", "mark names the feedback")
    check(status(asked).mark != status(askedAgain).mark, "newer feedback of the same kind changes the mark")
    checkEqual(status(asked).mark, status(askedGreen).mark, "checks finishing leave the mark alone")
    checkEqual(status(pr(state: .merged)).mark, "merged", "merged mark")
    checkEqual(status(pr(review: .reviewRequired)).mark, "", "nothing asked, empty mark")

    // what a worktree's commits are compared with to find unpublished work
    let openPR = PullRequest(repo: "web", number: 1, branch: "feat/x", head: "abc123")
    let mergedPR = PullRequest(repo: "web", number: 1, state: .merged, branch: "feat/x", head: "abc123")
    let closedPR = PullRequest(repo: "web", number: 1, state: .closed, branch: "feat/x")
    checkEqual(Git.publishedRevision(of: openPR, base: "main"), "origin/feat/x", "open: the pushed branch")
    checkEqual(Git.publishedRevision(of: mergedPR, base: "main"), "abc123", "merged: the commit it merged at")
    checkEqual(Git.publishedRevision(of: closedPR, base: "main"), "origin/main", "closed: the base branch")
    checkEqual(Git.publishedRevision(of: nil, base: "main"), "origin/main", "no pull request: the base branch")
    checkEqual(Git.publishedRevision(of: nil, base: ""), "", "no base known: uncommitted work only")

    checkEqual(pr("web", 12, draft: true, checks: .fail, review: .changesRequested, threads: 2).statusLine,
               "web #12: draft, checks failing, changes requested, 2 unresolved comments", "status line")
    checkEqual(pr("web", 12, state: .merged).statusLine, "web #12: merged", "merged status line")
    checkEqual(pr("web", 12).statusLine, "web #12: open", "plain open status line")

    // the engine's zsh wrapper holds the pid while a test stack starts
    check(isAgentProcess("/Users/x/.opencode/bin/opencode"), "opencode is an agent")
    check(isAgentProcess("/bin/zsh", arguments: "zsh /Users/x/.local/bin/handzoff test ABC-1", key: "ABC-1")
          && isAgentProcess("-zsh", arguments: "/bin/zsh /x/handzoff test ABC-1", key: "ABC-1"),
          "the zsh wrapper of the ticket is its agent")
    check(!isAgentProcess("/bin/zsh") && !isAgentProcess("-zsh", arguments: "-zsh", key: "ABC-1"),
          "a shell that inherited the pid is not")
    check(!isAgentProcess("zsh", arguments: "zsh /x/handzoff test ABC-12", key: "ABC-1"),
          "nor the wrapper of another ticket")
    check(!isAgentProcess("/usr/bin/python3"), "a recycled pid is not")

    // local files that are handzoff's own never count as unpublished work
    check(Git.isOwnFile(statusLine: "?? ABC-1/", key: "ABC-1"), "context folder")
    check(Git.isOwnFile(statusLine: "?? ABC-1-summary.md", key: "ABC-1"), "generated file")
    check(Git.isOwnFile(statusLine: "?? .agent.log", key: "ABC-1"), "agent log")
    check(Git.isOwnFile(statusLine: "?? opencode.json", key: "ABC-1"), "untracked opencode.json")
    check(!Git.isOwnFile(statusLine: " M opencode.json", key: "ABC-1"), "a tracked opencode.json is the repo's")
    check(!Git.isOwnFile(statusLine: "?? src/new.ts", key: "ABC-1"), "a new source file is work")
    check(!Git.isOwnFile(statusLine: "?? ABC-10-summary.md", key: "ABC-1"), "another ticket's file is not ours")

    // the pipeline meter: a pull request closes the implement phase
    checkEqual(PhaseSegments(progress: TicketState.progress(for: .inReview)), PhaseSegments(done: 2, active: nil),
               "in review: two phases done")
}

// ---- The user's pull request list ----
func testPullRequestList() {
    func own(_ pr: PullRequest) -> ListedState { ListedPullRequest(pr, repository: "acme/web").ownState }
    checkEqual(own(PullRequest(repo: "web", number: 1, checks: .fail, review: .changesRequested)), .failingChecks,
               "own: failing checks lead")
    checkEqual(own(PullRequest(repo: "web", number: 1, mergeable: .conflicting)), .conflicts, "own: conflict")
    checkEqual(own(PullRequest(repo: "web", number: 1, review: .changesRequested)), .changesRequested,
               "own: changes requested")
    checkEqual(own(PullRequest(repo: "web", number: 1, threads: 2)), .comments(2), "own: open comments")
    checkEqual(own(PullRequest(repo: "web", number: 1, checks: .pass, review: .approved)), .readyToMerge,
               "own: ready to merge")
    checkEqual(own(PullRequest(repo: "web", number: 1, checks: .pending)), .checksRunning, "own: checks running")
    checkEqual(own(PullRequest(repo: "web", number: 1, draft: true, checks: .pending)), .draft,
               "own: a draft is a draft whatever its checks do")
    checkEqual(own(PullRequest(repo: "web", number: 1, draft: true, checks: .fail)), .failingChecks,
               "own: a draft with failing checks still needs fixing")
    checkEqual(own(PullRequest(repo: "web", number: 1, review: .changesRequested, answered: true)), .answered,
               "own: answered feedback waits on the reviewer")
    checkEqual(own(PullRequest(repo: "web", number: 1)), .waitingForReview, "own: waiting for review")

    func review(requested: Bool = false, _ reviewed: ListedPullRequest.Reviewed = .none,
                head: Bool = false) -> ListedState {
        ListedPullRequest(PullRequest(repo: "web", number: 1), repository: "acme/web", requested: requested,
                          reviewed: reviewed, reviewedHead: head).reviewState
    }
    checkEqual(review(requested: true), .reviewRequested, "review: first request")
    checkEqual(review(requested: true, .approved, head: true), .reviewAgain, "review: asked again after a review")
    checkEqual(review(requested: true, .pending), .draftReview, "review: an unsubmitted review comes first")
    checkEqual(review(.changesRequested), .updated, "review: pushed since the user asked for changes")
    checkEqual(review(.commented, head: true), .waitingOnAuthor, "review: nothing pushed since the comments")
    checkEqual(review(.dismissed), .updated, "review: a dismissed review wants another look")
    checkEqual(review(.approved), .approved, "review: an approval stands although more was pushed")
    func approvable(draft: Bool = false, requested: Bool = false, _ reviewed: ListedPullRequest.Reviewed = .none,
                    head: Bool = false) -> Bool {
        ListedPullRequest(PullRequest(repo: "web", number: 1, draft: draft, head: "abc1234"), repository: "acme/web",
                          requested: requested, reviewed: reviewed, reviewedHead: head).offersApproval
    }
    check(approvable(requested: true), "approve: a review request offers it")
    check(approvable(requested: true, .approved, head: true), "approve: so does a repeated request")
    check(approvable(.changesRequested), "approve: and a push since the user's review")
    check(!approvable(draft: true, requested: true), "approve: never a draft")
    check(!approvable(requested: true, .pending), "approve: not over the user's unsubmitted review")
    check(!approvable(.approved, head: true), "approve: not once the head is approved")
    check(approvable(.approved), "approve: again once the author pushed over the approval")
    check(!approvable(.commented, head: true), "approve: not while waiting on the author")
    check(ListedState.reviewRequested.needsYou && ListedState.updated.needsYou && ListedState.failingChecks.needsYou,
          "requests, updates and failures need the user")
    check(!ListedState.approved.needsYou && !ListedState.waitingOnAuthor.needsYou && !ListedState.draft.needsYou
          && !ListedState.waitingForReview.needsYou, "what waits on others does not")
    checkEqual(ListedState.comments(1).label, "1 unresolved comment", "singular comment")

    // order: what needs the user, then the most recently updated
    func at(_ number: Int, _ time: String, requested: Bool = false,
            _ reviewed: ListedPullRequest.Reviewed = .none) -> ListedPullRequest {
        ListedPullRequest(PullRequest(repo: "web", number: number), repository: "acme/web", updatedAt: time,
                          requested: requested, reviewed: reviewed)
    }
    let list = PullRequestList(mine: [], review: [
        at(1, "2026-01-01T00:00:00Z", .approved),
        at(2, "2026-01-02T00:00:00Z", requested: true),
        at(3, "2026-01-05T00:00:00Z", requested: true),
        at(4, "2026-01-03T00:00:00Z", requested: true, .commented),
    ])
    checkEqual(list.sortedReview.map(\.pr.number), [4, 3, 2, 1], "repeated requests, requests by recency, the rest")
    checkEqual(list.needsYouCount, 3, "needs-you count")
    check(PullRequestList.load(from: "/nonexistent").isEmpty, "a missing file is an empty list")

    // feedback on the user's own pull requests, and when it is news
    func own(_ number: Int, thread: String = "", by: String = "", _ state: String = "",
             at: String = "") -> ListedPullRequest {
        ListedPullRequest(PullRequest(repo: "web", number: number, feedbackAt: thread), repository: "acme/web",
                          lastReviewBy: by, lastReviewState: state, lastReviewAt: at)
    }
    let t1 = "2026-01-01T00:00:00Z", t2 = "2026-01-02T00:00:00Z", t3 = "2026-01-03T00:00:00Z"
    checkEqual(own(1).feedbackTime, "", "no feedback, no time")
    checkEqual(own(1, thread: t1, by: "alice", "approved", at: t2).feedbackTime, t2, "the later of review and thread")
    checkEqual([own(1, by: "alice", "approved", at: t1).feedbackHeadline,
                own(1, by: "alice", "changes_requested", at: t1).feedbackHeadline,
                own(1, by: "alice", "commented", at: t1).feedbackHeadline,
                own(1, by: "", "commented", at: t1).feedbackHeadline,
                own(1, thread: t2, by: "alice", "approved", at: t1).feedbackHeadline],
               ["alice approved", "alice requested changes", "alice reviewed", "A reviewer reviewed",
                "New review comment"], "what the newest feedback was")
    func approved(checks: PullRequest.Checks, review: PullRequest.Review, thread: String = "") -> ListedPullRequest {
        ListedPullRequest(PullRequest(repo: "web", number: 1, checks: checks, review: review, feedbackAt: thread),
                          repository: "acme/web", lastReviewBy: "alice", lastReviewState: "approved", lastReviewAt: t2)
    }
    check(approved(checks: .pass, review: .approved).approvalMadeItReady, "the approval that makes it ready to merge")
    check(!approved(checks: .pass, review: .reviewRequired).approvalMadeItReady, "one approval of several is not that")
    check(!approved(checks: .fail, review: .approved).approvalMadeItReady, "nor an approval while checks fail")
    let quiet = own(1), reviewed = own(2, by: "alice", "approved", at: t2), replied = own(3, thread: t3)
    let first = FeedbackNews.take(stored: nil, mine: [quiet, reviewed, replied])
    check(first.news.isEmpty, "the first look only takes stock")
    checkEqual(first.marks, ["acme/web#1": "", "acme/web#2": t2, "acme/web#3": t3], "one mark per pull request")
    check(FeedbackNews.take(stored: first.marks, mine: [quiet, reviewed, replied]).news.isEmpty,
          "nothing new, nothing announced")
    let later = FeedbackNews.take(stored: first.marks, mine: [
        own(1, by: "bob", "changes_requested", at: t1),   // its first review
        own(2, thread: t3, by: "alice", "approved", at: t2),   // a new comment after the approval
        own(3, thread: t1),   // its newest thread was resolved: older feedback is not news
        own(4, by: "bob", "commented", at: t1),   // new to the list, reviewed already
        own(5),   // new to the list, untouched
    ])
    checkEqual(later.news.map(\.pr.number), [1, 2, 4], "first feedback, newer feedback, feedback on a new arrival")
    checkEqual(later.marks["acme/web#3"], t1, "a mark follows the feedback down as well")
    check(later.marks["acme/web#5"] == "" && FeedbackNews.take(stored: later.marks, mine: []).marks.isEmpty,
          "an untouched pull request is marked too; one that left the list is forgotten")

    let sized = ListedPullRequest(PullRequest(repo: "web", number: 12, title: "Fix login", branch: "fix/abc-1"),
                                  repository: "acme/web", author: "alice", additions: 10, deletions: 2,
                                  files: 1, ticket: "ABC-1")
    checkEqual(sized.reference, "acme/web #12", "reference")
    checkEqual(sized.size, "1 file, +10 −2", "size wording")
    check(sized.matches("LOGIN") && sized.matches("alice") && sized.matches("abc-1") && sized.matches("#12")
          && sized.matches("acme/"), "search reads title, author, ticket, number and repository")
    check(!sized.matches("billing"), "search misses what is not there")

    let now = ISO8601DateFormatter().date(from: "2026-01-10T12:00:00Z")!
    func age(_ iso: String) -> String { ShortAge.text(since: iso, now: now) }
    checkEqual([age("2026-01-10T11:59:40Z"), age("2026-01-10T11:15:00Z"), age("2026-01-10T07:00:00Z"),
                age("2026-01-07T12:00:00Z"), age("2025-12-01T12:00:00Z"), age("2024-01-01T00:00:00Z"),
                age("2026-01-11T00:00:00Z"), age("yesterday")],
               ["now", "45m", "5h", "3d", "5w", "2y", "now", ""], "short ages")
}

func testPanelNavigation() {
    let stops = [NavStop(id: "a", actions: 2, leading: true), NavStop(id: "header"), NavStop(id: "b", actions: 1)]
    func move(_ direction: NavDirection, _ id: String?, _ slot: Int = 0, last: Int? = nil,
              in list: [NavStop]? = nil) -> NavMove {
        PanelNavigation.move(direction, from: id.map { NavCursor(id: $0, slot: slot) },
                             in: list ?? stops, lastIndex: last)
    }
    func at(_ id: String, _ slot: Int = 0) -> NavMove { .cursor(NavCursor(id: id, slot: slot)) }

    checkEqual(move(.down, nil), at("a"), "down with nothing selected takes the first stop")
    checkEqual(move(.up, nil), .leave, "up with nothing selected leaves the list")
    checkEqual(move(.down, nil, in: []), .stay, "an empty list has nowhere to go")
    checkEqual(move(.down, "a"), at("header"), "down steps to the next stop")
    checkEqual(move(.down, "a", 2), at("header"), "leaving a row drops its action")
    checkEqual(move(.down, "b"), .stay, "the last stop is the end")
    checkEqual(move(.up, "b"), at("header"), "up steps back")
    checkEqual(move(.up, "a"), .leave, "up from the first stop leaves the list")

    checkEqual(move(.right, "a"), at("a", 1), "right enters the actions")
    checkEqual(move(.right, "a", 2), .stay, "right stops at the last action")
    checkEqual(move(.left, "a", 1), at("a", 0), "left returns to the row")
    checkEqual(move(.left, "a"), at("a", -1), "left of the row is its leading action")
    checkEqual(move(.left, "a", -1), .stay, "nothing lies left of the leading action")
    checkEqual(move(.left, "b"), .stay, "a row without a leading action stays put")
    checkEqual(move(.right, "header"), .stay, "a header has no actions")

    // the selected row was settled and left the list
    checkEqual(move(.down, "gone", last: 1), at("header"), "down resumes where the vanished stop was")
    checkEqual(move(.down, "gone", last: 9), at("b"), "…clamped to the end")
    checkEqual(move(.up, "gone", last: 1), at("a"), "up resumes above it")
    checkEqual(move(.up, "gone", last: 0), .leave, "…or leaves when it was first")
    checkEqual(move(.down, "gone"), at("a"), "with no remembered place it starts over")

    checkEqual([PanelNavigation.tab(.right, from: 0, count: 4), PanelNavigation.tab(.right, from: 3, count: 4),
                PanelNavigation.tab(.left, from: 0, count: 4), PanelNavigation.tab(.left, from: 2, count: 4),
                PanelNavigation.tab(.down, from: 2, count: 4)],
               [1, 3, 0, 1, 2], "tabs step left and right and stop at the ends")

    checkEqual(GlobalShortcut.stored(nil), .controlOption, "the default shortcut")
    checkEqual(GlobalShortcut.stored("nonsense"), .controlOption, "an unknown stored value falls back")
    checkEqual(GlobalShortcut.stored("off").carbonModifiers, nil, "off registers nothing")
    checkEqual(GlobalShortcut.controlOption.carbonModifiers, 0x1800, "control + option")
    checkEqual(GlobalShortcut.hyper.carbonModifiers, 0x1B00, "all four modifiers")
    checkEqual(Set(GlobalShortcut.allCases.map(\.label)).count, GlobalShortcut.allCases.count, "distinct labels")

    checkEqual(PullRequestOrder.stored(nil), .reviewFirst, "pull requests to review lead by default")
    checkEqual(PullRequestOrder.stored("nonsense"), .reviewFirst, "an unknown order falls back")
    checkEqual(PullRequestOrder.stored("mine").sections, ["mine", "review"], "mine first")
    checkEqual(PullRequestOrder.reviewFirst.sections, ["review", "mine"], "to review first")

    checkEqual(PanelPlacement.stored(nil), .byTrigger, "the panel follows how it opens by default")
    checkEqual(PanelPlacement.stored("nonsense"), .byTrigger, "an unknown placement falls back")
    checkEqual(PanelPlacement.allCases.map { [$0.centers(fromKeyboard: true), $0.centers(fromKeyboard: false)] },
               [[true, false], [true, true], [false, false]], "which openings centre the panel")
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let icon = CGRect(x: 960, y: 800, width: 30, height: 24)
    checkEqual(PanelPlacement.top(centered: false, icon: icon, screen: screen), 792, "under the icon")
    checkEqual(PanelPlacement.top(centered: true, icon: icon, screen: screen), 640, "a fifth down the screen")
    checkEqual(PanelPlacement.left(centered: true, width: 480, icon: icon, screen: screen), 260, "centred")
    checkEqual(PanelPlacement.left(centered: false, width: 480, icon: icon, screen: screen), 516,
               "under an icon near the edge it stays on screen")
}

// ---- Agent reviews of other people's pull requests ----
func testReviews() {
    let findings = ReviewFindings(
        verdict: .requestChanges, summary: "Breaks paging.",
        comments: [
            .init(path: "b.ts", line: 9, severity: .minor, body: "second file"),
            .init(path: "a b/c.ts", line: 40, severity: .major, body: "later line"),
            .init(path: "a b/c.ts", line: 4, severity: .blocker, body: "earlier line"),
            .init(path: "", severity: .nit, body: "about the whole change"),
        ], head: "abc")
    let record = ReviewRecord(repository: "acme/web", number: 12, url: "https://github.com/acme/web/pull/12",
                              title: "Paging", findings: findings)
    let started = ReviewRecord(repository: "acme/web", number: 12)
    func state(_ record: ReviewRecord?, entry: AgentEntry? = nil, live: Bool = false, pending: Bool = false,
               head: String = "abc") -> AgentReview {
        AgentReview.state(record: record, entry: entry, live: live, pending: pending, head: head)
    }
    checkEqual(state(nil), AgentReview.none, "no record, no review")
    checkEqual(state(nil, pending: true), .starting, "a click shows before the engine has a record")
    checkEqual(state(record, pending: true), .starting, "a second review starts over the old findings")
    checkEqual(state(started, live: true), .running, "a live agent is reviewing")
    checkEqual(state(record, live: true), .running, "a live agent outranks findings of an earlier run")
    checkEqual(state(record), .ready(findings, outdated: false), "findings for the current head")
    checkEqual(state(record, head: "def"), .ready(findings, outdated: true), "the author pushed since")
    checkEqual(state(record, head: ""), .ready(findings, outdated: false), "an unknown head does not age findings")
    checkEqual(state(started, entry: AgentEntry(pid: 1, exit: 1, files: 0, mode: "review", errorPhase: .review,
                                                errorMessage: "no findings file")),
               .failed("no findings file"), "a failed run says why")
    check({ if case .failed = state(started) { return true } else { return false } }(),
          "a record without findings or an agent did not finish")

    check(AgentReview.none.offersStart && AgentReview.failed("x").offersStart, "start, or start again after a failure")
    check(!AgentReview.running.offersStart && !AgentReview.starting.offersStart, "not while one runs")
    check(!state(record).offersStart && state(record, head: "def").offersStart,
          "current findings need no second run; outdated ones do")
    checkEqual(AgentReview.running.label, "Agent is reviewing", "running label")
    checkEqual([state(record).label, state(record, head: "def").label], [nil, nil],
               "findings speak through their chip")

    checkEqual(findings.countLabel, "4 findings", "count")
    checkEqual(ReviewFindings(comments: [.init(path: "a", body: "x")]).countLabel, "1 finding", "singular")
    checkEqual(ReviewFindings().countLabel, "No findings", "none")
    checkEqual(findings.worst, .blocker, "the worst severity leads")
    checkEqual(ReviewFindings().worst, nil, "no findings, no severity")
    checkEqual(findings.byFile.map(\.path), ["b.ts", "a b/c.ts", ""], "files in the order the agent named them")
    checkEqual(findings.byFile[1].comments.map(\.comment.line), [4, 40], "a file's findings by line")
    checkEqual(findings.byFile[1].comments.map(\.index), [2, 1], "each finding keeps its place in the engine's list")
    checkEqual(findings.comments.map(\.location), ["b.ts:9", "a b/c.ts:40", "a b/c.ts:4", "General"], "locations")

    checkEqual(record.address(of: findings.comments[1]),
               "https://github.com/acme/web/blob/abc/a%20b/c.ts#L40", "a finding's line at the reviewed commit")
    checkEqual(record.address(of: findings.comments[3]), nil, "a general finding has no line to open")
    checkEqual(started.address(of: findings.comments[0]), nil, "no address without findings")
    checkEqual(record.target, "acme/web#12", "the engine's name for the pull request")
    checkEqual(record.markdown(), """
    **Request changes**

    Breaks paging.

    ### b.ts

    - (line 9, minor) second file

    ### a b/c.ts

    - (line 4, blocker) earlier line
    - (line 40, major) later line

    ### General

    - (nit) about the whole change

    """, "findings as text for the forge")
    checkEqual(started.markdown(), "", "nothing to copy before the agent is done")
    checkEqual(record.markdown(only: [1, 3], summary: false), """
    **Request changes**

    ### a b/c.ts

    - (line 40, major) later line

    ### General

    - (nit) about the whole change

    """, "only the chosen findings, without the summary")
    checkEqual(record.finishAddress, "https://github.com/acme/web/pull/12/files", "where a draft review is submitted")
    checkEqual([ReviewPosted(comments: 2, inBody: 1).summary, ReviewPosted(comments: 1).summary,
                ReviewPosted().summary],
               ["2 comments on lines, 1 note in the text", "1 comment on lines", "the summary"], "what was posted")

    check(ReviewKey.isReview("rv_acme_web-12") && !ReviewKey.isReview("RV-12") && !ReviewKey.isReview("ABC-1"),
          "review keys are told from ticket keys")
    check(ReviewsFile.load(from: "/nonexistent").entries.isEmpty, "a missing file holds no reviews")

    func listed(_ association: String, isPrivate: Bool = false) -> ListedPullRequest {
        ListedPullRequest(PullRequest(repo: "web", number: 1), repository: "acme/web", association: association,
                          isPrivate: isPrivate)
    }
    check(listed("member").agentMayReview(anyAuthor: false) && listed("owner").agentMayReview(anyAuthor: false)
          && listed("collaborator").agentMayReview(anyAuthor: false), "the repository's team may be reviewed")
    check(!listed("contributor").agentMayReview(anyAuthor: false) && !listed("none").agentMayReview(anyAuthor: false),
          "an outsider's pull request is not handed to an agent")
    check(listed("none", isPrivate: true).agentMayReview(anyAuthor: false), "anyone in a private repository was let in")
    check(listed("none").agentMayReview(anyAuthor: true), "the user can allow every author")

    // a phase this app has no name for must not cost it the other agents
    let dir = NSTemporaryDirectory() + "handzoff-reviews-\(UUID().uuidString)"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: dir) }
    try? #"{"rv_a_b-1":{"pid":1,"exit":1,"files":0,"mode":"review","errorPhase":"review","errorMessage":"x"},"ABC-1":{"pid":2,"exit":1,"files":0,"errorPhase":"from-the-future"}}"#
        .write(toFile: dir + "/agents.json", atomically: true, encoding: .utf8)
    let agents = AgentsFile.load(from: dir).entries
    checkEqual(agents["rv_a_b-1"]?.errorPhase, .review, "a failed review names its phase")
    check(agents.count == 2 && agents["ABC-1"]?.errorPhase == nil, "an unknown phase reads as none")
}

func testStatusMenu() {
    checkEqual(StatusMenuText.agents(running: 0, paused: 0), "No agents running", "no agents")
    checkEqual(StatusMenuText.agents(running: 1, paused: 0), "1 agent running", "one agent")
    checkEqual(StatusMenuText.agents(running: 3, paused: 1), "3 agents running · 1 paused", "running and paused")

    checkEqual(ReleaseVersion.numbers("v1.1.0-58-g46a3c0a"), [1, 1, 0], "a build after a release reads as that release")
    check(ReleaseVersion.numbers("dev") == nil && ReleaseVersion.numbers("46a3c0a") == nil,
          "a build without a tag has no version")
    check(ReleaseVersion.isNewer("v1.2.0", than: "v1.1.0-58-g46a3c0a"), "a later release is an update")
    check(!ReleaseVersion.isNewer("v1.1.0", than: "v1.1.0-58-g46a3c0a"), "a build after a release is not behind it")
    check(ReleaseVersion.isNewer("v1.10.0", than: "v1.9.3"), "numbers compare as numbers")
    check(!ReleaseVersion.isNewer("v1.1", than: "v1.1.0") && ReleaseVersion.isNewer("v1.1.1", than: "v1.1"),
          "a missing part counts as zero")
    check(!ReleaseVersion.isNewer("v2.0.0", than: "dev"), "a build without a tag is never told to update")
}

func testMarkdownTable() {
    let table = MarkdownTable.parse([
        "| # | Ticket point | Change |",
        "|---|:---:|---:|",
        "| 1 | Label on the `a|b` toggle | Each \\| button |",
        "| 2 | Short row |",
    ])
    checkEqual(table?.header, ["#", "Ticket point", "Change"], "the header row gives the columns")
    checkEqual(table?.alignments, [.leading, .center, .trailing], "colons set the alignment")
    checkEqual(table?.rows.first, ["1", "Label on the `a|b` toggle", "Each | button"],
               "a pipe in code or escaped stays in its cell")
    checkEqual(table?.rows.last, ["2", "Short row", ""], "a short row is padded to the columns")
    check(MarkdownTable.parse(["| a | b |", "| c | d |"]) == nil, "no separator row, no table")
    check(MarkdownTable.parse(["| a | b |", "|---|"]) == nil, "a separator must match the header")
    checkEqual(MarkdownTable.cells("a | b"), ["a", "b"], "outer pipes are optional")
    checkEqual(MarkdownTable.parse(["| a |", "|--|", "| x | y | z |"])?.rows, [["x"]],
               "a long row is cut to the columns")
}
