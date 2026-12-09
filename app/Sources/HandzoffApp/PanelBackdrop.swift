import SwiftUI

/// How opaque the panel is: 0 keeps the full Liquid Glass look, 1 hides the
/// desktop behind a solid window background. Set from Settings, applied live.
enum PanelOpacity {
    static let key = "panelOpacity"
    static let `default` = 0.0
}

/// Lays the window background colour behind the panel at the chosen opacity,
/// inside the glass, so the glass rim and rounded corners stay as they are.
struct PanelBackdrop: ViewModifier {
    @AppStorage(PanelOpacity.key) private var opacity = PanelOpacity.default

    func body(content: Content) -> some View {
        content.background(Color(nsColor: .windowBackgroundColor).opacity(opacity))
    }
}
