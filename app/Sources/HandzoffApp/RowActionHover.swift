import SwiftUI

/// Hover look for a row's action buttons (and its "more" menu): a rounded
/// highlight behind the one under the pointer, the icon at full strength and
/// slightly larger, so it reads as the thing that will be clicked rather than
/// part of the hovered row.
struct RowActionHover: ViewModifier {
    /// Highlight colour; pick one that contrasts with the hovered row.
    var tint: Color = .white
    /// The keyboard cursor is on this action: drawn like the pointer over it.
    var focused = false
    @UState private var pointerOver = false
    private var over: Bool { pointerOver || focused }

    func body(content: Content) -> some View {
        content
            .frame(width: 24, height: 24)
            .scaleEffect(over ? 1.12 : 1)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(tint.opacity(over ? 0.26 : 0))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(tint.opacity(over ? 0.45 : 0), lineWidth: 1)
            )
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: over)
            .onHover { pointerOver = $0 }
    }
}

/// A chip in a row that can be clicked (the findings count, the ticket key):
/// a capsule in its tint that fills in and gains a ring under the pointer, so
/// it reads as a button and not as a label. The view tree is
/// the same in both states; only opacities and the scale change.
struct ChipHover: ViewModifier {
    var tint: Color
    /// Fill of the capsule while the pointer is elsewhere.
    var rest: Double = 0.16
    @UState private var pointerOver = ProcessInfo.processInfo.environment["HANDZOFF_SNAPSHOT_HOVER"] == "1"

    func body(content: Content) -> some View {
        content
            .background(Capsule().fill(tint.opacity(pointerOver ? rest + 0.18 : rest)))
            // drawn inside the capsule: a collapsible chip is clipped to its bounds
            .overlay(Capsule().strokeBorder(tint.opacity(pointerOver ? 0.7 : 0), lineWidth: 1))
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.12), value: pointerOver)
            .onHover { pointerOver = $0 }
    }
}

extension View {
    func chipHover(tint: Color, rest: Double = 0.16) -> some View {
        modifier(ChipHover(tint: tint, rest: rest))
    }

    func rowActionHover(tint: Color = .white, focused: Bool = false) -> some View {
        modifier(RowActionHover(tint: tint, focused: focused))
    }
}
