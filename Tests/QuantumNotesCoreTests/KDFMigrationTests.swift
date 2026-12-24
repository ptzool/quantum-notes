import CryptoKit
import Foundation
import Testing
@testable import QuantumNotesCore

private let password = "correct horse 7 battery"

private func tempDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("qn-kdf-\(UUID().uuidString)")
}

@Suite struct KDFMigrationTests {
    @Test func newVaultsUseArgon2idAndHeaderVersion2() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        #expect(vault.header.kdf.algorithm == KDFParams.argon2id)
        #expect(vault.header.version == 2)
        #expect(try Vault.readHeader(at: dir).version == 2)
        #expect(try Vault.unlock(at: dir, password: password, clientKey: clientKey).header.vaultID == vault.header.vaultID)
        #expect(throws: VaultError.invalidCredentials) {
            try Vault.unlock(at: dir, password: "wrong password 123", clientKey: clientKey)
        }
    }

    @Test func recommendedSettingsAreStrongAndWithinBounds() {
        let kdf = KDFParams.recommended()
        #expect(kdf.algorithm == KDFParams.argon2id)
        #expect((kdf.memoryKiB ?? 0) >= 262_144)
        #expect(KDFParams.argon2MemoryRange.contains(kdf.memoryKiB ?? 0))
        #expect(KDFParams.argon2IterationRange.contains(kdf.iterations))
        #expect(kdf.salt.count == 32)
        #expect(!kdf.isOutdated)
        #expect(KDFParams.legacyPBKDF2().isOutdated)
        #expect(KDFParams.testing.isOutdated, "test settings are weaker than the recommendation")
    }

    @Test func legacyPBKDF2VaultStillOpensAndUpgradesInPlace() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .legacyPBKDF2())
        let note = try vault.save(Note(title: "régi", body: "tartalom"))
        #expect(vault.header.version == 1 && vault.header.kdf.algorithm == KDFParams.pbkdf2)
        let masterBefore = vault.masterKeyBytes()

        let reopened = try Vault.unlock(at: dir, password: password, clientKey: clientKey)
        #expect(reopened.header.kdf.isOutdated)
        try reopened.upgradeKDF(password: password, clientKey: clientKey)
        #expect(reopened.header.kdf.algorithm == KDFParams.argon2id && reopened.header.version == 2)
        #expect(reopened.masterKeyBytes() == masterBefore, "only the password slot changes")

        let upgraded = try Vault.unlock(at: dir, password: password, clientKey: clientKey)
        #expect(upgraded.notes[note.id]?.body == "tartalom")
        #expect(upgraded.integrityIssues.isEmpty)
        #expect(throws: VaultError.invalidCredentials) { try reopened.upgradeKDF(password: "wrong password 123", clientKey: clientKey) }
    }

    @Test func passwordChangeMigratesToArgon2id() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .legacyPBKDF2())
        try vault.changePassword(current: password, new: "another long password 9", clientKey: clientKey)
        let header = try Vault.readHeader(at: dir)
        #expect(header.kdf.algorithm == KDFParams.argon2id && header.version == 2)
        #expect(try Vault.unlock(at: dir, password: "another long password 9", clientKey: clientKey).integrityIssues.isEmpty)
    }

    @Test func tamperedArgon2ParametersAreRejectedBeforeAnyWork() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (_, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        let original = try Vault.readHeader(at: dir)
        let tamperings: [(inout VaultHeader) -> Void] = [
            { $0.kdf.memoryKiB = KDFParams.argon2MemoryRange.upperBound + 1 },   // would exhaust memory
            { $0.kdf.memoryKiB = 1024 },                                          // below the floor
            { $0.kdf.iterations = 1_000 },                                        // would hang
            { $0.kdf.parallelism = 0 },
            { $0.kdf.parallelism = 64 },
            { $0.kdf.memoryKiB = nil },
            { $0.kdf.algorithm = "scrypt" },
        ]
        for tamper in tamperings {
            var header = original
            tamper(&header)
            try Vault.writeHeader(header, to: dir)
            let started = Date()
            #expect(throws: VaultError.self) { try Vault.unlock(at: dir, password: password, clientKey: clientKey) }
            #expect(Date().timeIntervalSince(started) < 1, "rejected without running the KDF")
        }
    }

    @Test func headerVersionMustMatchTheKDF() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try Vault.create(at: dir, password: password, kdf: .testing)
        var header = try Vault.readHeader(at: dir)
        header.version = 1   // an Argon2id header claiming the old format
        try Vault.writeHeader(header, to: dir)
        #expect(throws: VaultError.unsupportedVersion(1)) { try Vault.readHeader(at: dir) }
        header.version = 3
        try Vault.writeHeader(header, to: dir)
        #expect(throws: VaultError.unsupportedVersion(3)) { try Vault.readHeader(at: dir) }
    }

    @Test func oldHeaderJSONWithoutArgonFieldsDecodes() throws {
        let json = #"{"algorithm":"pbkdf2-hmac-sha512","iterations":600000,"salt":"AAAAAAAAAAAAAAAAAAAAAA=="}"#
        let kdf = try JSONDecoder().decode(KDFParams.self, from: Data(json.utf8))
        #expect(kdf.memoryKiB == nil && kdf.parallelism == nil && kdf.headerVersion == 1)
    }
}
