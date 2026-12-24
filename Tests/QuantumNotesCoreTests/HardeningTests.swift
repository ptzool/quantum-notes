import CryptoKit
import Foundation
import Testing
@testable import QuantumNotesCore

private let password = "correct horse 7 battery"

private func temp(_ prefix: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

@Suite struct HardeningTests {
    @Test func tamperedKDFParametersAreRejectedNotExecuted() throws {
        let dir = temp("qn-hd")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (_, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        var header = try Vault.readHeader(at: dir)

        for iterations in [Int.max, Int(UInt32.max) + 1, Vault.maximumIterations + 1] {
            header.kdf.iterations = iterations
            try Vault.writeHeader(header, to: dir)
            #expect(throws: VaultError.self) { try Vault.unlock(at: dir, password: password, clientKey: clientKey) }
        }
        header.kdf.iterations = Vault.defaultIterations
        header.kdf.salt = Data([1, 2, 3])
        try Vault.writeHeader(header, to: dir)
        #expect(throws: VaultError.self) { try Vault.unlock(at: dir, password: password, clientKey: clientKey) }
    }

    @Test func hugeLengthFieldInBackupDoesNotCrash() throws {
        var archive = Data("QNBK1\n".utf8)
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.bigEndian) { archive.append(contentsOf: $0) } }
        append(UInt64(0))
        append(UInt32(1))
        let path = Data("vault.json".utf8)
        append(UInt32(path.count))
        archive.append(path)
        append(UInt64.max)

        let file = temp("qn-hd-bk")
        let target = temp("qn-hd-out")
        defer { for url in [file, target] { try? FileManager.default.removeItem(at: url) } }
        try archive.write(to: file)
        #expect(throws: VaultError.self) { try BackupArchive.restore(from: file, to: target, password: password, clientKey: SymmetricKey(size: .bits256)) }
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }

    @Test func archiveWithBadPathWritesNothing() throws {
        let dir = temp("qn-hd"), archive = temp("qn-hd-bk"), target = temp("qn-hd-out")
        defer { for url in [dir, archive, target] { try? FileManager.default.removeItem(at: url) } }
        let (vault, _) = try Vault.create(at: dir, password: password, kdf: .testing)
        try vault.save(Note(title: "t"))
        try BackupArchive.export(vault: vault, to: archive)

        // Re-sign an archive that contains a path outside the vault layout.
        var forged = Data("QNBK1\n".utf8)
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.bigEndian) { forged.append(contentsOf: $0) } }
        append(UInt64(0))
        append(UInt32(2))
        for (path, body) in [("vault.json", Data("{}".utf8)), ("../escape.txt", Data("x".utf8))] {
            let bytes = Data(path.utf8)
            append(UInt32(bytes.count)); forged.append(bytes)
            append(UInt64(body.count)); forged.append(body)
        }
        let key = try MLDSA87.PrivateKey()
        let signature = try key.signature(for: forged)
        append(UInt32(signature.count)); forged.append(signature)
        let publicKey = key.publicKey.rawRepresentation
        append(UInt32(publicKey.count)); forged.append(publicKey)
        try forged.write(to: archive)

        #expect(throws: VaultError.self) { try BackupArchive.restore(from: archive, to: target, password: password, clientKey: SymmetricKey(size: .bits256)) }
        #expect(!FileManager.default.fileExists(atPath: target.path))
        #expect(!FileManager.default.fileExists(atPath: target.deletingLastPathComponent().appendingPathComponent("escape.txt").path))
    }
}
