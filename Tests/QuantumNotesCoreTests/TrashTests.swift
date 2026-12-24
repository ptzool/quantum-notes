import CryptoKit
import Foundation
import Testing
@testable import QuantumNotesCore

private let password = "correct horse 7 battery"

@Suite struct TrashTests {
    private func makeVault() throws -> (dir: URL, vault: Vault, clientKey: SymmetricKey) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qn-trash-\(UUID().uuidString)")
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        return (dir, vault, clientKey)
    }

    @Test func trashKeepsContentAttachmentsAndDates() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir) }
        let ref = try f.vault.addAttachment(data: Data("melléklet".utf8), fileName: "a.txt")
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        let note = try f.vault.save(Note(title: "T", body: "tartalom", attachments: [ref], modifiedAt: modified))
        let revisions = note.revisions.count

        let trashed = try f.vault.moveToTrash(note.id, at: modified.addingTimeInterval(60))
        #expect(trashed.isTrashed)
        #expect(trashed.modifiedAt == modified)
        #expect(trashed.revisions.count == revisions)
        #expect(f.vault.trashedNotes.map(\.id) == [note.id])
        #expect(try f.vault.attachmentData(ref) == Data("melléklet".utf8))

        let reopened = try Vault.unlock(at: f.dir, password: password, clientKey: f.clientKey)
        #expect(reopened.notes[note.id]?.isTrashed == true)
        #expect(reopened.integrityIssues.isEmpty)
    }

    @Test func restoreReturnsToFolderOrUnfiled() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir) }
        let folder = Folder(name: "Munka")
        try f.vault.save(folder)
        let kept = try f.vault.save(Note(title: "marad", folderID: folder.id))
        let orphan = try f.vault.save(Note(title: "árva", folderID: folder.id))
        try f.vault.moveToTrash(kept.id)
        #expect(try f.vault.restoreFromTrash(kept.id).folderID == folder.id)

        try f.vault.moveToTrash(orphan.id)
        try f.vault.deleteFolder(folder.id)
        let restored = try f.vault.restoreFromTrash(orphan.id)
        #expect(!restored.isTrashed)
        #expect(restored.folderID == nil)
    }

    @Test func deletingAFolderTrashesItsWholeSubtree() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir) }
        let work = Folder(name: "Munka"), project = Folder(name: "Projekt"), other = Folder(name: "Más")
        try f.vault.save(work)
        try f.vault.save(Folder(id: project.id, name: project.name, parentID: work.id))
        try f.vault.save(other)
        let top = try f.vault.save(Note(title: "felső", folderID: work.id))
        let nested = try f.vault.save(Note(title: "belső", folderID: project.id))
        let untouched = try f.vault.save(Note(title: "más", folderID: other.id))
        let alreadyTrashed = try f.vault.moveToTrash(try f.vault.save(Note(title: "régi kuka", folderID: work.id)).id,
                                                      at: Date(timeIntervalSince1970: 1))

        #expect(try f.vault.moveFolderToTrash(work.id) == 2)
        #expect(f.vault.notes[top.id]?.isTrashed == true)
        #expect(f.vault.notes[nested.id]?.isTrashed == true)
        #expect(f.vault.notes[untouched.id]?.isTrashed == false)
        #expect(f.vault.notes[alreadyTrashed.id]?.deletedAt == Date(timeIntervalSince1970: 1), "keeps its own trash date")
        #expect(f.vault.folders[work.id]?.isTrashed == true && f.vault.folders[project.id]?.isTrashed == true)
        #expect(f.vault.folders[other.id]?.isTrashed == false)
        #expect(f.vault.notes[nested.id]?.folderID == project.id, "notes keep their place for restoring")

        let reopened = try Vault.unlock(at: f.dir, password: password, clientKey: f.clientKey)
        #expect(reopened.folders[project.id]?.isTrashed == true)
        #expect(reopened.integrityIssues.isEmpty)
    }

    @Test func restoringANoteRestoresItsFolders() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir) }
        let work = Folder(name: "Munka")
        let project = Folder(name: "Projekt", parentID: work.id)
        try f.vault.save(work)
        try f.vault.save(project)
        let nested = try f.vault.save(Note(title: "belső", folderID: project.id))
        let sibling = try f.vault.save(Note(title: "felső", folderID: work.id))
        try f.vault.moveFolderToTrash(work.id)

        let restored = try f.vault.restoreFromTrash(nested.id)
        #expect(restored.folderID == project.id)
        #expect(f.vault.folders[project.id]?.isTrashed == false)
        #expect(f.vault.folders[work.id]?.isTrashed == false, "the parent comes back too")
        #expect(f.vault.notes[sibling.id]?.isTrashed == true, "other notes stay in the trash")
    }

    @Test func emptyingTheTrashRemovesTrashedFolders() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir) }
        let work = Folder(name: "Munka")
        let project = Folder(name: "Projekt", parentID: work.id)
        try f.vault.save(work)
        try f.vault.save(project)
        try f.vault.save(Note(title: "belső", folderID: project.id))
        try f.vault.moveFolderToTrash(work.id)

        #expect(try f.vault.emptyTrash() == 1)
        #expect(f.vault.folders.isEmpty)
        #expect(f.vault.integrityIssues.isEmpty)
        #expect(try Vault.unlock(at: f.dir, password: password, clientKey: f.clientKey).folders.isEmpty)
    }

    @Test func trashedFolderStaysWhileAnyNoteUsesIt() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let work = Folder(name: "Munka")
        try f.vault.save(work)
        let old = try f.vault.save(Note(title: "régi", folderID: work.id))
        let recent = try f.vault.save(Note(title: "friss", folderID: work.id))
        try f.vault.moveFolderToTrash(work.id, at: now)
        try f.vault.moveToTrash(recent.id)
        // Pretend the first note expired earlier than the second.
        var expired = try #require(f.vault.notes[old.id])
        expired.deletedAt = now.addingTimeInterval(-40 * 86_400)
        try f.vault.save(expired)
        var fresh = try #require(f.vault.notes[recent.id])
        fresh.deletedAt = now
        try f.vault.save(fresh)

        #expect(try f.vault.purgeTrash(deletedBefore: now.addingTimeInterval(-30 * 86_400)) == 1)
        #expect(f.vault.folders[work.id] != nil, "still needed by the remaining trashed note")
        try f.vault.restoreFromTrash(recent.id)
        #expect(f.vault.folders[work.id]?.isTrashed == false)
    }

    @Test func olderFoldersDecodeAsLive() throws {
        let legacy = Data(#"{"id":"\#(UUID().uuidString)","name":"Régi","modifiedAt":"2024-01-01T00:00:00Z"}"#.utf8)
        #expect(try Vault.decoder.decode(Folder.self, from: legacy).isTrashed == false)
    }

    @Test func purgeDeletesOnlyExpiredTrashAndItsAttachments() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let ref = try f.vault.addAttachment(data: Data("x".utf8), fileName: "x.txt")
        let old = try f.vault.save(Note(title: "régi", attachments: [ref]))
        let recent = try f.vault.save(Note(title: "friss"))
        let live = try f.vault.save(Note(title: "élő"))
        try f.vault.moveToTrash(old.id, at: now.addingTimeInterval(-40 * 86_400))
        try f.vault.moveToTrash(recent.id, at: now.addingTimeInterval(-86_400))

        #expect(try f.vault.purgeTrash(deletedBefore: now.addingTimeInterval(-30 * 86_400)) == 1)
        #expect(f.vault.notes[old.id] == nil)
        #expect(throws: VaultError.notFound) { try f.vault.attachmentData(ref) }
        #expect(f.vault.notes[recent.id] != nil && f.vault.notes[live.id] != nil)

        #expect(try f.vault.emptyTrash() == 1)
        #expect(f.vault.trashedNotes.isEmpty)
        #expect(f.vault.notes[live.id] != nil)
        #expect(f.vault.integrityIssues.isEmpty)
    }

    @Test func olderNotesDecodeAsLive() throws {
        let legacy = Data(#"{"id":"\#(UUID().uuidString)","title":"t","body":"b","tags":[],"attachments":[],"createdAt":"2024-01-01T00:00:00Z","modifiedAt":"2024-01-01T00:00:00Z"}"#.utf8)
        #expect(try Vault.decoder.decode(Note.self, from: legacy).isTrashed == false)
    }
}
