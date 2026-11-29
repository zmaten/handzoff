import CoreGraphics
import Foundation

/// Minimal parser for SVG path data using absolute `M`, `L`, `C` and `Z`
/// commands — what the Handzoff artwork (`Icon/handzoff-source.svg`) uses.
/// Returns nil on anything else, so a changed source fails loudly in tests.
public enum SVGPath {
    /// - Parameter flipHeight: viewBox height; y is flipped into a bottom-up
    ///   coordinate space (AppKit) when given.
    public static func cgPath(_ d: String, flipHeight: CGFloat? = nil) -> CGPath? {
        var tokens: [Substring] = []
        var i = d.startIndex
        while i < d.endIndex {
            let c = d[i]
            if "MLCZ".contains(c) {
                tokens.append(d[i...i]); i = d.index(after: i)
            } else if c == "-" || c == "." || c.isNumber {
                var j = d.index(after: i)
                while j < d.endIndex, d[j].isNumber || d[j] == "." || d[j] == "e" { j = d.index(after: j) }
                tokens.append(d[i..<j]); i = j
            } else if c == " " || c == "," || c.isNewline {
                i = d.index(after: i)
            } else {
                return nil
            }
        }
        let path = CGMutablePath()
        var command: Character?
        var numbers: [CGFloat] = []
        func point(_ k: Int) -> CGPoint {
            let y = numbers[k + 1]
            return CGPoint(x: numbers[k], y: flipHeight.map { $0 - y } ?? y)
        }
        func flush() -> Bool {
            guard let command else { return numbers.isEmpty }
            switch command {
            case "M", "L":
                guard numbers.count >= 2, numbers.count % 2 == 0 else { return false }
                for k in stride(from: 0, to: numbers.count, by: 2) {
                    if command == "M" && k == 0 { path.move(to: point(k)) } else { path.addLine(to: point(k)) }
                }
            case "C":
                guard numbers.count >= 6, numbers.count % 6 == 0 else { return false }
                for k in stride(from: 0, to: numbers.count, by: 6) {
                    path.addCurve(to: point(k + 4), control1: point(k), control2: point(k + 2))
                }
            case "Z":
                guard numbers.isEmpty else { return false }
                path.closeSubpath()
            default:
                return false
            }
            numbers.removeAll()
            return true
        }
        for token in tokens {
            if let c = token.first, "MLCZ".contains(c), token.count == 1 {
                guard flush() else { return nil }
                command = c
                if c == "Z" { guard flush() else { return nil }; command = nil }
            } else if let value = Double(token) {
                guard command != nil else { return nil }
                numbers.append(CGFloat(value))
            } else {
                return nil
            }
        }
        guard flush(), !path.isEmpty else { return nil }
        return path
    }
}
