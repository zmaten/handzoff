import Foundation

/// Jira issue types that change what the workflow offers.
///
/// An `Analysis` workitem is a deliverable in its own right: its output is an
/// implementation brief for a follow-up workitem, so implementing or testing it
/// in place makes no sense.
public enum TicketKind {
    public static func isAnalysis(_ issueType: String?) -> Bool {
        guard let raw = issueType?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return false }
        return raw.lowercased().hasPrefix("analysis")
    }
}
