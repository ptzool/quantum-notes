import Foundation

/// Incremental index of `[[title]]` links between live notes, in memory only.
///
/// Resolving a link or finding backlinks by scanning every note costs O(notes²); this index
/// keeps title keys and outgoing link targets per note, so `upsert` costs one note's work and
/// lookups are O(1) apart from the result size. Semantics match `NoteLinks.resolve` and
/// `NoteLinks.backlinks`: titles compare case- and accent-insensitively, and among notes with
/// the same title the most recently modified one is the link target.
public struct NoteLinkIndex: Sendable {
    private struct Entry: Sendable {
        var titleKey: String?
        var modifiedAt: Date
        var targets: Set<String>
    }

    private var entries: [UUID: Entry] = [:]
    private var notesByTitleKey: [String: Set<UUID>] = [:]
    private var linkersByTarget: [String: Set<UUID>] = [:]
    /// Keys of all titles that currently resolve to a note.
    public private(set) var titleKeys: Set<String> = []

    public init() {}

    public init<S: Sequence>(notes: S) where S.Element == Note {
        for note in notes { upsert(note) }
    }

    public static func key(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    /// Adds or updates a note. Trashed notes are removed: they are neither targets nor sources.
    public mutating func upsert(_ note: Note) {
        remove(note.id)
        guard !note.isTrashed else { return }
        let key = note.title.isEmpty ? nil : Self.key(note.title)
        let targets = Set(NoteLinks.parse(note.body).map { Self.key($0.target) })
        entries[note.id] = Entry(titleKey: key, modifiedAt: note.modifiedAt, targets: targets)
        if let key {
            notesByTitleKey[key, default: []].insert(note.id)
            titleKeys.insert(key)
        }
        for target in targets { linkersByTarget[target, default: []].insert(note.id) }
    }

    public mutating func remove(_ id: UUID) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        if let key = entry.titleKey {
            notesByTitleKey[key]?.remove(id)
            if notesByTitleKey[key]?.isEmpty == true {
                notesByTitleKey[key] = nil
                titleKeys.remove(key)
            }
        }
        for target in entry.targets {
            linkersByTarget[target]?.remove(id)
            if linkersByTarget[target]?.isEmpty == true { linkersByTarget[target] = nil }
        }
    }

    /// The note a link target points at: the newest note with that title.
    public func resolve(_ target: String) -> UUID? {
        owner(of: Self.key(target))
    }

    /// Notes that link to `id`, excluding the note itself. Empty when another note with the
    /// same title is newer (links then point there) or the note has no title.
    public func backlinks(to id: UUID) -> Set<UUID> {
        guard let key = entries[id]?.titleKey, owner(of: key) == id else { return [] }
        return (linkersByTarget[key] ?? []).subtracting([id])
    }

    private func owner(of key: String) -> UUID? {
        notesByTitleKey[key]?.max { lhs, rhs in
            let left = entries[lhs]?.modifiedAt ?? .distantPast, right = entries[rhs]?.modifiedAt ?? .distantPast
            return left != right ? left < right : lhs.uuidString > rhs.uuidString
        }
    }
}
