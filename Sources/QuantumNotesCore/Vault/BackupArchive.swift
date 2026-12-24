import CryptoKit
import Foundation

/// Single-file backup of a vault.
///
/// The archive stores the already-encrypted vault files verbatim, so a backup is exactly
/// as confidential as the vault itself and needs the same password and client key to open.
/// The whole archive is signed with ML-DSA-87 (key derived from the vault master key)
/// to detect corruption and tampering.
///
/// Layout: `"QNBK1\n"` | u64 createdAt | u32 count | count x (u32 pathLen, path, u64 dataLen, data)
///         | u32 sigLen | signature | u32 pubLen | public key.
/// The signature covers every byte before `u32 sigLen`.
public enum BackupArchive {
    private static let magic = Data("QNBK1\n".utf8)
    private static let allowedTopLevel: Set<String> = ["notes", "folders", "attachments", "devices"]

    public struct RestoreResult: Sendable {
        /// ML-DSA-87 public key that signed the archive. Compare with
        /// `Vault.signingPublicKey()` after unlocking to authenticate the origin.
        public let signerPublicKey: Data
        public let createdAt: Date
        public let fileCount: Int
    }

    public static func export(vault: Vault, to url: URL) throws {
        var body = magic
        body.appendInteger(UInt64(Date().timeIntervalSince1970))
        let files = try vaultFiles(in: vault.directory)
        body.appendInteger(UInt32(files.count))
        for relativePath in files {
            let data = try Data(contentsOf: vault.directory.appendingPathComponent(relativePath))
            let path = Data(relativePath.utf8)
            body.appendInteger(UInt32(path.count))
            body.append(path)
            body.appendInteger(UInt64(data.count))
            body.append(data)
        }
        let signingKey = try vault.signingKey()
        let signature = try signingKey.signature(for: body)
        let publicKey = signingKey.publicKey.rawRepresentation
        body.appendInteger(UInt32(signature.count))
        body.append(signature)
        body.appendInteger(UInt32(publicKey.count))
        body.append(publicKey)
        try Vault.write(body, to: url)
    }

    /// Verifies the archive and writes it into `directory` (which must not contain a vault).
    public static func restore(from url: URL, to directory: URL) throws -> RestoreResult {
        let archive = try Data(contentsOf: url)
        var reader = ByteReader(data: archive)
        guard try reader.read(count: magic.count) == magic else { throw VaultError.invalidBackup("formátum") }
        let createdAt = Date(timeIntervalSince1970: TimeInterval(try reader.readInteger(UInt64.self)))
        let count = try reader.readSize(UInt32.self)

        var entries: [(path: String, data: Data)] = []
        for _ in 0..<count {
            let pathLength = try reader.readSize(UInt32.self)
            guard pathLength <= 512, let path = String(data: try reader.read(count: pathLength), encoding: .utf8) else {
                throw VaultError.invalidBackup("fájlnév")
            }
            let dataLength = try reader.readSize(UInt64.self)
            entries.append((path, try reader.read(count: dataLength)))
        }
        let signedLength = reader.offset
        let signature = try reader.read(count: try reader.readSize(UInt32.self))
        let publicKeyBytes = try reader.read(count: try reader.readSize(UInt32.self))
        guard reader.isAtEnd else { throw VaultError.invalidBackup("felesleges adat") }

        let publicKey = try MLDSA87.PublicKey(rawRepresentation: publicKeyBytes)
        guard publicKey.isValidSignature(signature, for: archive.prefix(signedLength)) else {
            throw VaultError.invalidBackup("az aláírás érvénytelen")
        }
        guard !Vault.exists(at: directory) else { throw VaultError.vaultAlreadyExists }
        // Validate everything before the first byte is written, so a bad archive leaves nothing behind.
        for entry in entries { try validate(path: entry.path) }
        guard Set(entries.map(\.path)).count == entries.count else { throw VaultError.invalidBackup("ismétlődő útvonal") }
        try Vault.createDirectory(directory)
        for entry in entries {
            let target = directory.appendingPathComponent(entry.path)
            try Vault.createDirectory(target.deletingLastPathComponent())
            try Vault.write(entry.data, to: target)
        }
        return RestoreResult(signerPublicKey: publicKeyBytes, createdAt: createdAt, fileCount: entries.count)
    }

    /// Rejects absolute paths, `..` segments and anything outside the known vault layout.
    private static func validate(path: String) throws {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let safe = !path.hasPrefix("/") && !parts.contains("..") && !parts.contains(".") && !parts.contains("")
        if path == Vault.headerFile || path == Vault.manifestFile { return }
        guard safe, parts.count == 2, allowedTopLevel.contains(parts[0]) else {
            throw VaultError.invalidBackup(L10n.tr("váratlan útvonal: %@", path))
        }
    }

    private static func vaultFiles(in directory: URL) throws -> [String] {
        var files = [Vault.headerFile]
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent(Vault.manifestFile).path) {
            files.append(Vault.manifestFile)
        }
        for sub in allowedTopLevel.sorted() {
            let urls = (try? FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent(sub), includingPropertiesForKeys: nil)) ?? []
            files += urls.map(\.lastPathComponent).filter { !$0.hasSuffix(Vault.pendingSuffix) }.map { "\(sub)/\($0)" }.sorted()
        }
        return files
    }
}

private extension Data {
    mutating func appendInteger<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}

private struct ByteReader {
    let data: Data
    private(set) var offset = 0

    init(data: Data) { self.data = data }

    var isAtEnd: Bool { offset == data.count }

    mutating func read(count: Int) throws -> Data {
        guard count >= 0, count <= data.count - offset else { throw VaultError.invalidBackup("csonka fájl") }
        defer { offset += count }
        return data.subdata(in: (data.startIndex + offset)..<(data.startIndex + offset + count))
    }

    /// A length field as `Int`. Rejects values that do not fit instead of trapping.
    mutating func readSize<T: FixedWidthInteger & UnsignedInteger>(_ type: T.Type) throws -> Int {
        guard let size = Int(exactly: try readInteger(type)) else { throw VaultError.invalidBackup("érvénytelen méret") }
        return size
    }

    mutating func readInteger<T: FixedWidthInteger>(_: T.Type) throws -> T {
        try read(count: MemoryLayout<T>.size).reduce(T.zero) { ($0 << 8) | T($1) }
    }
}
