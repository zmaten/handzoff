import AppKit
import CoreImage

// Frames a raw panel snapshot for the README: a backdrop (the wallpaper still
// from wallpaper.swift, cropped to fill, or a gradient without one), a dark
// menu bar strip carrying the status item, the panel hanging below it with
// rounded corners and a shadow. The panel render is transparent where the
// glass shows through, so the glass is drawn here: the backdrop blurred and
// darkened under the panel's rounded shape. The panel is a 2x render, the status item
// (HANDZOFF_SNAPSHOT_MENUBAR) a transparent 4x one, shown large on purpose.
//
//
//   swift Screenshots/frame.swift <panel.png> <status-item.png> <out.png> [wallpaper.png]
//
// For the frames of a sequence (demo.sh): FRAME_PANEL_SLOT=<pixels> reserves
// that much height for the panel, so every frame has one size whatever its
// panel's, and FRAME_CAPTION=<text> writes a line under it.

let args = CommandLine.arguments
guard args.count == 4 || args.count == 5 else {
    fatalError("usage: frame.swift panel.png status-item.png out.png [wallpaper.png]")
}
func load(_ p: String) -> NSBitmapImageRep {
    NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: p)))!
}
let panel = load(args[1])
let item = load(args[2])

let pw = CGFloat(panel.pixelsWide), ph = CGFloat(panel.pixelsHigh)
let environment = ProcessInfo.processInfo.environment
let slot = max(ph, CGFloat(Double(environment["FRAME_PANEL_SLOT"] ?? "") ?? 0))
let caption = environment["FRAME_CAPTION"] ?? ""
let margin: CGFloat = 120, barH = CGFloat(item.pixelsHigh), gap: CGFloat = 24
let captionH: CGFloat = caption.isEmpty ? 0 : 60
let W = pw + margin * 2, H = barH + gap + slot + margin + captionH
func canvasRep() -> NSBitmapImageRep {
    NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H),
                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
}
func drawing(into rep: NSBitmapImageRep, _ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.imageInterpolation = .high
    body()
    NSGraphicsContext.current!.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
}

func rgb(_ h: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16 & 0xFF) / 255, green: CGFloat(h >> 8 & 0xFF) / 255,
            blue: CGFloat(h & 0xFF) / 255, alpha: 1)
}
let canvas = NSRect(x: 0, y: 0, width: W, height: H)
// the backdrop goes into its own bitmap first, so the glass can blur it
let backdrop = canvasRep()
drawing(into: backdrop) {
if args.count == 5 {
    // wallpaper, scaled to fill the canvas and centred
    let wall = load(args[4])
    let ww = CGFloat(wall.pixelsWide), wh = CGFloat(wall.pixelsHigh)
    let k = max(W / ww, H / wh)
    NSImage(cgImage: wall.cgImage!, size: NSSize(width: ww, height: wh))
        .draw(in: NSRect(x: (W - ww * k) / 2, y: (H - wh * k) / 2, width: ww * k, height: wh * k))
} else {
    NSGradient(colors: [rgb(0x23304F), rgb(0x3B2A55), rgb(0x18122A)])!.draw(in: canvas, angle: -60)
}
}
let blurred = CIContext().createCGImage(
    CIImage(cgImage: backdrop.cgImage!).clampedToExtent().applyingGaussianBlur(sigma: 30),
    from: CGRect(x: 0, y: 0, width: W, height: H))!

let out = canvasRep()
drawing(into: out) {
NSImage(cgImage: backdrop.cgImage!, size: canvas.size).draw(in: canvas)

// menu bar strip
let bar = NSRect(x: 0, y: H - barH, width: W, height: barH)
NSColor(white: 0.16, alpha: 1).setFill(); bar.fill()
let iw = CGFloat(item.pixelsWide)
NSImage(cgImage: item.cgImage!, size: NSSize(width: iw, height: barH))
    .draw(in: NSRect(x: (W - iw) / 2, y: bar.minY, width: iw, height: barH))

// panel with shadow and rounded corners
let frame = NSRect(x: margin, y: margin + captionH + slot - ph, width: pw, height: ph)
let shape = NSBezierPath(roundedRect: frame, xRadius: 32, yRadius: 32)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
shadow.shadowBlurRadius = 60
shadow.shadowOffset = NSSize(width: 0, height: -20)
shadow.set()
NSColor.black.setFill(); shape.fill()
NSGraphicsContext.restoreGraphicsState()
// glass: the backdrop under the panel, blurred and darkened
NSGraphicsContext.saveGraphicsState()
shape.addClip()
NSImage(cgImage: blurred, size: canvas.size).draw(in: canvas)
NSColor.black.withAlphaComponent(0.35).setFill(); frame.fill()
NSImage(cgImage: panel.cgImage!, size: frame.size).draw(in: frame)
NSGraphicsContext.restoreGraphicsState()
let rim = NSBezierPath(roundedRect: frame.insetBy(dx: 1, dy: 1), xRadius: 31, yRadius: 31)
rim.lineWidth = 2
NSColor.white.withAlphaComponent(0.14).setStroke(); rim.stroke()

// caption: one line on a dark pill, centred under the panel's slot
if !caption.isEmpty {
    let text = NSAttributedString(string: caption, attributes: [
        .font: NSFont.systemFont(ofSize: 38, weight: .semibold),
        .foregroundColor: NSColor.white,
    ])
    let size = text.size()
    let pill = NSRect(x: (W - size.width) / 2 - 36, y: (margin + captionH - size.height) / 2 - 20,
                      width: size.width + 72, height: size.height + 40)
    NSColor.black.withAlphaComponent(0.72).setFill()
    NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
    text.draw(at: NSPoint(x: pill.minX + 36, y: pill.minY + 20))
}
}
try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[3]))
print("framed \(args[3]) \(Int(W))x\(Int(H))")
