import Foundation

/// Links between notes written as `[[Title]]`, `[[Title|label]]` or, surviving renames,
/// `[[id:3f2a9c1b7d4e|label]]`.
///
/// Title links are resolved by title (case- and accent-insensitive, newest note first on ties).
/// Id links name the note by the first 12 hex digits of its identifier, so they keep working
/// when the title changes; the label after `|` is only what the text shows.
public enum NoteLinks {
    public struct Link: Equatable, Sendable {
        /// Range of the whole `[[...]]` in UTF-16 units (usable with NSString and NSTextView).
        public let range: NSRange
        /// The title, or `id:<short id>` for an id link.
        public let target: String
        /// Text to show. For an id link without a label this is empty (use the note's current title).
        public let label: String
        /// The 12-digit id of an id link, lowercased.
        public let shortID: String?

        public var isIDLink: Bool { shortID != nil }
        /// UTF-16 length of the `id:xxxxxxxxxxxx|` part of an id link with a label (it is shown dimmed).
        public var idPrefixLength: Int { isIDLink && label.isEmpty == false ? 3 + NoteLinks.shortIDLength + 1 : 0 }
    }

    public static let shortIDLength = 12
    private static let idPrefix = "id:"

    private static let pattern = try! NSRegularExpression(pattern: #"\[\[([^\[\]|\n]+)(?:\|([^\[\]\n]+))?\]\]"#)

    public static func parse(_ text: String) -> [Link] {
        let whole = NSRange(text.startIndex..., in: text)
        return pattern.matches(in: text, range: whole).compactMap { match in
            guard let targetRange = Range(match.range(at: 1), in: text) else { return nil }
            let target = text[targetRange].trimmingCharacters(in: .whitespaces)
            guard !target.isEmpty else { return nil }
            let explicitLabel = Range(match.range(at: 2), in: text).map { String(text[$0]).trimmingCharacters(in: .whitespaces) }
            if let short = idLinkTarget(target) {
                return Link(range: match.range, target: idPrefix + short, label: explicitLabel ?? "", shortID: short)
            }
            return Link(range: match.range, target: target, label: explicitLabel ?? target, shortID: nil)
        }
    }

    // MARK: - Ids

    /// The first 12 hex digits of the note id, lowercased.
    public static func shortID(of id: UUID) -> String {
        String(id.uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(shortIDLength))
    }

    /// `short` when `target` is `id:` plus 12 hex digits.
    static func idLinkTarget(_ target: String) -> String? {
        guard target.lowercased().hasPrefix(idPrefix) else { return nil }
        let rest = String(target.dropFirst(idPrefix.count)).trimmingCharacters(in: .whitespaces).lowercased()
        guard rest.count == shortIDLength, rest.allSatisfy({ $0.isHexDigit }) else { return nil }
        return rest
    }

    /// `[[id:…|Title]]`, a link that survives renaming the note. `]`, `[` and `|` in the title
    /// are replaced because they would end the link.
    public static func idLinkMarkdown(for note: Note) -> String {
        let label = note.title
            .replacingOccurrences(of: "|", with: "/")
            .replacingOccurrences(of: "[", with: "(")
            .replacingOccurrences(of: "]", with: ")")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        let id = idPrefix + shortID(of: note.id)
        return label.isEmpty ? "[[\(id)]]" : "[[\(id)|\(label)]]"
    }

    // MARK: - Resolving

    /// The note a link points at: case- and accent-insensitive title match, newest first on ties.
    public static func resolve<S: Sequence>(_ target: String, in notes: S) -> Note? where S.Element == Note {
        if let short = idLinkTarget(target) { return notes.first { shortID(of: $0.id) == short } }
        let wanted = fold(target)
        return notes.filter { fold($0.title) == wanted }.max { lhs, rhs in
            lhs.modifiedAt != rhs.modifiedAt ? lhs.modifiedAt < rhs.modifiedAt : lhs.id.uuidString > rhs.id.uuidString
        }
    }

    /// Notes whose body links to `note`, excluding the note itself. Trashed notes are ignored.
    /// Builds a `NoteLinkIndex` (O(notes)); keep one around instead when calling this repeatedly.
    public static func backlinks<S: Sequence>(to note: Note, in notes: S) -> [Note] where S.Element == Note {
        let all = Array(notes)
        let ids = NoteLinkIndex(notes: all).backlinks(to: note.id)
        return all.filter { ids.contains($0.id) }.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    // MARK: - Renaming

    /// The body with links to a renamed note brought up to date, or nil when nothing changes.
    ///
    /// - Id links to the note whose label still is the old title get the new title as label.
    /// - Title links to the old title get the new title (an explicit label is kept), but only
    ///   when `rewriteTitleLinks` is true, i.e. no other note still has the old title.
    public static func rewriteAfterRename(
        in body: String, noteID: UUID, from oldTitle: String, to newTitle: String, rewriteTitleLinks: Bool
    ) -> String? {
        let shortID = shortID(of: noteID)
        let oldKey = fold(oldTitle)
        let replacementTitle = Note(id: noteID, title: newTitle)
        var result = body as NSString
        var changed = false
        for link in parse(body).reversed() {
            var replacement: String?
            if link.shortID == shortID {
                if !link.label.isEmpty, fold(link.label) == oldKey { replacement = idLinkMarkdown(for: replacementTitle) }
            } else if rewriteTitleLinks, !link.isIDLink, fold(link.target) == oldKey, !newTitle.isEmpty {
                let explicit = fold(link.label) != oldKey
                let target = newTitle.replacingOccurrences(of: "|", with: "/")
                    .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
                replacement = explicit ? "[[\(target)|\(link.label)]]" : "[[\(target)]]"
            }
            guard let replacement, replacement != result.substring(with: link.range) else { continue }
            result = result.replacingCharacters(in: link.range, with: replacement) as NSString
            changed = true
        }
        return changed ? result as String : nil
    }

    private static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
}
