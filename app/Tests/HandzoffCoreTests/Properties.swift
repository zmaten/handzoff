import Foundation
import HandzoffCore

// Property tests: a property is checked against many generated inputs instead
// of a few written by hand. No dependency: a seeded generator, `forAll`, and a
// shrink step that cuts a failing input down before it is printed.
//
// The seed is fixed so `./test.sh` is repeatable. For a longer local hunt:
//   HANDZOFF_PROP_SEED=$RANDOM HANDZOFF_PROP_RUNS=5000 .build/debug/test-core
// A failure prints the seed; rerun with it to get the same inputs.

/// SplitMix64: small, fast, and the same sequence on every machine.
struct Gen {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A number in `range`, both ends included.
    mutating func int(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }

    mutating func bool() -> Bool { next() & 1 == 1 }

    mutating func pick<C: Collection>(_ options: C) -> C.Element where C.Index == Int {
        options[options.startIndex + int(0...(options.count - 1))]
    }

    mutating func string(from alphabet: [Character], length: ClosedRange<Int>) -> String {
        String((0..<int(length)).map { _ in pick(alphabet) })
    }
}

enum Prop {
    static let seed = UInt64(ProcessInfo.processInfo.environment["HANDZOFF_PROP_SEED"] ?? "") ?? 20261214
    static let runs = Int(ProcessInfo.processInfo.environment["HANDZOFF_PROP_RUNS"] ?? "") ?? 300
}

/// Checks `property` against `Prop.runs` inputs from `generate`. On the first
/// failure it shrinks the input (keeps the first smaller candidate that still
/// fails, until none does) and reports it with the seed. Each property gets its
/// own sequence, so adding one does not change the inputs of the others.
func forAll<Value>(_ name: String,
                   _ generate: (inout Gen) -> Value,
                   shrink: (Value) -> [Value] = { _ in [] },
                   file: String = #file, line: Int = #line,
                   _ property: (Value) -> Bool) {
    var gen = Gen(seed: Prop.seed ^ UInt64(truncatingIfNeeded: name.hashValueStable))
    for run in 0..<Prop.runs {
        var value = generate(&gen)
        guard !property(value) else { continue }
        var steps = 0
        shrinking: while steps < 500 {
            for smaller in shrink(value) where !property(smaller) {
                value = smaller
                steps += 1
                continue shrinking
            }
            break
        }
        check(false, "\(name): fails on run \(run) (HANDZOFF_PROP_SEED=\(Prop.seed)), shrunk input: \(String(reflecting: value))",
              file: file, line: line)
        return
    }
    check(true, name)
}

extension String {
    /// FNV-1a: `hashValue` changes per process, this does not.
    var hashValueStable: UInt64 {
        utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0100_0000_01B3 }
    }

    /// The string with one character removed, each position in turn.
    var droppingOne: [String] {
        indices.map { i in var s = self; s.remove(at: i); return s }
    }
}

extension Array {
    var droppingOne: [[Element]] {
        indices.map { i in var a = self; a.remove(at: i); return a }
    }
}

// ---- Repo map ----

/// Characters a user can type into the Settings repo map, separators and
/// whitespace included, so the parser meets the text as people write it.
private let repoMapAlphabet: [Character] = Array("AbZ09_-.=,, ,=\t\n\n#é*@]$")

func testRepoMapProperties() {
    forAll("repo map: what the app writes reads back as the same map",
           { $0.string(from: repoMapAlphabet, length: 0...40) }, shrink: \.droppingOne) { text in
        let map = RepoMap.parse(text)
        return RepoMap.parse(RepoMap.format(map)) == map
    }

    // The engine reads `state/ui_repomap` with a simpler parser: project is
    // the text before the first `=` without spaces, the value is the rest
    // untouched (engine/bin/handzoff, "state/ui_repomap replaces the whole
    // map"). The two agree as long as the app only writes lines of this
    // shape; tests/engine/properties.sh checks the engine against it.
    forAll("repo map: every written line is PROJECT=repo,repo with nothing to trim",
           { $0.string(from: repoMapAlphabet, length: 0...40) }, shrink: \.droppingOne) { text in
        let written = RepoMap.format(RepoMap.parse(text))
        return written.isEmpty || written.split(separator: "\n", omittingEmptySubsequences: false).allSatisfy { line in
            guard let eq = line.firstIndex(of: "=") else { return false }
            let project = line[..<eq], repos = line[line.index(after: eq)...].split(separator: ",", omittingEmptySubsequences: false)
            return !project.isEmpty && !project.contains(where: \.isWhitespace)
                && !repos.isEmpty && repos.allSatisfy { repo in
                    !repo.isEmpty && repo.first?.isWhitespace == false && repo.last?.isWhitespace == false
                }
        }
    }
}

// ---- Panel navigation ----

private struct NavCase: CustomDebugStringConvertible {
    var stops: [NavStop]
    var cursor: NavCursor?
    var lastIndex: Int?
    var direction: NavDirection

    var debugDescription: String {
        let list = stops.map { "\($0.id)(\($0.leading ? "L," : "")\($0.actions))" }.joined(separator: " ")
        return "stops [\(list)] cursor \(cursor.map { "\($0.id):\($0.slot)" } ?? "nil") last \(lastIndex.map(String.init) ?? "nil") \(direction)"
    }

    /// Smaller cases: fewer stops (keeping the cursor's), fewer actions.
    var smaller: [NavCase] {
        var out: [NavCase] = []
        for (i, stop) in stops.enumerated() where stop.id != cursor?.id {
            var c = self; c.stops.remove(at: i); out.append(c)
        }
        for (i, stop) in stops.enumerated() where stop.actions > 0 {
            var c = self; c.stops[i] = NavStop(id: stop.id, actions: stop.actions - 1, leading: stop.leading); out.append(c)
        }
        return out
    }
}

private func navStops(_ g: inout Gen) -> [NavStop] {
    (0..<g.int(0...6)).map { NavStop(id: "s\($0)", actions: g.int(0...3), leading: g.bool()) }
}

/// A cursor the panel can be in: on a stop at one of its slots, on a stop
/// that has left the list (a settled row) with where it was, or none.
private func navCase(_ g: inout Gen) -> NavCase {
    let stops = navStops(&g)
    let direction = g.pick([NavDirection.up, .down, .left, .right])
    let kind = g.int(0...4)
    switch kind {
    case 0: return NavCase(stops: stops, cursor: nil, lastIndex: nil, direction: direction)
    case 1: return NavCase(stops: stops, cursor: NavCursor(id: "gone"), lastIndex: g.int(-1...7), direction: direction)
    default:
        guard let stop = stops.isEmpty ? nil : g.pick(stops) else {
            return NavCase(stops: stops, cursor: nil, lastIndex: nil, direction: direction)
        }
        // kind 4: the row lost actions (or its leading one) while the cursor sat on them
        let slot = kind == 4 ? g.int(-1...5) : g.int((stop.leading ? -1 : 0)...stop.actions)
        return NavCase(stops: stops, cursor: NavCursor(id: stop.id, slot: slot), lastIndex: nil, direction: direction)
    }
}

/// The cursor names a stop in the list and a slot that stop has.
private func valid(_ cursor: NavCursor, in stops: [NavStop]) -> Bool {
    guard let stop = stops.first(where: { $0.id == cursor.id }) else { return false }
    return ((stop.leading ? -1 : 0)...stop.actions).contains(cursor.slot)
}

func testPanelNavigationProperties() {
    forAll("navigation: the cursor only ever lands on a stop and slot that exist", navCase, shrink: \.smaller) { c in
        guard case .cursor(let next) = PanelNavigation.move(c.direction, from: c.cursor, in: c.stops, lastIndex: c.lastIndex)
        else { return true }
        return valid(next, in: c.stops)
    }

    forAll("navigation: up and down step one stop and start it at its own slot", navCase, shrink: \.smaller) { c in
        guard c.direction == .up || c.direction == .down,
              let from = c.cursor, let i = c.stops.firstIndex(where: { $0.id == from.id }),
              case .cursor(let next) = PanelNavigation.move(c.direction, from: from, in: c.stops)
        else { return true }
        return next.slot == 0 && next.id == c.stops[i + (c.direction == .down ? 1 : -1)].id
    }

    forAll("navigation: down then up comes back, and so does right then left", navCase, shrink: \.smaller) { c in
        guard let from = c.cursor, valid(from, in: c.stops) else { return true }
        let (there, back): (NavDirection, NavDirection) = switch c.direction {
        case .down: (.down, .up)
        case .up: (.up, .down)
        case .right: (.right, .left)
        case .left: (.left, .right)
        }
        guard case .cursor(let moved) = PanelNavigation.move(there, from: from, in: c.stops) else { return true }
        let expected = (there == .up || there == .down) ? NavCursor(id: from.id) : from
        return PanelNavigation.move(back, from: moved, in: c.stops) == .cursor(expected)
    }

    forAll("navigation: the tab bar stays within its tabs", { g in
        (count: g.int(1...5), index: g.int(0...4), direction: g.pick([NavDirection.up, .down, .left, .right]))
    }) { c in
        let index = min(c.index, c.count - 1)
        return (0..<c.count).contains(PanelNavigation.tab(c.direction, from: index, count: c.count))
    }
}

func testProperties() {
    testRepoMapProperties()
    testPanelNavigationProperties()
}
