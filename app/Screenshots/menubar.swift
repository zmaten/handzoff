import AppKit

// README image of the status item's tones: four states from the
// --menubar-preview sheet, on dark and light menu bars, labelled, on a card
// over the same backdrop as the panel screenshots.
//
//   swift Screenshots/menubar.swift <menubar-preview.png> <out.png> [wallpaper.png]

let args = CommandLine.arguments
guard args.count == 3 || args.count == 4 else {
    fatalError("usage: menubar.swift menubar-preview.png out.png [wallpaper.png]")
}
func load(_ p: String) -> NSBitmapImageRep {
    NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: p)))!
}
let sheet = load(args[1])
let source = sheet.cgImage!
// sheet layout (writeMenubarPreview): 6 columns of 280 px, light row on top,
// dark row below, 88 px each
let cellW = sheet.pixelsWide / 6, rowH = sheet.pixelsHigh / 2
let states: [(column: Int, title: String, detail: String)] = [
    (0, "Quiet", "nothing running"),
    (2, "Running", "agents at work"),
    (3, "Needs you", "a question or a review"),
    (4, "Failed", "a run failed"),
]

let colW: CGFloat = 340, margin: CGFloat = 80, pad: CGFloat = 40
let labelH: CGFloat = 100
let cardW = colW * CGFloat(states.count), cardH = CGFloat(rowH) * 2 + labelH
let W = cardW + (margin + pad) * 2, H = cardH + (margin + pad) * 2
let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
NSGraphicsContext.current!.imageInterpolation = .high

let canvas = NSRect(x: 0, y: 0, width: W, height: H)
if args.count == 4 {
    let wall = load(args[3])
    let ww = CGFloat(wall.pixelsWide), wh = CGFloat(wall.pixelsHigh)
    let k = max(W / ww, H / wh)
    NSImage(cgImage: wall.cgImage!, size: NSSize(width: ww, height: wh))
        .draw(in: NSRect(x: (W - ww * k) / 2, y: (H - wh * k) / 2, width: ww * k, height: wh * k))
} else {
    NSGradient(colors: [NSColor(srgbRed: 0.14, green: 0.19, blue: 0.31, alpha: 1),
                        NSColor(srgbRed: 0.09, green: 0.07, blue: 0.16, alpha: 1)])!.draw(in: canvas, angle: -60)
}

// card
let card = NSRect(x: margin, y: margin, width: cardW + pad * 2, height: cardH + pad * 2)
let shape = NSBezierPath(roundedRect: card, xRadius: 32, yRadius: 32)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
shadow.shadowBlurRadius = 60
shadow.shadowOffset = NSSize(width: 0, height: -20)
shadow.set()
NSColor(white: 0.16, alpha: 1).setFill(); shape.fill()
NSGraphicsContext.restoreGraphicsState()

// two strips: dark (top) and light, each the full card width
let inner = card.insetBy(dx: pad, dy: pad)
for (i, sheetRow) in [1, 0].enumerated() {   // sheet row 1 = dark, 0 = light
    let y = inner.maxY - CGFloat(rowH) * CGFloat(i + 1)
    let strip = NSRect(x: inner.minX, y: y, width: inner.width, height: CGFloat(rowH))
    // background: one empty column of that sheet row, stretched
    let blank = source.cropping(to: CGRect(x: 2, y: sheetRow * rowH, width: 1, height: rowH))!
    let clip = NSBezierPath(roundedRect: strip, xRadius: 16, yRadius: 16)
    NSGraphicsContext.saveGraphicsState()
    clip.addClip()
    NSImage(cgImage: blank, size: NSSize(width: 1, height: rowH)).draw(in: strip)
    for (col, state) in states.enumerated() {
        let cell = source.cropping(to: CGRect(x: state.column * cellW, y: sheetRow * rowH,
                                              width: cellW, height: rowH))!
        let x = strip.minX + colW * CGFloat(col) + (colW - CGFloat(cellW)) / 2 + 40
        NSImage(cgImage: cell, size: NSSize(width: cellW, height: rowH))
            .draw(in: NSRect(x: x, y: y, width: CGFloat(cellW), height: CGFloat(rowH)))
    }
    NSGraphicsContext.restoreGraphicsState()
}

// labels
let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 30, weight: .semibold),
                                            .foregroundColor: NSColor.white]
let detail: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24),
                                             .foregroundColor: NSColor(white: 0.7, alpha: 1)]
for (col, state) in states.enumerated() {
    let cx = inner.minX + colW * (CGFloat(col) + 0.5)
    for (text, attrs, dy) in [(state.title, title, 46.0), (state.detail, detail, 8.0)] {
        let s = text as NSString
        let size = s.size(withAttributes: attrs)
        s.draw(at: NSPoint(x: cx - size.width / 2, y: inner.minY + dy), withAttributes: attrs)
    }
}

NSGraphicsContext.restoreGraphicsState()
try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
print("menubar \(args[2]) \(Int(W))x\(Int(H))")
