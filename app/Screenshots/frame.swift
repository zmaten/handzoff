import AppKit

// Frames a raw panel snapshot for the README: a backdrop (the wallpaper still
// from wallpaper.swift, cropped to fill, or a gradient without one), a dark
// menu bar strip carrying the status item, the panel hanging below it with
// rounded corners and a shadow. All inputs are 2x renders.
//
//   swift Screenshots/frame.swift <panel.png> <menubar-preview.png> <out.png> [wallpaper.png]

let args = CommandLine.arguments
guard args.count == 4 || args.count == 5 else {
    fatalError("usage: frame.swift panel.png menubar.png out.png [wallpaper.png]")
}
func load(_ p: String) -> NSBitmapImageRep {
    NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: p)))!
}
let panel = load(args[1])
let menubar = load(args[2])

// Status item from --menubar-preview: dark row, "failed" tone (red hands),
// cropped to the hands so the count can be drawn for this board.
let mbRow = menubar.pixelsHigh / 2
let hands = menubar.cgImage!.cropping(to: CGRect(x: 1146, y: mbRow + 12, width: 108, height: 64))!
// one empty column of the same row, stretched into the strip, so the strip
// and the cropped item share the exact same pixels and color handling
let menuStrip = menubar.cgImage!.cropping(to: CGRect(x: 1146, y: mbRow + 12, width: 1, height: 64))!

let pw = CGFloat(panel.pixelsWide), ph = CGFloat(panel.pixelsHigh)
let margin: CGFloat = 120, barH: CGFloat = 64, gap: CGFloat = 24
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
NSImage(cgImage: menuStrip, size: NSSize(width: 1, height: 64)).draw(in: bar)
let count = "11" as NSString
let font = NSFont.systemFont(ofSize: 32, weight: .semibold)
let countSize = count.size(withAttributes: [.font: font])
let itemW = 108 + 6 + countSize.width
let itemX = W / 2 - itemW / 2
NSImage(cgImage: hands, size: NSSize(width: 108, height: 64))
    .draw(in: NSRect(x: itemX, y: bar.minY, width: 108, height: 64))
count.draw(at: NSPoint(x: itemX + 114, y: bar.midY - countSize.height / 2),
           withAttributes: [.font: font, .foregroundColor: rgb(0xFF453A)])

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
