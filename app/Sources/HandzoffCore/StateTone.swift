import CoreGraphics
import Foundation

/// What a row's hue means. One tone per meaning, so the board reads as
/// "who must act next" rather than "which of twelve statuses is this".
///
/// Stage is carried by the state icon, position in the pipeline by the row's
/// meter, and workitem type by the row texture — hue is not asked to
/// encode any of those.
public enum StateTone: String, CaseIterable, Sendable {
    /// Something broke and needs triage.
    case error
    /// The result is not trustworthy enough to call a failure or a success.
    case warning
    /// The human is the blocker: an agent asked a question or wants a review,
    /// or finished work is parked waiting for you to carry it on.
    case attention
    /// An agent is working right now.
    case running
    /// Nothing has started yet — no agent, no artifacts on disk.
    case queued
    /// Verified or closed.
    case complete
}

extension TicketState {
    public var tone: StateTone {
        switch self {
        case .failed, .prFailing: return .error
        case .inconclusive: return .warning
        case .needsInput, .needsReview, .analyzed, .paused, .prFeedback: return .attention
        case .analyzing, .implementing, .testing: return .running
        case .new, .idle: return .queued
        case .tested, .inReview, .settled: return .complete
        }
    }
}

extension TicketState {
    /// Board position inside a group. Call-to-action states lead, then the
    /// pipeline runs backwards from finished work to untouched work — so the
    /// rows that need a human are never buried under rows that do not.
    public var displayRank: Int {
        switch self {
        case .failed: return 0
        case .prFailing: return 1
        case .inconclusive: return 2
        case .needsInput: return 3
        case .prFeedback: return 4
        case .needsReview: return 5
        case .analyzed: return 6
        case .paused: return 7
        case .inReview: return 8
        case .tested: return 9
        case .testing: return 10
        case .implementing: return 11
        case .analyzing: return 12
        case .new: return 13
        case .idle: return 14
        case .settled: return 1000
        }
    }
}

extension TicketState {
    /// True when the workflow cannot advance without the human: a failure to
    /// triage or a decision to make. Rows in this block are shown first.
    public var needsYou: Bool {
        tone == .error || tone == .warning || tone == .attention
    }
}

extension TicketState {
    /// Pipeline position drawn as the row's meter. Running and finished
    /// states have a fixed position; interrupted states (paused, needs input,
    /// failed) take the position of the phase they stopped in, which is the
    /// only thing that makes the line informative rather than decorative.
    public static func progress(for state: TicketState,
                                mode: String? = nil,
                                phase: ErrorPhase? = nil) -> CGFloat {
        switch state {
        case .new, .idle, .settled: return 0
        case .analyzing: return 0.25
        case .analyzed: return 0.4
        case .implementing: return 0.55
        // a pull request says nothing about the test phase; the store raises
        // this to the end of the pipeline when a test run passed
        case .needsReview, .inReview, .prFeedback, .prFailing: return 0.7
        case .testing: return 0.85
        case .tested: return 1
        case .paused, .needsInput, .inconclusive: return fraction(forMode: mode)
        case .failed:
            if let phase { return fraction(forPhase: phase) }
            return fraction(forMode: mode)
        }
    }

    /// Position of a phase in the pipeline. Unknown modes fall back to
    /// implementation, which is also the agents' default mode.
    public static func fraction(forMode mode: String?) -> CGFloat {
        switch mode {
        case "analyze": return 0.25
        case "test": return 0.85
        default: return 0.55
        }
    }

    public static func fraction(forPhase phase: ErrorPhase) -> CGFloat {
        switch phase {
        case .analysis: return 0.25
        case .testing: return 0.85
        case .implementation, .review: return 0.55
        }
    }
}

/// The row meter as three phase segments (analyse, implement, test).
public struct PhaseSegments: Equatable, Sendable {
    /// Segments fully done, counted from analyse.
    public let done: Int
    /// The segment running or stopped in, if any.
    public let active: Int?

    public init(done: Int, active: Int?) {
        self.done = done
        self.active = active
    }

    /// Reads the pipeline position from `TicketState.progress`: the
    /// running/stopped positions (0.25, 0.55, 0.85) sit inside a phase, the
    /// finished ones (0.4, 0.7, 1) close it.
    public init(progress: CGFloat) {
        switch progress {
        case ..<0.01: self.init(done: 0, active: nil)
        case ..<0.3: self.init(done: 0, active: 0)
        case ..<0.5: self.init(done: 1, active: nil)
        case ..<0.6: self.init(done: 1, active: 1)
        case ..<0.8: self.init(done: 2, active: nil)
        case ..<0.99: self.init(done: 2, active: 2)
        default: self.init(done: 3, active: nil)
        }
    }
}
