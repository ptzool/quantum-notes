import Foundation

/// In-memory full-text index. It exists only while the vault is unlocked, so no
/// plaintext search data is ever written to disk.
public struct SearchIndex {
    private struct Entry {
        var title: String
        var haystack: String
        var tags: Set<String>
        var folderID: UUID?
        var modifiedAt: Date
    }

    private var entries: [UUID: Entry] = [:]

    public init() {}

    public init(notes: some Sequence<Note>) {
        for note in notes { upsert(note) }
    }

    public mutating func upsert(_ note: Note) {
        entries[note.id] = Entry(
            title: Self.fold(note.title),
            haystack: Self.fold([note.title, note.body, note.tags.joined(separator: " "), note.attachments.map(\.fileName).joined(separator: " ")].joined(separator: "\n")),
            tags: Set(note.tags),
            folderID: note.folderID,
            modifiedAt: note.modifiedAt
        )
    }

    public mutating func remove(_ id: UUID) {
        entries[id] = nil
    }

    /// All terms must match (AND). Case and accent insensitive. Title hits rank first,
    /// then newest first. `folderIDs` and `tag` narrow the candidate set.
    public func search(query: String, tag: String? = nil, folderIDs: Set<UUID>? = nil, allowedIDs: Set<UUID>? = nil) -> [UUID] {
        let terms = Self.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        let matches = entries.filter { id, entry in
            if let tag, !entry.tags.contains(tag) { return false }
            if let folderIDs, !(entry.folderID.map(folderIDs.contains) ?? false) { return false }
            if let allowedIDs, !allowedIDs.contains(id) { return false }
            return terms.allSatisfy { entry.haystack.contains($0) }
        }
        return matches.sorted { lhs, rhs in
            let lhsTitle = terms.allSatisfy { lhs.value.title.contains($0) }
            let rhsTitle = terms.allSatisfy { rhs.value.title.contains($0) }
            if lhsTitle != rhsTitle { return lhsTitle }
            return lhs.value.modifiedAt > rhs.value.modifiedAt
        }.map(\.key)
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
