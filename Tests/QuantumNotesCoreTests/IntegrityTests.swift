import CryptoKit
import Foundation
import Testing
@testable import QuantumNotesCore

private let password = "correct horse 7 battery"

private struct Fixture {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qn-int-\(UUID().uuidString)")
    let state = FileManager.default.temporaryDirectory.appendingPathComponent("qn-state-\(UUID().uuidString)")
    var vault: Vault
    let clientKey: SymmetricKey

    init() throws {
        let created = try Vault.create(at: dir, password: password, stateDirectory: state, kdf: .testing)
        vault = created.vault
        clientKey = created.clientKey
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.removeItem(at: state)
    }

    func reopen() throws -> Vault {
        try Vault.unlock(at: dir, password: password, clientKey: clientKey, stateDirectory: state)
    }

    func url(_ note: Note) -> URL { dir.appendingPathComponent("notes/\(note.id.uuidString).qn") }
    var manifestURL: URL { dir.appendingPathComponent("manifest.qm") }
}

@Suite struct IntegrityTests {
    @Test func untouchedVaultHasNoIssues() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        try f.vault.save(Note(title: "a", body: "b"))
        #expect(f.vault.integrityIssues.isEmpty)
        #expect(try f.reopen().integrityIssues.isEmpty)
    }

    @Test func replacedNoteWithOlderVersionIsDetected() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        var note = Note(title: "v1", body: "eredeti")
        try f.vault.save(note)
        let oldBytes = try Data(contentsOf: f.url(note))
        note.body = "módosított"
        try f.vault.save(note)

        try oldBytes.write(to: f.url(note))
        let reopened = try f.reopen()
        let path = "notes/\(note.id.uuidString).qn"
        #expect(reopened.integrityIssues.contains(.fileModified(path)))
    }

    @Test func deletedFileIsDetected() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let note = Note(title: "t", body: "b")
        try f.vault.save(note)
        try FileManager.default.removeItem(at: f.url(note))

        let reopened = try f.reopen()
        #expect(reopened.integrityIssues.contains(.fileMissing("notes/\(note.id.uuidString).qn")))
        #expect(reopened.notes[note.id] == nil)
    }

    @Test func deletionThroughVaultIsNotAnIssue() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let note = Note(title: "t", body: "b")
        try f.vault.save(note)
        try f.vault.deleteNote(note.id)
        #expect(try f.reopen().integrityIssues.isEmpty)
    }

    @Test func unlistedFileIsDetected() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let other = try Fixture()
        defer { other.cleanUp() }
        let foreign = Note(title: "x", body: "y")
        try other.vault.save(foreign)
        let name = "\(foreign.id.uuidString).qn"
        try FileManager.default.copyItem(at: other.url(foreign), to: f.dir.appendingPathComponent("notes/\(name)"))

        #expect(try f.reopen().integrityIssues.contains(.fileUnlisted("notes/\(name)")))
    }

    @Test func oldManifestIsReportedAsRollback() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let note = Note(title: "t", body: "b")
        try f.vault.save(note)
        let oldManifest = try Data(contentsOf: f.manifestURL)
        var changed = note
        changed.body = "újabb"
        try f.vault.save(changed)
        let newest = try Data(contentsOf: f.url(note))

        try oldManifest.write(to: f.manifestURL)
        let issues = try f.reopen().integrityIssues
        #expect(issues.contains { if case .manifestRolledBack = $0 { true } else { false } })
        #expect(issues.contains(.fileRolledBack("notes/\(note.id.uuidString).qn")))
        #expect(issues.contains(.fileModified("notes/\(note.id.uuidString).qn")))
        #expect(try Data(contentsOf: f.url(note)) == newest)
    }

    @Test func deletedManifestIsDetectedOnceSeen() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        try f.vault.save(Note(title: "t", body: "b"))
        try FileManager.default.removeItem(at: f.manifestURL)
        #expect(try f.reopen().integrityIssues.contains(.manifestMissing))
    }

    @Test func tamperedManifestIsInvalid() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        try f.vault.save(Note(title: "t", body: "b"))
        var bytes = try Data(contentsOf: f.manifestURL)
        bytes[bytes.count / 2] ^= 0x01
        try bytes.write(to: f.manifestURL)
        #expect(try f.reopen().integrityIssues.contains(.manifestInvalid))
    }

    @Test func headerChangeIsDetected() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let headerURL = f.dir.appendingPathComponent("vault.json")
        var text = try String(contentsOf: headerURL, encoding: .utf8)
        text += "\n"
        try text.write(to: headerURL, atomically: true, encoding: .utf8)
        #expect(try f.reopen().integrityIssues.contains(.headerChanged))
    }

    @Test func passwordChangeKeepsHeaderConsistent() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        try f.vault.changePassword(current: password, new: "another long password 9", clientKey: f.clientKey)
        let reopened = try Vault.unlock(at: f.dir, password: "another long password 9", clientKey: f.clientKey, stateDirectory: f.state)
        #expect(reopened.integrityIssues.isEmpty)
    }

    @Test func legacyVaultWithoutManifestIsAdopted() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        try f.vault.save(Note(title: "t", body: "b"))
        try FileManager.default.removeItem(at: f.manifestURL)
        try FileManager.default.removeItem(at: f.state)

        let reopened = try f.reopen()
        #expect(reopened.integrityIssues.isEmpty)
        #expect(FileManager.default.fileExists(atPath: f.manifestURL.path))
    }

    @Test func acceptCurrentStateClearsIssues() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let note = Note(title: "t", body: "b")
        try f.vault.save(note)
        try FileManager.default.removeItem(at: f.url(note))
        let reopened = try f.reopen()
        #expect(!reopened.integrityIssues.isEmpty)

        try reopened.acceptCurrentState()
        #expect(reopened.integrityIssues.isEmpty)
        #expect(try f.reopen().integrityIssues.isEmpty)
    }

    @Test func syncDetectsFileRemovedWhileOpen() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let note = Note(title: "t", body: "b")
        try f.vault.save(note)
        try FileManager.default.removeItem(at: f.url(note))
        #expect(f.vault.syncFromDisk())
        #expect(f.vault.integrityIssues.contains(.fileMissing("notes/\(note.id.uuidString).qn")))
    }

    @Test func backupRoundTripKeepsManifest() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        try f.vault.save(Note(title: "t", body: "b"))
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent("qn-bk-\(UUID().uuidString).qnbk")
        let restored = FileManager.default.temporaryDirectory.appendingPathComponent("qn-rs-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: archive)
            try? FileManager.default.removeItem(at: restored)
        }
        try BackupArchive.export(vault: f.vault, to: archive)
        _ = try BackupArchive.restore(from: archive, to: restored, password: password, clientKey: f.clientKey)
        let vault = try Vault.unlock(at: restored, password: password, clientKey: f.clientKey, stateDirectory: f.state)
        #expect(vault.integrityIssues.isEmpty)
    }
}
