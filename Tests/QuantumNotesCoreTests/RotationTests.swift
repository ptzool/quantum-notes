import CryptoKit
import Foundation
import Testing
@testable import QuantumNotesCore

private let password = "correct horse 7 battery"

private func tempURL(_ prefix: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

private func keyBytes(_ key: SymmetricKey) -> Data { key.withUnsafeBytes { Data($0) } }

private func files(in directory: URL, suffix: String? = nil) -> [String] {
    var result: [String] = []
    let directory = directory.resolvingSymlinksInPath()
    let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
    while let url = enumerator?.nextObject() as? URL {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
        let relative = String(url.resolvingSymlinksInPath().path.dropFirst(directory.path.count + 1))
        if suffix == nil || relative.hasSuffix(suffix!) { result.append(relative) }
    }
    return result.sorted()
}

@Suite struct SecretSharingTests {
    private let secret = Data((0..<32).map { UInt8($0 &* 7 &+ 3) })

    @Test func anyThresholdSubsetRecoversSecret() throws {
        let shares = try SecretSharing.split(secret, threshold: 3, count: 5)
        #expect(Set(shares).count == 5)
        for subset in [[0, 1, 2], [4, 2, 0], [1, 3, 4], [0, 1, 2, 3, 4]] {
            #expect(try SecretSharing.combine(subset.map { shares[$0] }) == secret)
        }
    }

    @Test func tooFewSharesFail() throws {
        let shares = try SecretSharing.split(secret, threshold: 3, count: 5)
        #expect(throws: VaultError.self) { try SecretSharing.combine([shares[0], shares[1]]) }
        #expect(throws: VaultError.self) { try SecretSharing.combine([shares[0], shares[0], shares[0]]) }
    }

    @Test func sharesFromDifferentSplitsAreRejected() throws {
        let first = try SecretSharing.split(secret, threshold: 2, count: 3)
        let second = try SecretSharing.split(Data(repeating: 9, count: 32), threshold: 2, count: 3)
        #expect(throws: VaultError.self) { try SecretSharing.combine([first[0], second[1]]) }
    }

    @Test func typoIsDetected() throws {
        var shares = try SecretSharing.split(secret, threshold: 2, count: 3)
        var chars = Array(shares[0])
        let index = chars.firstIndex { $0 != "-" }!
        chars[index] = chars[index] == "A" ? "B" : "A"
        shares[0] = String(chars)
        #expect(throws: VaultError.self) { try SecretSharing.combine([shares[0], shares[1]]) }
    }

    @Test func invalidParametersAreRejected() {
        #expect(throws: VaultError.self) { try SecretSharing.split(secret, threshold: 1, count: 3) }
        #expect(throws: VaultError.self) { try SecretSharing.split(secret, threshold: 4, count: 3) }
        #expect(throws: VaultError.self) { try SecretSharing.split(secret, threshold: 2, count: 256) }
    }

    @Test func recoveryKeyAcceptsSharesPerLine() throws {
        let key = SymmetricKey(size: .bits256)
        let shares = try SecretSharing.split(keyBytes(key), threshold: 2, count: 3)
        let restored = try RecoveryKey.decodeAny(shares[2] + "\n" + shares[0] + "\n")
        #expect(keyBytes(restored) == keyBytes(key))
        #expect(keyBytes(try RecoveryKey.decodeAny(RecoveryKey.encode(key))) == keyBytes(key))
    }
}

@Suite struct RotationTests {
    private func makeVault() throws -> (dir: URL, state: URL, vault: Vault, clientKey: SymmetricKey, note: Note, attachment: AttachmentRef) {
        let dir = tempURL("qn-rot")
        let state = tempURL("qn-rot-state")
        let (vault, clientKey) = try Vault.create(at: dir, password: password, stateDirectory: state, kdf: .testing)
        let attachment = try vault.addAttachment(data: Data("melléklet".utf8), fileName: "a.txt")
        let note = Note(title: "Cím", body: "törzs", attachments: [attachment])
        try vault.save(note)
        try vault.save(Folder(name: "Mappa"))
        return (dir, state, vault, clientKey, note, attachment)
    }

    @Test func masterKeyRotationKeepsDataAndChangesCiphertext() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir); try? FileManager.default.removeItem(at: f.state) }
        let oldMaster = SymmetricKey(data: f.vault.masterKeyBytes())
        let noteFile = f.dir.appendingPathComponent("notes/\(f.note.id.uuidString).qn")
        let before = try Data(contentsOf: noteFile)

        try f.vault.rotateMasterKey(password: password, clientKey: f.clientKey)

        #expect(try Data(contentsOf: noteFile) != before)
        #expect(f.vault.notes[f.note.id]?.body == "törzs")
        #expect(f.vault.integrityIssues.isEmpty)
        #expect(files(in: f.dir, suffix: ".new").isEmpty)
        #expect(throws: VaultError.invalidCredentials) { try Vault.unlock(at: f.dir, masterKey: oldMaster) }

        let reopened = try Vault.unlock(at: f.dir, password: password, clientKey: f.clientKey, stateDirectory: f.state)
        #expect(reopened.notes[f.note.id]?.title == "Cím")
        #expect(reopened.folders.count == 1)
        #expect(try reopened.attachmentData(f.attachment) == Data("melléklet".utf8))
        #expect(reopened.integrityIssues.isEmpty)
        #expect(keyBytes(SymmetricKey(data: reopened.masterKeyBytes())) != keyBytes(oldMaster))
    }

    @Test func rotationRequiresCorrectPassword() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir); try? FileManager.default.removeItem(at: f.state) }
        #expect(throws: VaultError.invalidCredentials) {
            try f.vault.rotateMasterKey(password: "wrong password 123", clientKey: f.clientKey)
        }
        #expect(files(in: f.dir, suffix: ".new").isEmpty)
    }

    @Test func rotationRefusesWhenIntegrityIssuesExist() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir); try? FileManager.default.removeItem(at: f.state) }
        try FileManager.default.removeItem(at: f.dir.appendingPathComponent("notes/\(f.note.id.uuidString).qn"))
        f.vault.syncFromDisk()
        #expect(throws: VaultError.self) { try f.vault.rotateMasterKey(password: password, clientKey: f.clientKey) }
    }

    @Test func rotationFailureLeavesVaultUntouched() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir); try? FileManager.default.removeItem(at: f.state) }
        // A note encrypted for another file id cannot be re-encrypted: simulate with a foreign blob.
        let foreign = f.dir.appendingPathComponent("notes/\(UUID().uuidString).qn")
        try Data(repeating: 1, count: 200).write(to: foreign)
        f.vault.syncFromDisk()
        #expect(throws: VaultError.self) { try f.vault.rotateMasterKey(password: password, clientKey: f.clientKey) }
        #expect(files(in: f.dir, suffix: ".new").isEmpty)
        try FileManager.default.removeItem(at: foreign)
        #expect(try Vault.unlock(at: f.dir, password: password, clientKey: f.clientKey).notes[f.note.id] != nil)
    }

    @Test func crashAfterCommitIsCompletedOnNextOpen() throws {
        let f = try makeVault()
        let snapshot = tempURL("qn-rot-snap")
        defer {
            for url in [f.dir, f.state, snapshot] { try? FileManager.default.removeItem(at: url) }
        }
        try FileManager.default.copyItem(at: f.dir, to: snapshot)
        try f.vault.rotateMasterKey(password: password, clientKey: f.clientKey)

        // Rebuild the on-disk state of a crash right after the header was replaced:
        // new header, old originals, new ciphertexts still waiting as .new files.
        for relative in files(in: f.dir) where relative != "vault.json" {
            let new = try Data(contentsOf: f.dir.appendingPathComponent(relative))
            try new.write(to: snapshot.appendingPathComponent(relative + ".new"))
        }
        try Data(contentsOf: f.dir.appendingPathComponent("vault.json"))
            .write(to: snapshot.appendingPathComponent("vault.json"))

        let recovered = try Vault.unlock(at: snapshot, password: password, clientKey: f.clientKey)
        #expect(files(in: snapshot, suffix: ".new").isEmpty)
        #expect(recovered.notes[f.note.id]?.body == "törzs")
        #expect(recovered.unreadableFiles.isEmpty)
        #expect(try recovered.attachmentData(f.attachment) == Data("melléklet".utf8))
        #expect(recovered.integrityIssues.isEmpty)
    }

    @Test func crashBeforeCommitLeavesOldVaultUsable() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir); try? FileManager.default.removeItem(at: f.state) }
        let fresh = f.dir.appendingPathComponent("notes/\(f.note.id.uuidString).qn.new")
        let stale = f.dir.appendingPathComponent("notes/\(UUID().uuidString).qn.new")
        try Data(repeating: 7, count: 100).write(to: fresh)
        try Data(repeating: 8, count: 100).write(to: stale)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: stale.path)

        let reopened = try Vault.unlock(at: f.dir, password: password, clientKey: f.clientKey, stateDirectory: f.state)
        #expect(reopened.notes[f.note.id]?.body == "törzs")
        #expect(reopened.integrityIssues.isEmpty)
        #expect(FileManager.default.fileExists(atPath: fresh.path), "a fresh staging file may belong to a running rotation")
        #expect(!FileManager.default.fileExists(atPath: stale.path))
    }

    @Test func clientKeyRotationReplacesKeyAndRevokesGrants() throws {
        let f = try makeVault()
        defer { try? FileManager.default.removeItem(at: f.dir); try? FileManager.default.removeItem(at: f.state) }
        let (record, _) = try DeviceEnrollment.createRequest(deviceName: "iPad")
        try Vault.writeDeviceRecord(record, to: f.dir)
        try f.vault.approve(device: record, clientKey: f.clientKey)
        #expect(f.vault.deviceRecords().first?.grant != nil)

        let newKey = SymmetricKey(size: .bits256)
        try f.vault.rotateClientKey(password: password, currentClientKey: f.clientKey, newClientKey: newKey)

        #expect(f.vault.deviceRecords().isEmpty)
        #expect(throws: VaultError.invalidCredentials) {
            try Vault.unlock(at: f.dir, password: password, clientKey: f.clientKey)
        }
        let reopened = try Vault.unlock(at: f.dir, password: password, clientKey: newKey, stateDirectory: f.state)
        #expect(reopened.notes[f.note.id]?.body == "törzs")
        #expect(reopened.integrityIssues.isEmpty)
    }
}
