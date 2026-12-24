import Foundation

/// Trash: a deleted note keeps its content, history and attachments until it is restored,
/// deleted permanently, or purged after the retention period. The trash state is part of the
/// encrypted note, so it syncs like any other change. Neither moving to the trash nor restoring
/// changes the modification date or adds a history version.
extension Vault {
    public var trashedNotes: [Note] {
        notes.values.filter(\.isTrashed).sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    @discardableResult
    public func moveToTrash(_ id: UUID, at date: Date = Date()) throws -> Note {
        guard var note = notes[id] else { throw VaultError.notFound }
        guard !note.isTrashed else { return note }
        note.deletedAt = date
        return try save(note)
    }

    /// Clears the trash mark. If the note's folder no longer exists, the note becomes unfiled.
    @discardableResult
    public func restoreFromTrash(_ id: UUID) throws -> Note {
        guard var note = notes[id] else { throw VaultError.notFound }
        guard note.isTrashed else { return note }
        note.deletedAt = nil
        if let folderID = note.folderID, folders[folderID] == nil { note.folderID = nil }
        return try save(note)
    }

    /// Permanently deletes trashed notes (with their attachments) that were trashed before `cutoff`.
    /// Returns the number of deleted notes.
    @discardableResult
    public func purgeTrash(deletedBefore cutoff: Date) throws -> Int {
        let expired = notes.values.filter { ($0.deletedAt ?? .distantFuture) < cutoff }.map(\.id)
        for id in expired { try deleteNote(id) }
        return expired.count
    }

    /// Permanently deletes everything in the trash.
    @discardableResult
    public func emptyTrash() throws -> Int {
        try purgeTrash(deletedBefore: .distantFuture)
    }
}
