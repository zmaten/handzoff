import AppKit
import SwiftUI

/// The pull request icon: two commits on the left joined by a line, one on
/// the right whose line turns back towards them — the glyph developers know
/// from the forge. SF Symbols has none (`arrow.triangle.pull` read as a stray
/// arrow at row size), so it is drawn here, once, for SwiftUI and AppKit.
///
/// Symbols travel through the app as names (state icons, menu entries,
/// settings panes); `AppSymbol.pullRequest` is the name that means this one,
/// and `SymbolImage`, `AppSymbol.nsImage` and `AppSymbol.menuImage` resolve
/// it where a name becomes a picture.
enum AppSymbol {
    static let pullRequest = "handzoff.pullrequest"

    /// An AppKit image for a symbol name: the drawn glyph or an SF Symbol.
    /// Template, so menus tint it like their own symbols.
    @MainActor
    static func nsImage(_ name: String, pointSize: CGFloat = 13) -> NSImage? {
        guard name == pullRequest else {
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)
        }
        let side = pointSize * 1.15
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(PullRequestGlyph.path(in: rect))
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(PullRequestGlyph.lineWidth(for: rect.width))
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Pull request"
        return image
    }

    /// The same for a SwiftUI menu, which takes only an `Image`.
    @MainActor
    static func menuImage(_ name: String) -> Image {
        name == pullRequest
            ? Image(nsImage: nsImage(name) ?? NSImage())
            : Image(systemName: name)
    }
}

/// `Image(systemName:)` that also knows `AppSymbol.pullRequest`. The drawn
/// glyph takes the frame of a hidden SF Symbol, so it follows the font like
/// the symbols around it, and strokes in the foreground style.
struct SymbolImage: View {
    let name: String

    init(_ name: String) { self.name = name }

    var body: some View {
        if name == AppSymbol.pullRequest {
            Image(systemName: "square")
                .hidden()
                .overlay(GeometryReader { geo in
                    PullRequestGlyph()
                        .stroke(style: StrokeStyle(lineWidth: PullRequestGlyph.lineWidth(for: geo.size.width),
                                                   lineCap: .round, lineJoin: .round))
                })
                .accessibilityLabel("Pull request")
        } else {
            Image(systemName: name)
        }
    }
}

/// The glyph's outline, on a 16-unit grid scaled to the rect.
struct PullRequestGlyph: Shape {
    func path(in rect: CGRect) -> Path { Path(Self.path(in: rect)) }

    static func lineWidth(for side: CGFloat) -> CGFloat { max(1, side * 1.5 / 16) }

    static func path(in rect: CGRect) -> CGPath {
        let side = min(rect.width, rect.height)
        let unit = side / 16
        let origin = CGPoint(x: rect.midX - side / 2, y: rect.midY - side / 2)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * unit, y: origin.y + y * unit)
        }
        let radius = 1.75 * unit
        let path = CGMutablePath()
        // the base branch: two commits and the line between them
        path.addEllipse(in: CGRect(x: p(4, 3.25).x - radius, y: p(4, 3.25).y - radius,
                                   width: radius * 2, height: radius * 2))
        path.addEllipse(in: CGRect(x: p(4, 12.75).x - radius, y: p(4, 12.75).y - radius,
                                   width: radius * 2, height: radius * 2))
        path.move(to: p(4, 5))
        path.addLine(to: p(4, 11))
        // the pull request: its head, and a line turning back to the base
        path.addEllipse(in: CGRect(x: p(12, 12.75).x - radius, y: p(12, 12.75).y - radius,
                                   width: radius * 2, height: radius * 2))
        path.move(to: p(12, 11))
        path.addLine(to: p(12, 6))
        path.addQuadCurve(to: p(9.5, 3.25), control: p(12, 3.25))
        path.addLine(to: p(7.5, 3.25))
        path.move(to: p(9.5, 1.25))
        path.addLine(to: p(7.5, 3.25))
        path.addLine(to: p(9.5, 5.25))
        return path
    }
}
