import AppKit

// The repository's social preview (GitHub: Settings → Social preview), the
// card a link to the repository unfolds into: logo, name, one line of pitch
// and the board, 1280x640.
//
//   swift Screenshots/social.swift <logo.png> <board.png> <out.png>

let args = CommandLine.arguments
guard args.count == 4 else { fatalError("usage: social.swift logo.png board.png out.png") }
func load(_ p: String) -> NSImage { NSImage(contentsOfFile: p)! }
let logo = load(args[1]), board = load(args[2])

let W: CGFloat = 1280, H: CGFloat = 640
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
func rgb(_ h: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16 & 0xFF) / 255, green: CGFloat(h >> 8 & 0xFF) / 255,
            blue: CGFloat(h & 0xFF) / 255, alpha: 1)
}
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current!.imageInterpolation = .high
NSGradient(colors: [rgb(0x16233F), rgb(0x2B2148), rgb(0x120E22)])!
    .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -50)

// the board on the right, cut off by the bottom edge
let boardW: CGFloat = 500
let boardH = boardW * board.size.height / board.size.width
let boardRect = NSRect(x: W - boardW - 70, y: H - 60 - boardH, width: boardW, height: boardH)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.6)
shadow.shadowBlurRadius = 40
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.set()
let shape = NSBezierPath(roundedRect: boardRect, xRadius: 18, yRadius: 18)
NSColor.black.setFill(); shape.fill()
NSGraphicsContext.restoreGraphicsState()
NSGraphicsContext.saveGraphicsState()
shape.addClip()
board.draw(in: boardRect)
NSGraphicsContext.restoreGraphicsState()

// logo, name and pitch on the left
logo.draw(in: NSRect(x: 64, y: 400, width: 170, height: 170))
func text(_ string: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, at point: NSPoint) {
    NSAttributedString(string: string, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
    ]).draw(at: point)
}
text("Handzoff", size: 92, weight: .bold, color: .white, at: NSPoint(x: 76, y: 280))
text("Hand Jira tickets to coding agents.", size: 33, weight: .medium,
     color: NSColor.white.withAlphaComponent(0.92), at: NSPoint(x: 80, y: 220))
text("Watch them from the macOS menu bar.", size: 33, weight: .medium,
     color: NSColor.white.withAlphaComponent(0.92), at: NSPoint(x: 80, y: 176))
text("Sandboxed  ·  never pushes  ·  any model  ·  all local", size: 23, weight: .regular,
     color: NSColor.white.withAlphaComponent(0.62), at: NSPoint(x: 80, y: 92))
NSGraphicsContext.current!.flushGraphics()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[3]))
print("social \(args[3]) \(Int(W))x\(Int(H))")
