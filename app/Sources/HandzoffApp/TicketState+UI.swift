import SwiftUI
import HandzoffCore

/// The only place a tone becomes a colour. System semantic colours so the
/// board adapts to light/dark and to the glass behind it.
extension StateTone {
    /// How much more saturated than the system colours the row background
    /// wash is. 1 = the plain system colours. Text and icons keep the plain
    /// colours: raising saturation at full brightness darkens them (red and
    /// purple lost ~10% lightness), which hurts legibility.
    static let saturationBoost: CGFloat = 1.15

    /// Strength of a row's background wash in its state colour (0…1), shown
    /// while work exists on disk or in flight.
    static let rowWashOpacity: Double = 0.12

    /// Text, icons and the menu bar: the plain system colours.
    var color: Color {
        switch self {
        case .error: return .red
        case .warning: return .orange
        case .attention: return .purple
        case .running: return .blue
        case .queued: return .secondary
        case .complete: return .green
        }
    }

    /// Row background wash: the same hue, more saturated.
    var washColor: Color {
        switch self {
        case .error: return Self.boosted(.systemRed)
        case .warning: return Self.boosted(.systemOrange)
        case .attention: return Self.boosted(.systemPurple)
        case .running: return Self.boosted(.systemBlue)
        case .queued: return .secondary
        case .complete: return Self.boosted(.systemGreen)
        }
    }

    /// The system colour, still resolved per appearance (light/dark), with its
    /// saturation raised by `saturationBoost`.
    private static func boosted(_ base: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            var resolved = base
            appearance.performAsCurrentDrawingAppearance {
                resolved = base.usingColorSpace(.sRGB) ?? base
            }
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            resolved.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            return NSColor(colorSpace: .sRGB, hue: h, saturation: min(1, s * saturationBoost),
                           brightness: b, alpha: a)
        })
    }
}

extension TicketState {
    /// Hue carries the tone; the icon carries the stage. Two attention states
    /// get their own hue so one purple does not stand for three different
    /// asks: a review is teal, a finished analysis is indigo (questions keep
    /// the purple), and paused is grey because it asks nothing
    /// until you choose to resume it.
    var color: Color {
        switch self {
        case .needsReview, .prFeedback: return .teal
        case .paused: return .gray
        case .analyzed: return .indigo
        default: return tone.color
        }
    }

    /// Row background wash, matching `color`.
    var washColor: Color {
        switch self {
        case .needsReview, .prFeedback: return Color(nsColor: .systemTeal)
        case .paused: return Color(nsColor: .systemGray)
        case .analyzed: return Color(nsColor: .systemIndigo)
        default: return tone.washColor
        }
    }

    var symbol: String {
        switch self {
        case .settled: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .inconclusive: return "testtube.2"
        case .needsInput: return "questionmark.bubble.fill"
        case .needsReview: return "text.magnifyingglass"
        case .tested: return "checkmark.seal.fill"
        case .implementing: return "hammer.fill"
        case .testing: return "testtube.2"
        case .analyzing: return "doc.text"
        case .paused: return "pause.fill"
        case .new: return "sparkles"
        case .analyzed: return "doc.text.fill"
        case .idle: return "circle.dotted"
        case .inReview: return "arrow.triangle.pull"
        case .prFeedback: return "text.bubble.fill"
        case .prFailing: return "xmark.octagon.fill"
        }
    }
}
