import Foundation

/// A Markdown pipe table, read from its lines: the header row, the rows under
/// the separator, and each column's alignment. Cells keep their inline
/// Markdown; `\|` and a `|` inside backticks stay in the cell.
public struct MarkdownTable: Equatable, Sendable {
    public enum Alignment: Equatable, Sendable { case leading, center, trailing }

    public let header: [String]
    public let rows: [[String]]
    public let alignments: [Alignment]

    public var columns: Int { header.count }

    /// Nil unless the second line is a separator row (`|---|:--:|`). Rows
    /// shorter than the header are padded, longer ones cut, so every row has
    /// one cell per column.
    public static func parse(_ lines: [String]) -> MarkdownTable? {
        guard lines.count >= 2 else { return nil }
        let header = cells(lines[0])
        let separator = cells(lines[1])
        guard !header.isEmpty, separator.count == header.count,
              separator.allSatisfy(isSeparatorCell) else { return nil }
        let alignments = separator.map { cell -> Alignment in
            switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
            case (true, true): .center
            case (false, true): .trailing
            default: .leading
            }
        }
        let rows = lines.dropFirst(2).map { line -> [String] in
            let row = cells(line)
            return Array((row + Array(repeating: "", count: max(0, header.count - row.count)))
                .prefix(header.count))
        }
        return MarkdownTable(header: header, rows: rows, alignments: alignments)
    }

    /// The cells of one row, trimmed, without the outer pipes.
    public static func cells(_ line: String) -> [String] {
        var row = line.trimmingCharacters(in: .whitespaces)
        if row.hasPrefix("|") { row.removeFirst() }
        if row.hasSuffix("|") && !row.hasSuffix("\\|") { row.removeLast() }
        var cells: [String] = []
        var cell = ""
        var inCode = false
        var escaped = false
        for character in row {
            if escaped {
                // `\|` is a literal pipe; any other escape stays for the inline renderer
                if character != "|" { cell.append("\\") }
                cell.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "`" {
                inCode.toggle()
                cell.append(character)
            } else if character == "|" && !inCode {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(character)
            }
        }
        if escaped { cell.append("\\") }
        cells.append(cell.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func isSeparatorCell(_ cell: String) -> Bool {
        var body = Substring(cell)
        if body.hasPrefix(":") { body = body.dropFirst() }
        if body.hasSuffix(":") { body = body.dropLast() }
        return !body.isEmpty && body.allSatisfy { $0 == "-" }
    }
}
