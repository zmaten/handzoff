import AppKit

// Frames a raw panel snapshot for the README: a backdrop (the wallpaper still
// from wallpaper.swift, cropped to fill, or a gradient without one), a dark
// menu bar strip carrying the status item, the panel hanging below it with
// rounded corners and a shadow. The panel is a 2x render, the status item
// (HANDZOFF_SNAPSHOT_MENUBAR) a transparent 4x one, shown large on purpose.
//
//   swift Screenshots/frame.swift <panel.png> <status-item.png> <out.png> [wallpaper.png]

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
let margin: CGFloat = 120, barH = CGFloat(item.pixelsHigh), gap: CGFloat = 24
let W = pw + margin * 2, H = barH + gap + ph + margin
let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
NSGraphicsContext.current!.imageInterpolation = .high

func rgb(_ h: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16 & 0xFF) / 255, green: CGFloat(h >> 8 & 0xFF) / 255,
            blue: CGFloat(h & 0xFF) / 255, alpha: 1)
}
let canvas = NSRect(x: 0, y: 0, width: W, height: H)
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

// menu bar strip
let bar = NSRect(x: 0, y: H - barH, width: W, height: barH)
NSColor(white: 0.16, alpha: 1).setFill(); bar.fill()
let iw = CGFloat(item.pixelsWide)
NSImage(cgImage: item.cgImage!, size: NSSize(width: iw, height: barH))
    .draw(in: NSRect(x: (W - iw) / 2, y: bar.minY, width: iw, height: barH))

// panel with shadow and rounded corners
let frame = NSRect(x: margin, y: margin, width: pw, height: ph)
let shape = NSBezierPath(roundedRect: frame, xRadius: 32, yRadius: 32)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
shadow.shadowBlurRadius = 60
shadow.shadowOffset = NSSize(width: 0, height: -20)
shadow.set()
NSColor.black.setFill(); shape.fill()
NSGraphicsContext.restoreGraphicsState()
NSGraphicsContext.saveGraphicsState()
shape.addClip()
NSImage(cgImage: panel.cgImage!, size: frame.size).draw(in: frame)
NSGraphicsContext.restoreGraphicsState()
let rim = NSBezierPath(roundedRect: frame.insetBy(dx: 1, dy: 1), xRadius: 31, yRadius: 31)
rim.lineWidth = 2
NSColor.white.withAlphaComponent(0.14).setStroke(); rim.stroke()

NSGraphicsContext.restoreGraphicsState()
try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[3]))
print("framed \(args[3]) \(Int(W))x\(Int(H))")
