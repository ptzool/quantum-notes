import Foundation

/// A GitHub-style Markdown table: a header row, a separator row (`|---|:-:|`) and body rows.
public struct MarkdownTable: Equatable, Sendable {
    public enum Alignment: Equatable, Sendable { case leading, center, trailing }

    public let header: [String]
    public let alignments: [Alignment]
    public let rows: [[String]]

    public var columnCount: Int { header.count }

    /// Reads a table that starts at `lines[start]`. Returns it with the number of lines it uses,
    /// or nil when the lines there are not a table. Body rows are padded or cut to the header width.
    public static func parse(_ lines: [String], from start: Int) -> (table: MarkdownTable, lineCount: Int)? {
        guard start + 1 < lines.count, lines[start].contains("|"),
              let alignments = separator(lines[start + 1]) else { return nil }
        let header = cells(of: lines[start])
        guard header.count == alignments.count, !header.isEmpty else { return nil }
        var rows: [[String]] = []
        var index = start + 2
        while index < lines.count, lines[index].contains("|"), !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
            var row = cells(of: lines[index])
            if row.count < header.count { row += Array(repeating: "", count: header.count - row.count) }
            rows.append(Array(row.prefix(header.count)))
            index += 1
        }
        return (MarkdownTable(header: header, alignments: alignments, rows: rows), index - start)
    }

    private static func separator(_ line: String) -> [Alignment]? {
        let parts = cells(of: line)
        guard !parts.isEmpty else { return nil }
        var result: [Alignment] = []
        for part in parts {
            let core = part.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            guard !core.isEmpty, core.allSatisfy({ $0 == "-" }) else { return nil }
            switch (part.hasPrefix(":"), part.hasSuffix(":")) {
            case (true, true): result.append(.center)
            case (false, true): result.append(.trailing)
            default: result.append(.leading)
            }
        }
        return result
    }

    /// Splits a row at unescaped pipes; the optional outer pipes do not create empty cells.
    static func cells(of line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        var cells: [String] = []
        var current = ""
        var escaped = false
        for character in text {
            if escaped {
                current += character == "|" ? "|" : "\\\(character)"
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|" {
                cells.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        if escaped { current += "\\" }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty || !line.trimmingCharacters(in: .whitespaces).hasSuffix("|") {
            cells.append(current)
        }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
