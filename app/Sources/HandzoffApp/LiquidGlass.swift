import AppKit

/// Liquid Glass (macOS 26+) with a graceful fallback.
///
/// `NSGlassEffectView` embeds its `contentView` in a dynamic glass effect that
/// samples what is behind the window. On older systems the app keeps its
/// previous look: a plain rounded, masked layer.
enum LiquidGlass {
    /// Whether the running system can render liquid glass.
    @MainActor
    static var isAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    /// Wraps `content` in a glass surface of `size`. Callers must set the
    /// returned view's frame (or let AppKit size it as a window content view).
    @MainActor
    static func container(around content: NSView,
                          size: NSSize,
                          cornerRadius: CGFloat = 12,
                          style: Style = .regular) -> NSView {
        content.frame = NSRect(origin: .zero, size: size)
        content.autoresizingMask = [.width, .height]

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = style == .clear ? .clear : .regular
            glass.cornerRadius = cornerRadius
            glass.frame = NSRect(origin: .zero, size: size)
            glass.contentView = content
            // cornerRadius alone only rounds the glass rim: the glass fill can
            // still paint the full window rectangle, leaving square corners
            // around the rounded edge. Clip the whole view to the same shape.
            glass.wantsLayer = true
            glass.layer?.cornerRadius = cornerRadius
            glass.layer?.cornerCurve = .continuous
            glass.layer?.masksToBounds = true
            // No layer shadow: a layer shadow only renders outside its
            // shadowPath, which is the window rect — so it is clipped away
            // entirely while the path matches, and renders INSIDE the window
            // as dark wedges once the panel resizes and the path goes stale.
            return glass
        }

        content.wantsLayer = true
        content.layer?.cornerRadius = cornerRadius
        content.layer?.masksToBounds = true
        return content
    }

    enum Style {
        case regular
        case clear
    }
}
