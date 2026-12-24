import CryptoKit
import Foundation

/// Key rotation.
///
/// Master key rotation re-encrypts every file under a new master key without a window in
/// which the vault is unreadable:
///
/// 1. every file is re-encrypted into `<name>.new` next to the original (old key still valid),
/// 2. `vault.json` is replaced atomically with a header for the new key (the commit point),
/// 3. each `<name>.new` is moved over its original.
///
/// A crash before step 2 leaves only `.new` files that the old key cannot open; they are
/// discarded. A crash after step 2 leaves some originals still under the old key, but the
/// matching `.new` files open under the new key and are moved into place the next time the
/// vault is opened. Run it while no other device has the vault open.
extension Vault {
    static let pendingSuffix = ".new"
    private static let staleAfter: TimeInterval = 3600

    private static let layout: [(directory: String, ext: String, kind: FileKind, padded: Bool)] = [
        ("notes", "qn", .note, true),
        ("folders", "qf", .folder, true),
        ("attachments", "qa", .attachment, false),
    ]

    // MARK: - Master key

    public func rotateMasterKey(
        password: String, clientKey: SymmetricKey, progress: ((Int, Int) -> Void)? = nil
    ) throws {
        try verifyCredentials(password: password, clientKey: clientKey)
        guard integrity.issues.isEmpty else {
            throw VaultError.rotationBlocked("előbb vizsgáld meg az integritási figyelmeztetéseket")
        }
        guard unreadableFiles.isEmpty else { throw VaultError.rotationBlocked("vannak olvashatatlan fájlok") }

        let newKey = SymmetricKey(size: .bits256)
        let newHeader: VaultHeader
        let entries: [String: ManifestEntry]
        let sequence: UInt64
        let headerData: Data
        do {
            entries = try stageReencrypted(newKey: newKey, progress: progress)
            let kdf = KDFParams(algorithm: KDFParams.pbkdf2, iterations: Self.defaultIterations, salt: KeySchedule.randomBytes(32))
            newHeader = try Self.makeHeader(
                vaultID: header.vaultID, createdAt: header.createdAt, kdf: kdf,
                password: password, clientKey: clientKey, masterKey: newKey
            )
            headerData = try Self.encoder.encode(newHeader)
            sequence = max(integrity.sequence, integrity.seen?.sequence ?? 0) + 1
            try stageManifest(newKey: newKey, entries: entries, sequence: sequence, headerData: headerData)
            try Self.write(headerData, to: directory.appendingPathComponent(Self.headerFile)) // commit point
        } catch {
            try? completeInterruptedRotation(discardStale: true)
            throw error
        }

        masterKey = newKey
        header = newHeader
        integrity.entries = entries
        integrity.sequence = sequence
        integrity.headerHash = Data(SHA256.hash(data: headerData))
        integrity.hashResults = [:]
        integrity.manifestIssues = []
        integrity.needsFullCheck = true
        stamps = [:]
        try updateSeen(force: true)
        try completeInterruptedRotation()
        syncFromDisk()
    }

    private func stageReencrypted(newKey: SymmetricKey, progress: ((Int, Int) -> Void)?) throws -> [String: ManifestEntry] {
        let files = Self.layout.flatMap { item in
            diskFileNames(in: item.directory).map { (item, $0) }
        }
        var entries: [String: ManifestEntry] = [:]
        for (index, (item, name)) in files.enumerated() {
            guard name.hasSuffix(".\(item.ext)"),
                  let id = UUID(uuidString: String(name.dropLast(item.ext.count + 1)))
            else { throw VaultError.corruptedData("\(item.directory)/\(name)") }
            let path = "\(item.directory)/\(name)"
            let blob = try Data(contentsOf: directory.appendingPathComponent(path))
            var plain = try Sealed.open(
                blob, key: KeySchedule.fileKey(master: masterKey, kind: item.kind, id: id),
                aad: Sealed.aad(kind: item.kind, id: id), padded: item.padded
            )
            defer { plain.wipe() }
            let sealed = try Sealed.seal(
                plain, key: KeySchedule.fileKey(master: newKey, kind: item.kind, id: id),
                aad: Sealed.aad(kind: item.kind, id: id), pad: item.padded
            )
            try Self.write(sealed, to: directory.appendingPathComponent(path + Self.pendingSuffix))
            entries[path] = ManifestEntry(
                version: (integrity.entries[path]?.version ?? integrity.seen?.versions[path] ?? 0) + 1,
                hash: Data(SHA256.hash(data: sealed))
            )
            progress?(index + 1, files.count)
        }
        return entries
    }

    private func stageManifest(newKey: SymmetricKey, entries: [String: ManifestEntry], sequence: UInt64, headerData: Data) throws {
        let payload = ManifestPayload(
            vaultID: header.vaultID, sequence: sequence, updatedAt: Date(),
            headerHash: Data(SHA256.hash(data: headerData)), entries: entries
        )
        var seed = KeySchedule.signingSeed(master: newKey)
        defer { seed.wipe() }
        let signingKey = try MLDSA87.PrivateKey(seedRepresentation: seed, publicKey: nil)
        let blob = try ManifestCodec.seal(payload, master: newKey, signingKey: signingKey)
        try Self.write(blob, to: manifestURL.appendingPathExtension("new"))
    }

    // MARK: - Recovery

    /// Finishes or discards the staged files of an interrupted master key rotation.
    func completeInterruptedRotation(discardStale: Bool = false) throws {
        let fileManager = FileManager.default
        for (path, kind, id) in pendingFiles() {
            let pendingURL = directory.appendingPathComponent(path + Self.pendingSuffix)
            let target = directory.appendingPathComponent(path)
            guard let blob = try? Data(contentsOf: pendingURL) else { continue }
            let opens = (try? Sealed.open(
                blob, key: KeySchedule.fileKey(master: masterKey, kind: kind, id: id), aad: Sealed.aad(kind: kind, id: id)
            )) != nil
            if opens {
                if fileManager.fileExists(atPath: target.path) {
                    _ = try fileManager.replaceItemAt(target, withItemAt: pendingURL)
                } else {
                    try fileManager.moveItem(at: pendingURL, to: target)
                }
            } else if discardStale || isStale(pendingURL) {
                try fileManager.removeItem(at: pendingURL)
            }
        }
    }

    private func pendingFiles() -> [(path: String, kind: FileKind, id: UUID)] {
        var found: [(String, FileKind, UUID)] = []
        for item in Self.layout {
            for name in pendingNames(in: item.directory) {
                let base = String(name.dropLast(Self.pendingSuffix.count))
                guard base.hasSuffix(".\(item.ext)"),
                      let id = UUID(uuidString: String(base.dropLast(item.ext.count + 1)))
                else { continue }
                found.append(("\(item.directory)/\(base)", item.kind, id))
            }
        }
        let rootPending = FileManager.default.fileExists(
            atPath: directory.appendingPathComponent(Self.manifestFile + Self.pendingSuffix).path
        )
        if rootPending { found.append((Self.manifestFile, .manifest, header.vaultID)) }
        return found
    }

    private func pendingNames(in subdirectory: String) -> [String] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory.appendingPathComponent(subdirectory), includingPropertiesForKeys: nil
        )) ?? []
        return urls.map(\.lastPathComponent).filter { $0.hasSuffix(Self.pendingSuffix) }
    }

    private func diskFileNames(in subdirectory: String) -> [String] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory.appendingPathComponent(subdirectory), includingPropertiesForKeys: nil
        )) ?? []
        return urls.map(\.lastPathComponent).filter { !$0.hasPrefix(".") && !$0.hasSuffix(Self.pendingSuffix) }.sorted()
    }

    private func isStale(_ url: URL) -> Bool {
        guard let modified = Self.modificationDate(url) else { return true }
        return Date().timeIntervalSince(modified) > Self.staleAfter
    }

    // MARK: - Client key

    /// Replaces the client key. Files stay as they are (they depend only on the master key).
    /// Device grants carry the old client key, so granted device records are removed and
    /// those devices must be paired again.
    public func rotateClientKey(password: String, currentClientKey: SymmetricKey, newClientKey: SymmetricKey) throws {
        try verifyCredentials(password: password, clientKey: currentClientKey)
        let kdf = KDFParams(algorithm: KDFParams.pbkdf2, iterations: Self.defaultIterations, salt: KeySchedule.randomBytes(32))
        let updated = try Self.makeHeader(
            vaultID: header.vaultID, createdAt: header.createdAt, kdf: kdf,
            password: password, clientKey: newClientKey, masterKey: masterKey
        )
        try Self.writeHeader(updated, to: directory)
        header = updated
        try recordHeaderChange()
        for record in deviceRecords() where record.grant != nil {
            try FileManager.default.removeItem(
                at: directory.appendingPathComponent("devices/\(record.id.uuidString).json")
            )
        }
    }

    func verifyCredentials(password: String, clientKey: SymmetricKey) throws {
        let kek = try KeySchedule.passwordKEK(password: password, clientKey: clientKey, kdf: header.kdf)
        guard (try? Sealed.open(header.passwordSlot, key: kek, aad: Sealed.aad(kind: .header, id: header.vaultID, label: "slot"))) != nil else {
            throw VaultError.invalidCredentials
        }
    }
}
