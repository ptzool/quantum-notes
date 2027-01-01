import Foundation

/// An ` ```ai ` block: an instruction for a local language model, written inside a note.
public struct AIBlock: Equatable, Sendable {
    /// Position among the note's `ai` blocks, in order.
    public let index: Int
    /// From the opening fence line through the closing fence line, including its newline.
    public let range: NSRange
    public let prompt: String
    /// The result directly below the block, from its opening to its closing marker line
    /// (including the newline of the latter). `nil` when there is none.
    public let resultRange: NSRange?
}

/// Finds `ai` blocks and places their results. A result sits right below its block between two
/// marker lines, so running the block again replaces the old result instead of piling up.
public enum AIBlocks {
    public static let openMarker = "<!-- ai -->"
    public static let closeMarker = "<!-- /ai -->"

    /// True for a fence info string that names the `ai` language.
    public static func isAIInfo(_ info: String) -> Bool {
        info.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map { $0.lowercased() == "ai" } ?? false
    }

    public static func isMarkerLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed == openMarker || trimmed == closeMarker
    }

    /// Complete blocks only: one that is not closed yet (still being typed) is not listed.
    /// Fences inside a result are skipped, so model output cannot create or break blocks.
    public static func blocks(in text: String) -> [AIBlock] {
        let nsText = text as NSString
        var found: [AIBlock] = []
        var open: (start: Int, isAI: Bool, bodyStart: Int)?
        var location = 0
        while location < nsText.length {
            let lineRange = nsText.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(lineRange)
            let line = nsText.substring(with: lineRange)
            guard line.hasPrefix("```") else { continue }
            guard let current = open else {
                let info = line.drop { $0 == "`" }.trimmingCharacters(in: .whitespacesAndNewlines)
                open = (lineRange.location, isAIInfo(info), NSMaxRange(lineRange))
                continue
            }
            open = nil
            guard current.isAI else { continue }
            let range = NSRange(location: current.start, length: NSMaxRange(lineRange) - current.start)
            let bodyRange = NSRange(location: current.bodyStart, length: lineRange.location - current.bodyStart)
            let result = resultRange(after: range, in: nsText)
            found.append(AIBlock(
                index: found.count, range: range,
                prompt: nsText.substring(with: bodyRange).trimmingCharacters(in: .whitespacesAndNewlines),
                resultRange: result))
            if let result { location = max(location, NSMaxRange(result)) }
        }
        return found
    }

    /// The block whose fences contain `location` (UTF-16 offset), if any.
    public static func block(containing location: Int, in text: String) -> AIBlock? {
        blocks(in: text).first { NSLocationInRange(location, $0.range) || location == NSMaxRange($0.range) }
    }

    private static func resultRange(after block: NSRange, in text: NSString) -> NSRange? {
        var location = NSMaxRange(block)
        guard location < text.length else { return nil }
        let first = text.lineRange(for: NSRange(location: location, length: 0))
        guard text.substring(with: first).trimmingCharacters(in: .whitespacesAndNewlines) == openMarker else { return nil }
        while location < text.length {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(line)
            if line.location > first.location,
               text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines) == closeMarker {
                return NSRange(location: first.location, length: location - first.location)
            }
        }
        return nil
    }

    /// `text` with the result of `block` replaced (or added below it) by `result`.
    public static func replacingResult(of block: AIBlock, with result: String, in text: String) -> String {
        let nsText = text as NSString
        var head = nsText.substring(to: NSMaxRange(block.range))
        if !head.hasSuffix("\n") { head += "\n" }
        let tail = nsText.substring(from: block.resultRange.map(NSMaxRange) ?? NSMaxRange(block.range))
        return head + openMarker + "\n" + result + "\n" + closeMarker + "\n" + tail
    }

    /// `text` without the result of `block`.
    public static func removingResult(of block: AIBlock, in text: String) -> String {
        guard let result = block.resultRange else { return text }
        return (text as NSString).replacingCharacters(in: result, with: "")
    }

    /// Makes model output safe to store: it must not contain the markers or start an `ai` block.
    public static func sanitize(_ output: String) -> String {
        output.components(separatedBy: "\n").map { line -> String in
            if isMarkerLine(line) { return "" }
            if line.hasPrefix("```"), isAIInfo(line.drop { $0 == "`" }.trimmingCharacters(in: .whitespaces)) {
                return "```text"
            }
            return line
        }.joined(separator: "\n")
    }

    /// The note as context for the model: every `ai` block and result removed, so instructions
    /// and earlier answers do not confuse it.
    public static func contextText(of text: String) -> String {
        var nsText = text as NSString
        for block in blocks(in: text).reversed() {
            let end = block.resultRange.map(NSMaxRange) ?? NSMaxRange(block.range)
            nsText = nsText.replacingCharacters(in: NSRange(location: block.range.location, length: end - block.range.location), with: "") as NSString
        }
        return (nsText as String).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
