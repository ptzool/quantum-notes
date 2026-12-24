import Foundation
import Testing
@testable import QuantumNotesCore

private let password = "correct horse 7 battery"

private func temp(_ prefix: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

@Suite struct AutoBackupTests {
    @Test func writesRestorableBackupAndPrunesOldOnes() throws {
        let dir = temp("qn-ab"), target = temp("qn-ab-out"), restored = temp("qn-ab-rs")
        defer { for url in [dir, target, restored] { try? FileManager.default.removeItem(at: url) } }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        let note = try vault.save(Note(title: "Mentett", body: "tartalom"))

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var created: [URL] = []
        for step in 0..<5 {
            created.append(try AutoBackup.run(vault: vault, to: target, keep: 3, now: start.addingTimeInterval(Double(step) * 60)))
        }
        let remaining = AutoBackup.backups(in: target)
        #expect(remaining.count == 3)
        #expect(remaining.map(\.lastPathComponent) == created.suffix(3).reversed().map(\.lastPathComponent))

        _ = try BackupArchive.restore(from: remaining[0], to: restored, password: password, clientKey: clientKey)
        let reopened = try Vault.unlock(at: restored, password: password, clientKey: clientKey)
        #expect(reopened.notes[note.id]?.body == "tartalom")
    }

    @Test func sameSecondBackupsDoNotOverwrite() throws {
        let dir = temp("qn-ab"), target = temp("qn-ab-out")
        defer { for url in [dir, target] { try? FileManager.default.removeItem(at: url) } }
        let (vault, _) = try Vault.create(at: dir, password: password, kdf: .testing)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try AutoBackup.run(vault: vault, to: target, keep: 10, now: now)
        let second = try AutoBackup.run(vault: vault, to: target, keep: 10, now: now)
        #expect(first != second)
        #expect(AutoBackup.backups(in: target).count == 2)
    }

    @Test func pruningNeverTouchesOtherFiles() throws {
        let dir = temp("qn-ab"), target = temp("qn-ab-out")
        defer { for url in [dir, target] { try? FileManager.default.removeItem(at: url) } }
        let (vault, _) = try Vault.create(at: dir, password: password, kdf: .testing)
        try Vault.createDirectory(target)
        let manual = target.appendingPathComponent("QuantumNotes-2026-01-01.qnbackup")
        let other = target.appendingPathComponent("fontos.txt")
        try Data("x".utf8).write(to: manual)
        try Data("y".utf8).write(to: other)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        for step in 0..<3 { try AutoBackup.run(vault: vault, to: target, keep: 1, now: now.addingTimeInterval(Double(step) * 60)) }
        #expect(AutoBackup.backups(in: target).count == 1)
        #expect(FileManager.default.fileExists(atPath: manual.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    @Test func folderInsideTheVaultIsRejected() throws {
        let dir = temp("qn-ab")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, _) = try Vault.create(at: dir, password: password, kdf: .testing)
        #expect(throws: VaultError.self) { try AutoBackup.run(vault: vault, to: dir.appendingPathComponent("backups"), keep: 3) }
        #expect(AutoBackup.isInside(dir.appendingPathComponent("a/b"), of: dir))
        #expect(!AutoBackup.isInside(dir.deletingLastPathComponent().appendingPathComponent("elsewhere"), of: dir))
    }

    @Test func changeSequenceTracksWrites() throws {
        let dir = temp("qn-ab")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, _) = try Vault.create(at: dir, password: password, kdf: .testing)
        let before = vault.changeSequence
        try vault.save(Note(title: "x"))
        #expect(vault.changeSequence > before)
        let steady = vault.changeSequence
        vault.syncFromDisk()
        #expect(vault.changeSequence == steady)
    }
}
