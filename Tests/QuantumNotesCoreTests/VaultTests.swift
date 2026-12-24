import CryptoKit
import Foundation
import Testing
@testable import QuantumNotesCore

private let password = "correct horse 7 battery"

private func tempDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("qn-test-\(UUID().uuidString)")
}

private func allFileContents(in directory: URL) -> [URL: Data] {
    var result: [URL: Data] = [:]
    let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
    while let url = enumerator?.nextObject() as? URL {
        if let data = try? Data(contentsOf: url), (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            result[url] = data
        }
    }
    return result
}

@Suite struct VaultTests {
    @Test func createUnlockRoundTrip() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        let folder = Folder(name: "Munka")
        try vault.save(folder)
        let note = Note(title: "Árvíztűrő", body: "titkos törzs", folderID: folder.id, tags: ["egy", "ketto"])
        try vault.save(note)

        let reopened = try Vault.unlock(at: dir, password: password, clientKey: clientKey)
        #expect(reopened.notes[note.id]?.body == "titkos törzs")
        #expect(reopened.notes[note.id]?.tags == ["egy", "ketto"])
        #expect(reopened.folders[folder.id]?.name == "Munka")
    }

    @Test func nothingOnDiskIsPlaintext() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, _) = try Vault.create(at: dir, password: password, kdf: .testing)
        let secret = "SUPERSECRETMARKER"
        let ref = try vault.addAttachment(data: Data(secret.utf8), fileName: "\(secret).txt")
        try vault.save(Note(title: secret, body: secret, tags: [secret], attachments: [ref]))
        try vault.save(Folder(name: secret))

        for (url, data) in allFileContents(in: dir) {
            #expect(!data.contains(Data(secret.utf8)), "plaintext leak in \(url.path)")
            #expect(!url.lastPathComponent.contains(secret))
        }
    }

    @Test func wrongPasswordOrClientKeyFails() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (_, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        #expect(throws: VaultError.invalidCredentials) {
            try Vault.unlock(at: dir, password: "wrong password 123", clientKey: clientKey)
        }
        #expect(throws: VaultError.invalidCredentials) {
            try Vault.unlock(at: dir, password: password, clientKey: SymmetricKey(size: .bits256))
        }
    }

    @Test func tamperedNoteIsRejected() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        let note = Note(title: "x", body: "y")
        try vault.save(note)
        let file = dir.appendingPathComponent("notes/\(note.id.uuidString).qn")
        var data = try Data(contentsOf: file)
        data[data.count - 5] ^= 0xFF
        try data.write(to: file)

        let reopened = try Vault.unlock(at: dir, password: password, clientKey: clientKey)
        #expect(reopened.notes[note.id] == nil)
        #expect(reopened.unreadableFiles.count == 1)
    }

    @Test func swappedNoteFilesAreRejected() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        let first = Note(title: "a", body: "1"), second = Note(title: "b", body: "2")
        try vault.save(first); try vault.save(second)
        let url1 = dir.appendingPathComponent("notes/\(first.id.uuidString).qn")
        let url2 = dir.appendingPathComponent("notes/\(second.id.uuidString).qn")
        try Data(contentsOf: url2).write(to: url1)

        let reopened = try Vault.unlock(at: dir, password: password, clientKey: clientKey)
        #expect(reopened.notes[first.id] == nil)
        #expect(reopened.notes[second.id] != nil)
    }

    @Test func attachmentsRoundTripAndDelete() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, _) = try Vault.create(at: dir, password: password, kdf: .testing)
        let payload = Data((0..<10_000).map { UInt8($0 % 251) })
        let ref = try vault.addAttachment(data: payload, fileName: "/tmp/../evil/report.pdf")
        #expect(ref.fileName == "report.pdf")
        #expect(try vault.attachmentData(ref) == payload)

        let note = Note(title: "n", attachments: [ref])
        try vault.save(note)
        try vault.deleteNote(note.id)
        #expect(throws: VaultError.notFound) { try vault.attachmentData(ref) }
    }

    @Test func changePasswordKeepsData() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        let note = Note(title: "keep", body: "me")
        try vault.save(note)
        try vault.changePassword(current: password, new: "another Strong pass 9", clientKey: clientKey)

        #expect(throws: VaultError.invalidCredentials) {
            try Vault.unlock(at: dir, password: password, clientKey: clientKey)
        }
        let reopened = try Vault.unlock(at: dir, password: "another Strong pass 9", clientKey: clientKey)
        #expect(reopened.notes[note.id]?.body == "me")
    }

    @Test func masterKeyUnlockForBiometricPath() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, _) = try Vault.create(at: dir, password: password, kdf: .testing)
        try vault.save(Note(title: "t"))
        let reopened = try Vault.unlock(at: dir, masterKey: SymmetricKey(data: vault.masterKeyBytes()))
        #expect(reopened.notes.count == 1)
        #expect(throws: VaultError.invalidCredentials) {
            try Vault.unlock(at: dir, masterKey: SymmetricKey(size: .bits256))
        }
    }

    @Test func folderDeleteReparentsAndRejectsCycles() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, _) = try Vault.create(at: dir, password: password, kdf: .testing)
        let parent = Folder(name: "p"), child = Folder(name: "c", parentID: parent.id)
        try vault.save(parent); try vault.save(child)
        var cyclic = parent
        cyclic.parentID = child.id
        #expect(throws: VaultError.self) { try vault.save(cyclic) }

        let note = Note(title: "n", folderID: child.id)
        try vault.save(note)
        try vault.deleteFolder(child.id)
        #expect(vault.notes[note.id]?.folderID == parent.id)
        #expect(vault.folders[child.id] == nil)
    }

    @Test func syncPicksUpExternalChanges() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vaultA, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        let vaultB = try Vault.unlock(at: dir, password: password, clientKey: clientKey)
        let note = Note(title: "from A")
        try vaultA.save(note)
        #expect(vaultB.notes[note.id] == nil)
        #expect(vaultB.syncFromDisk())
        #expect(vaultB.notes[note.id]?.title == "from A")
        try vaultA.deleteNote(note.id)
        #expect(vaultB.syncFromDisk())
        #expect(vaultB.notes[note.id] == nil)
    }
}

@Suite struct BackupTests {
    @Test func exportRestoreAndSignature() throws {
        let dir = tempDirectory(), restored = tempDirectory(), archive = tempDirectory()
        defer { for url in [dir, restored, archive] { try? FileManager.default.removeItem(at: url) } }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        let ref = try vault.addAttachment(data: Data("pdf".utf8), fileName: "a.pdf")
        let note = Note(title: "backup me", attachments: [ref])
        try vault.save(note)
        try BackupArchive.export(vault: vault, to: archive)

        let result = try BackupArchive.restore(from: archive, to: restored, password: password, clientKey: clientKey)
        #expect(result.vaultID == vault.header.vaultID)
        #expect(try BackupArchive.inspect(archive).vaultID == vault.header.vaultID)
        let reopened = try Vault.unlock(at: restored, password: password, clientKey: clientKey)
        #expect(reopened.notes[note.id]?.title == "backup me")
        #expect(try reopened.attachmentData(ref) == Data("pdf".utf8))
    }

    @Test func tamperedBackupIsRejected() throws {
        let dir = tempDirectory(), restored = tempDirectory(), archive = tempDirectory()
        defer { for url in [dir, restored, archive] { try? FileManager.default.removeItem(at: url) } }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        try vault.save(Note(title: "x"))
        try BackupArchive.export(vault: vault, to: archive)
        var data = try Data(contentsOf: archive)
        data[100] ^= 0x01
        try data.write(to: archive)
        #expect(throws: VaultError.self) {
            try BackupArchive.restore(from: archive, to: restored, password: password, clientKey: clientKey)
        }
        #expect(!Vault.exists(at: restored))
    }

    @Test func truncatedBackupIsRejected() throws {
        let dir = tempDirectory(), restored = tempDirectory(), archive = tempDirectory()
        defer { for url in [dir, restored, archive] { try? FileManager.default.removeItem(at: url) } }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        try BackupArchive.export(vault: vault, to: archive)
        let data = try Data(contentsOf: archive)
        try data.prefix(data.count / 2).write(to: archive)
        #expect(throws: VaultError.self) {
            try BackupArchive.restore(from: archive, to: restored, password: password, clientKey: clientKey)
        }
    }
}

@Suite struct DeviceEnrollmentTests {
    @Test func grantRoundTripAndWrongDeviceFails() throws {
        let vaultID = UUID()
        let clientKey = SymmetricKey(size: .bits256)
        let (record, material) = try DeviceEnrollment.createRequest(deviceName: "iPhone")
        let grant = try DeviceEnrollment.makeGrant(for: record, clientKey: clientKey, vaultID: vaultID)
        let opened = try DeviceEnrollment.openGrant(grant, material: material, vaultID: vaultID)
        #expect(opened.withUnsafeBytes { Data($0) } == clientKey.withUnsafeBytes { Data($0) })

        let (_, otherMaterial) = try DeviceEnrollment.createRequest(deviceName: "attacker")
        let forged = DeviceKeyMaterial(id: material.id, seed: otherMaterial.seed)
        #expect(throws: (any Error).self) { try DeviceEnrollment.openGrant(grant, material: forged, vaultID: vaultID) }
        #expect(throws: (any Error).self) { try DeviceEnrollment.openGrant(grant, material: material, vaultID: UUID()) }
    }

    @Test func approvalThroughVaultFolder() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        let (record, material) = try DeviceEnrollment.createRequest(deviceName: "iPad")
        try Vault.writeDeviceRecord(record, to: dir)
        #expect(vault.pendingDevices().map(\.id) == [record.id])

        try vault.approve(device: vault.pendingDevices()[0], clientKey: clientKey)
        #expect(vault.pendingDevices().isEmpty)
        let stored = try #require(Vault.readDeviceRecord(id: record.id, at: dir))
        let received = try DeviceEnrollment.openGrant(try #require(stored.grant), material: material, vaultID: vault.header.vaultID)
        let reopened = try Vault.unlock(at: dir, password: password, clientKey: received)
        #expect(reopened.header.vaultID == vault.header.vaultID)
    }
}

@Suite struct MiscTests {
    @Test func recoveryKeyRoundTripAndChecksum() throws {
        let key = SymmetricKey(size: .bits256)
        let text = RecoveryKey.encode(key)
        let decoded = try RecoveryKey.decode(text.lowercased())
        #expect(decoded.withUnsafeBytes { Data($0) } == key.withUnsafeBytes { Data($0) })

        var chars = Array(text)
        let index = chars.firstIndex { $0 != "-" }!
        chars[index] = chars[index] == "A" ? "B" : "A"
        #expect(throws: VaultError.invalidRecoveryKey) { try RecoveryKey.decode(String(chars)) }
        #expect(throws: VaultError.invalidRecoveryKey) { try RecoveryKey.decode("ABC") }
    }

    @Test func passwordPolicy() {
        #expect(throws: VaultError.self) { try PasswordPolicy.validate("short1A") }
        #expect(throws: VaultError.self) { try PasswordPolicy.validate("alllowercaseletters") }
        #expect(throws: Never.self) { try PasswordPolicy.validate("long enough phrase") }
    }

    @Test func searchIsAccentAndCaseInsensitiveWithTagsAndFolders() {
        let folder = UUID()
        let a = Note(title: "Árvíztűrő tükörfúrógép", body: "hello world", folderID: folder, tags: ["gep"])
        let b = Note(title: "Other", body: "árvíz in body", tags: ["misc"])
        let index = SearchIndex(notes: [a, b])
        #expect(Set(index.search(query: "arvizturo")) == [a.id])
        #expect(index.search(query: "ÁRVÍZ").first == a.id)
        #expect(Set(index.search(query: "arviz")) == [a.id, b.id])
        #expect(index.search(query: "arviz", tag: "misc") == [b.id])
        #expect(index.search(query: "", folderIDs: [folder]) == [a.id])
        #expect(index.search(query: "hello nothing").isEmpty)
    }

    @Test func tagNormalization() {
        #expect(Tag.normalize("  #Hello World ") == "hello-world")
        #expect(Tag.normalize("#") == "")
    }

    @Test func fingerprintIsStable() {
        let key = Data(repeating: 7, count: 32)
        #expect(DeviceEnrollment.fingerprint(of: key) == DeviceEnrollment.fingerprint(of: key))
        #expect(DeviceEnrollment.fingerprint(of: key).split(separator: "-").count == 5)
    }
}
