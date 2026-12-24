import CryptoKit
import Foundation
import Testing
@testable import QuantumNotesCore

private let password = "correct horse 7 battery"

@Suite struct TrashTests {
    private func makeVault() throws -> (dir: URL, vault: Vault, clientKey: SymmetricKey) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qn-trash-\(UUID().uuidString)")
        let (vault, clientKey) = try Vault.create(at: dir, password: password)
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
