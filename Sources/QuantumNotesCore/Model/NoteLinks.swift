import Foundation

/// `[[Cím]]` and `[[Cím|megjelenő szöveg]]` links between notes, resolved by title.
public enum NoteLinks {
    public struct Link: Equatable, Sendable {
        /// Range of the whole `[[...]]` in UTF-16 units (usable with NSString and NSTextView).
        public let range: NSRange
        public let target: String
        public let label: String
    }

    private static let pattern = try! NSRegularExpression(pattern: #"\[\[([^\[\]|\n]+)(?:\|([^\[\]\n]+))?\]\]"#)

    public static func parse(_ text: String) -> [Link] {
        let whole = NSRange(text.startIndex..., in: text)
        return pattern.matches(in: text, range: whole).compactMap { match in
            guard let targetRange = Range(match.range(at: 1), in: text) else { return nil }
            let target = text[targetRange].trimmingCharacters(in: .whitespaces)
            guard !target.isEmpty else { return nil }
            let label = Range(match.range(at: 2), in: text).map { String(text[$0]).trimmingCharacters(in: .whitespaces) } ?? target
            return Link(range: match.range, target: target, label: label)
        }
    }

    /// The note a link points at: case- and accent-insensitive title match, newest first on ties.
    public static func resolve<S: Sequence>(_ target: String, in notes: S) -> Note? where S.Element == Note {
        let wanted = fold(target)
        return notes.filter { fold($0.title) == wanted }.max { $0.modifiedAt < $1.modifiedAt }
    }

    /// Notes whose body links to `note`, excluding the note itself.
    public static func backlinks<S: Sequence>(to note: Note, in notes: S) -> [Note] where S.Element == Note {
        let all = Array(notes)
        guard !note.title.isEmpty else { return [] }
        return all.filter { other in
            other.id != note.id && parse(other.body).contains { resolve($0.target, in: all)?.id == note.id }
        }
        .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
}
