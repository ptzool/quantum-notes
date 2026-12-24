import Foundation

/// Trash: a deleted note keeps its content, history and attachments until it is restored,
/// deleted permanently, or purged after the retention period. The trash state is part of the
/// encrypted note, so it syncs like any other change. Neither moving to the trash nor restoring
/// changes the modification date or adds a history version.
///
/// Deleting a folder moves the folder, its subfolders and all their notes to the trash.
/// Restoring a note restores the trashed folders above it, so it returns to its old place.
/// A trashed folder is removed for good once no note refers to it any more.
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

    /// Clears the trash mark and restores the trashed folders above the note. If the note's
    /// folder no longer exists, the note becomes unfiled.
    @discardableResult
    public func restoreFromTrash(_ id: UUID) throws -> Note {
        guard var note = notes[id] else { throw VaultError.notFound }
        guard note.isTrashed else { return note }
        note.deletedAt = nil
        if let folderID = note.folderID {
            if folders[folderID] == nil { note.folderID = nil } else { try restoreFolderChain(folderID) }
        }
        return try save(note)
    }

    /// Moves the folder, every subfolder and all their notes to the trash.
    /// Returns the number of notes moved.
    @discardableResult
    public func moveFolderToTrash(_ id: UUID, at date: Date = Date()) throws -> Int {
        guard folders[id] != nil else { throw VaultError.notFound }
        let subtree = folderSubtree(id)
        var moved = 0
        for note in notes.values where !note.isTrashed && note.folderID.map(subtree.contains) == true {
            try moveToTrash(note.id, at: date)
            moved += 1
        }
        for folderID in subtree {
            guard var folder = folders[folderID], !folder.isTrashed else { continue }
            folder.deletedAt = date
            try save(folder)
        }
        return moved
    }

    /// `id` and every folder below it (cycle-safe).
    public func folderSubtree(_ id: UUID) -> Set<UUID> {
        var result: Set<UUID> = [id]
        var queue = [id]
        while let current = queue.popLast() {
            for child in folders.values where child.parentID == current && result.insert(child.id).inserted {
                queue.append(child.id)
            }
        }
        return result
    }

    private func restoreFolderChain(_ id: UUID) throws {
        var current: UUID? = id
        var visited: Set<UUID> = []
        while let folderID = current, visited.insert(folderID).inserted, var folder = folders[folderID] {
            if folder.isTrashed {
                folder.deletedAt = nil
                try save(folder)
            }
            current = folder.parentID
        }
    }

    /// Deletes trashed folders that no note and no remaining folder refers to.
    private func purgeUnusedTrashedFolders() throws {
        var removedAny = true
        while removedAny {
            removedAny = false
            let usedByNotes = Set(notes.values.compactMap(\.folderID))
            let usedAsParent = Set(folders.values.compactMap(\.parentID))
            for folder in folders.values where folder.isTrashed
                && !usedByNotes.contains(folder.id) && !usedAsParent.contains(folder.id) {
                try removeFolderPermanently(folder.id)
                removedAny = true
            }
        }
    }

    /// Permanently deletes trashed notes (with their attachments) that were trashed before `cutoff`.
    /// Returns the number of deleted notes.
    @discardableResult
    public func purgeTrash(deletedBefore cutoff: Date) throws -> Int {
        let expired = notes.values.filter { ($0.deletedAt ?? .distantFuture) < cutoff }.map(\.id)
        for id in expired { try deleteNote(id) }
        try purgeUnusedTrashedFolders()
        return expired.count
    }

    /// Permanently deletes everything in the trash.
    @discardableResult
    public func emptyTrash() throws -> Int {
        try purgeTrash(deletedBefore: .distantFuture)
    }
}
