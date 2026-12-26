import Foundation

/// Incremental index of links between live notes, in memory only.
///
/// Resolving a link or finding backlinks by scanning every note costs O(notes²); this index
/// keeps title keys and outgoing link targets per note, so `upsert` costs one note's work and
/// lookups are O(1) apart from the result size. Semantics match `NoteLinks.resolve` and
/// `NoteLinks.backlinks`: titles compare case- and accent-insensitively, and among notes with
/// the same title the most recently modified one is the link target. Id links
/// (`[[id:…|label]]`) name a note by the first 12 hex digits of its id.
public struct NoteLinkIndex: Sendable {
    private struct Entry: Sendable {
        var titleKey: String?
        var shortID: String
        var modifiedAt: Date
        /// Title keys of title links.
        var targets: Set<String>
        /// Short ids of id links.
        var idTargets: Set<String>
    }

    private var entries: [UUID: Entry] = [:]
    private var notesByTitleKey: [String: Set<UUID>] = [:]
    private var notesByShortID: [String: Set<UUID>] = [:]
    private var linkersByTarget: [String: Set<UUID>] = [:]
    private var linkersByShortID: [String: Set<UUID>] = [:]
    /// Keys of all titles that currently resolve to a note.
    public private(set) var titleKeys: Set<String> = []
    /// Everything a link can point at: title keys and `id:<short id>` of every live note.
    public private(set) var knownKeys: Set<String> = []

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
        let short = NoteLinks.shortID(of: note.id)
        var targets = Set<String>(), idTargets = Set<String>()
        for link in NoteLinks.parse(note.body) {
            if let id = link.shortID { idTargets.insert(id) } else { targets.insert(Self.key(link.target)) }
        }
        entries[note.id] = Entry(titleKey: key, shortID: short, modifiedAt: note.modifiedAt, targets: targets, idTargets: idTargets)
        if let key {
            notesByTitleKey[key, default: []].insert(note.id)
            titleKeys.insert(key)
            knownKeys.insert(key)
        }
        notesByShortID[short, default: []].insert(note.id)
        knownKeys.insert("id:" + short)
        for target in targets { linkersByTarget[target, default: []].insert(note.id) }
        for target in idTargets { linkersByShortID[target, default: []].insert(note.id) }
    }

    public mutating func remove(_ id: UUID) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        if let key = entry.titleKey {
            notesByTitleKey[key]?.remove(id)
            if notesByTitleKey[key]?.isEmpty == true {
                notesByTitleKey[key] = nil
                titleKeys.remove(key)
                knownKeys.remove(key)
            }
        }
        notesByShortID[entry.shortID]?.remove(id)
        if notesByShortID[entry.shortID]?.isEmpty == true {
            notesByShortID[entry.shortID] = nil
            knownKeys.remove("id:" + entry.shortID)
        }
        for target in entry.targets {
            linkersByTarget[target]?.remove(id)
            if linkersByTarget[target]?.isEmpty == true { linkersByTarget[target] = nil }
        }
        for target in entry.idTargets {
            linkersByShortID[target]?.remove(id)
            if linkersByShortID[target]?.isEmpty == true { linkersByShortID[target] = nil }
        }
    }

    /// The note a link target points at: the newest note with that title, or the note whose id
    /// starts with the digits of an `id:` target.
    public func resolve(_ target: String) -> UUID? {
        if let short = NoteLinks.idLinkTarget(target) { return notesByShortID[short]?.min { $0.uuidString < $1.uuidString } }
        return owner(of: Self.key(target))
    }

    /// Notes that link to `id` (by title or by id), excluding the note itself. For title links
    /// this is empty when another note with the same title is newer (links then point there).
    public func backlinks(to id: UUID) -> Set<UUID> {
        guard let entry = entries[id] else { return [] }
        var result = linkersByShortID[entry.shortID] ?? []
        if let key = entry.titleKey, owner(of: key) == id { result.formUnion(linkersByTarget[key] ?? []) }
        return result.subtracting([id])
    }

    /// Notes with a title link to `title`, whatever it currently resolves to. Used when a note
    /// is renamed, to find the links that still carry the old title.
    public func linkers(ofTitle title: String) -> Set<UUID> {
        linkersByTarget[Self.key(title)] ?? []
    }

    /// The notes `id` links to (resolved), excluding itself.
    public func outgoing(from id: UUID) -> Set<UUID> {
        guard let entry = entries[id] else { return [] }
        var result = Set<UUID>()
        for target in entry.targets { if let note = owner(of: target) { result.insert(note) } }
        for short in entry.idTargets { if let note = notesByShortID[short]?.min(by: { $0.uuidString < $1.uuidString }) { result.insert(note) } }
        return result.subtracting([id])
    }

    private func owner(of key: String) -> UUID? {
        notesByTitleKey[key]?.max { lhs, rhs in
            let left = entries[lhs]?.modifiedAt ?? .distantPast, right = entries[rhs]?.modifiedAt ?? .distantPast
            return left != right ? left < right : lhs.uuidString > rhs.uuidString
        }
    }
}
