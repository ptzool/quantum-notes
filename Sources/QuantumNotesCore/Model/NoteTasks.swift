import Foundation

/// Task list items (`- [ ] text`, `- [x] text`) found in note bodies.
public struct NoteTask: Equatable, Identifiable, Sendable {
    public let noteID: UUID
    /// Zero-based line in the note body.
    public let line: Int
    public let text: String
    public let isDone: Bool

    public var id: String { "\(noteID.uuidString)#\(line)" }
}

public enum NoteTasks {
    private static let pattern = try! NSRegularExpression(pattern: #"^(\s*[-*+]\s+)\[([ xX])\](\s+.*|)$"#)

    /// Tasks of one note, in order. Lines inside fenced code blocks are not tasks.
    public static func tasks(in note: Note) -> [NoteTask] {
        var result: [NoteTask] = []
        var inFence = false
        for (index, line) in note.body.components(separatedBy: "\n").enumerated() {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle(); continue }
            guard !inFence, let match = parse(line) else { continue }
            result.append(NoteTask(noteID: note.id, line: index, text: match.text, isDone: match.isDone))
        }
        return result
    }

    /// Open (or all) tasks of the given notes, in the order of the notes.
    public static func tasks<S: Sequence>(in notes: S, includeDone: Bool = false) -> [NoteTask] where S.Element == Note {
        notes.flatMap { tasks(in: $0) }.filter { includeDone || !$0.isDone }
    }

    /// Number of open tasks, cheap enough to run for every note on each change.
    public static func openCount(in note: Note) -> Int {
        tasks(in: note).filter { !$0.isDone }.count
    }

    /// The body with the task on `line` set to `done`, or nil when that line is not a task.
    public static func setDone(_ done: Bool, atLine line: Int, in body: String) -> String? {
        var lines = body.components(separatedBy: "\n")
        guard lines.indices.contains(line), let match = parse(lines[line]), match.isDone != done else { return nil }
        let rest = match.rest
        lines[line] = "\(match.prefix)[\(done ? "x" : " ")]\(rest)"
        return lines.joined(separator: "\n")
    }

    private static func parse(_ line: String) -> (prefix: String, isDone: Bool, rest: String, text: String)? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = pattern.firstMatch(in: line, range: range),
              let prefixRange = Range(match.range(at: 1), in: line),
              let markRange = Range(match.range(at: 2), in: line),
              let restRange = Range(match.range(at: 3), in: line) else { return nil }
        let rest = String(line[restRange])
        return (String(line[prefixRange]), line[markRange] != " ", rest, rest.trimmingCharacters(in: .whitespaces))
    }
}
