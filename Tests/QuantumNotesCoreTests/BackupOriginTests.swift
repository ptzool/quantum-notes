import CryptoKit
import Foundation
import Testing
@testable import QuantumNotesCore

private let password = "correct horse 7 battery"

private func temp(_ prefix: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

/// Re-creates an archive with the same entries, optionally edited, signed by `key`.
private func resign(_ archive: URL, with key: MLDSA87.PrivateKey, edit: (inout [(String, Data)]) -> Void = { _ in }) throws -> Data {
    var reader = try Data(contentsOf: archive)[...]
    func take(_ count: Int) -> Data { defer { reader = reader.dropFirst(count) }; return Data(reader.prefix(count)) }
    func integer<T: FixedWidthInteger>(_: T.Type) -> T { take(MemoryLayout<T>.size).reduce(T.zero) { ($0 << 8) | T($1) } }
    let magic = take(6), created = integer(UInt64.self), count = Int(integer(UInt32.self))
    var entries: [(String, Data)] = []
    for _ in 0..<count {
        let path = String(decoding: take(Int(integer(UInt32.self))), as: UTF8.self)
        entries.append((path, take(Int(integer(UInt64.self)))))
    }
    edit(&entries)
    var body = magic
    func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.bigEndian) { body.append(contentsOf: $0) } }
    append(created)
    append(UInt32(entries.count))
    for (path, data) in entries {
        append(UInt32(path.utf8.count)); body.append(Data(path.utf8))
        append(UInt64(data.count)); body.append(data)
    }
    let signature = try key.signature(for: body)
    append(UInt32(signature.count)); body.append(signature)
    let publicKey = key.publicKey.rawRepresentation
    append(UInt32(publicKey.count)); body.append(publicKey)
    return body
}

@Suite struct BackupOriginTests {
    @Test func backupReSignedByAnotherKeyIsRejectedBeforeWriting() throws {
        let dir = temp("qn-origin"), archive = temp("qn-origin-bk"), target = temp("qn-origin-out")
        defer { for url in [dir, archive, target] { try? FileManager.default.removeItem(at: url) } }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        let note = try vault.save(Note(title: "eredeti", body: "titok"))
        try BackupArchive.export(vault: vault, to: archive)

        // The signature is valid for the key inside the archive, so the old check would pass.
        let attacker = try MLDSA87.PrivateKey()
        try resign(archive, with: attacker) { entries in
            entries.removeAll { $0.0 == "notes/\(note.id.uuidString).qn" }   // e.g. drop a note
        }.write(to: archive)
        #expect(throws: VaultError.invalidBackup("a mentést nem ennek a széfnek a kulcsa írta alá")) {
            try BackupArchive.restore(from: archive, to: target, password: password, clientKey: clientKey)
        }
        #expect(!FileManager.default.fileExists(atPath: target.path), "nothing is written")
    }

    @Test func wrongCredentialsWriteNothingAndAreThrottled() throws {
        let dir = temp("qn-origin"), archive = temp("qn-origin-bk"), target = temp("qn-origin-out"), state = temp("qn-origin-state")
        defer { for url in [dir, archive, target, state] { try? FileManager.default.removeItem(at: url) } }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        try BackupArchive.export(vault: vault, to: archive)

        #expect(throws: VaultError.invalidCredentials) {
            try BackupArchive.restore(from: archive, to: target, password: "wrong password 123", clientKey: clientKey, stateDirectory: state)
        }
        #expect(throws: VaultError.invalidCredentials) {
            try BackupArchive.restore(from: archive, to: target, password: password, clientKey: SymmetricKey(size: .bits256), stateDirectory: state)
        }
        #expect(!FileManager.default.fileExists(atPath: target.path))
        #expect(UnlockThrottle(directory: state, vaultID: vault.header.vaultID).failures == 2)
    }

    @Test func backupOfAnotherVaultDoesNotOpenWithMyCredentials() throws {
        let mine = temp("qn-origin-a"), theirs = temp("qn-origin-b"), archive = temp("qn-origin-bk"), target = temp("qn-origin-out")
        defer { for url in [mine, theirs, archive, target] { try? FileManager.default.removeItem(at: url) } }
        let (_, myKey) = try Vault.create(at: mine, password: password, kdf: .testing)
        let (other, _) = try Vault.create(at: theirs, password: password, kdf: .testing)
        try BackupArchive.export(vault: other, to: archive)
        #expect(throws: VaultError.invalidCredentials) {
            try BackupArchive.restore(from: archive, to: target, password: password, clientKey: myKey)
        }
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }

    @Test func backupAfterMasterKeyRotationStillRestores() throws {
        let dir = temp("qn-origin"), before = temp("qn-origin-bk1"), after = temp("qn-origin-bk2")
        let out1 = temp("qn-origin-out1"), out2 = temp("qn-origin-out2")
        defer { for url in [dir, before, after, out1, out2] { try? FileManager.default.removeItem(at: url) } }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        let note = try vault.save(Note(title: "forgatás", body: "x"))
        try BackupArchive.export(vault: vault, to: before)
        try vault.rotateMasterKey(password: password, clientKey: clientKey)
        try BackupArchive.export(vault: vault, to: after)

        _ = try BackupArchive.restore(from: before, to: out1, password: password, clientKey: clientKey)
        _ = try BackupArchive.restore(from: after, to: out2, password: password, clientKey: clientKey)
        #expect(try Vault.unlock(at: out1, password: password, clientKey: clientKey).notes[note.id] != nil)
        #expect(try Vault.unlock(at: out2, password: password, clientKey: clientKey).notes[note.id] != nil)
    }

    @Test func archiveWithoutHeaderIsRejected() throws {
        let dir = temp("qn-origin"), archive = temp("qn-origin-bk"), target = temp("qn-origin-out")
        defer { for url in [dir, archive, target] { try? FileManager.default.removeItem(at: url) } }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        try BackupArchive.export(vault: vault, to: archive)
        try resign(archive, with: try MLDSA87.PrivateKey()) { $0.removeAll { $0.0 == "vault.json" } }.write(to: archive)
        #expect(throws: VaultError.self) { try BackupArchive.inspect(archive) }
        #expect(throws: VaultError.self) {
            try BackupArchive.restore(from: archive, to: target, password: password, clientKey: clientKey)
        }
    }
}
