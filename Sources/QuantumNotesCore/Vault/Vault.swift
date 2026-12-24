import CryptoKit
import Foundation

public struct VaultHeader: Codable, Equatable, Sendable {
    public var version: Int
    public var vaultID: UUID
    public var createdAt: Date
    public var kdf: KDFParams
    /// Master key sealed under the password KEK (password + client key).
    public var passwordSlot: Data
    /// Known plaintext sealed under the master key, to validate a key from the Keychain.
    public var keyCheck: Data
}

/// An unlocked vault. All data on disk is AES-256-GCM encrypted with per-file keys
/// derived from a random 256-bit master key. The master key itself is only stored
/// sealed under (password + client key) and, optionally, in the device Keychain.
///
/// Not thread-safe: use from a single actor.
public final class Vault: @unchecked Sendable {
    public static let minimumIterations = 200_000
    public static let defaultIterations = 600_000
    public static let maximumIterations = 20_000_000
    public static let maxAttachmentSize = 256 * 1024 * 1024
    static let headerFile = "vault.json"
    static let keyCheckPlaintext = Data("quantum-notes-vault-ok".utf8)

    public let directory: URL
    public internal(set) var header: VaultHeader
    public private(set) var notes: [UUID: Note] = [:]
    public private(set) var folders: [UUID: Folder] = [:]
    /// Files that failed authentication or decoding during the last scan.
    public private(set) var unreadableFiles: [String] = []
    /// When false, saves no longer add note revisions (existing history is kept).
    public var recordsHistory = true

    var masterKey: SymmetricKey
    var integrity = IntegrityTracker()
    var stamps: [String: Date] = [:]

    private init(directory: URL, header: VaultHeader, masterKey: SymmetricKey, stateDirectory: URL?) {
        self.directory = directory
        self.header = header
        self.masterKey = masterKey
        integrity.stateDirectory = stateDirectory
        if let stateDirectory {
            integrity.seen = SeenStateStore.load(directory: stateDirectory, vaultID: header.vaultID, master: masterKey)
        }
    }

    // MARK: - Create / unlock

    public static func exists(at directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(headerFile).path)
    }

    public static func readHeader(at directory: URL) throws -> VaultHeader {
        let url = directory.appendingPathComponent(headerFile)
        guard let data = try? Data(contentsOf: url) else { throw VaultError.notFound }
        guard let header = try? decoder.decode(VaultHeader.self, from: data) else {
            throw VaultError.corruptedData("vault.json")
        }
        guard (1...2).contains(header.version), header.version == header.kdf.headerVersion else {
            throw VaultError.unsupportedVersion(header.version)
        }
        return header
    }

    /// Creates a new vault. Returns the client key, which the caller must store in the
    /// Keychain and show once as the recovery key.
    /// `kdf` defaults to the current recommendation (Argon2id); tests pass cheaper settings.
    public static func create(
        at directory: URL, password: String, stateDirectory: URL? = nil, kdf: KDFParams = .recommended()
    ) throws -> (vault: Vault, clientKey: SymmetricKey) {
        guard !exists(at: directory) else { throw VaultError.vaultAlreadyExists }
        try PasswordPolicy.validate(password)

        let masterKey = SymmetricKey(size: .bits256)
        let clientKey = SymmetricKey(size: .bits256)
        let vaultID = UUID()

        let header = try makeHeader(vaultID: vaultID, createdAt: Date(), kdf: kdf, password: password, clientKey: clientKey, masterKey: masterKey)

        try createDirectory(directory)
        for sub in ["notes", "folders", "attachments", "devices"] {
            try createDirectory(directory.appendingPathComponent(sub))
        }
        try writeHeader(header, to: directory)
        let vault = Vault(directory: directory, header: header, masterKey: masterKey, stateDirectory: stateDirectory)
        try vault.rebuildManifest()
        vault.integrity.needsFullCheck = false
        return (vault, clientKey)
    }

    /// With a `stateDirectory`, repeated wrong passwords are delayed (`UnlockThrottle`).
    public static func unlock(
        at directory: URL, password: String, clientKey: SymmetricKey, stateDirectory: URL? = nil
    ) throws -> Vault {
        let header = try readHeader(at: directory)
        let masterBytes = try throttled(stateDirectory, header.vaultID) {
            try openPasswordSlot(header: header, password: password, clientKey: clientKey)
        }
        return try open(directory: directory, header: header, masterKey: SymmetricKey(data: masterBytes), stateDirectory: stateDirectory)
    }

    static func keyCheckMatches(header: VaultHeader, masterKey: SymmetricKey) -> Bool {
        let checkKey = KeySchedule.fileKey(master: masterKey, kind: .header, id: header.vaultID)
        let check = try? Sealed.open(header.keyCheck, key: checkKey, aad: Sealed.aad(kind: .header, id: header.vaultID, label: "check"))
        return check == keyCheckPlaintext
    }

    static func openPasswordSlot(header: VaultHeader, password: String, clientKey: SymmetricKey) throws -> Data {
        let kek = try KeySchedule.passwordKEK(password: password, clientKey: clientKey, kdf: header.kdf)
        do {
            return try Sealed.open(header.passwordSlot, key: kek, aad: Sealed.aad(kind: .header, id: header.vaultID, label: "slot"))
        } catch {
            throw VaultError.invalidCredentials
        }
    }

    static func throttled<T>(_ stateDirectory: URL?, _ vaultID: UUID, _ attempt: () throws -> T) throws -> T {
        guard let stateDirectory else { return try attempt() }
        return try UnlockThrottle(directory: stateDirectory, vaultID: vaultID).guarded(attempt)
    }

    /// Unlock with a master key that was released by the biometric Keychain item.
    public static func unlock(at directory: URL, masterKey: SymmetricKey, stateDirectory: URL? = nil) throws -> Vault {
        let header = try readHeader(at: directory)
        let vault = try open(directory: directory, header: header, masterKey: masterKey, stateDirectory: stateDirectory)
        // Touch ID proved the owner is present: clear the wrong-password counter.
        if let stateDirectory { UnlockThrottle(directory: stateDirectory, vaultID: header.vaultID).recordSuccess() }
        return vault
    }

    private static func open(
        directory: URL, header: VaultHeader, masterKey: SymmetricKey, stateDirectory: URL?
    ) throws -> Vault {
        guard keyCheckMatches(header: header, masterKey: masterKey) else { throw VaultError.invalidCredentials }
        let vault = Vault(directory: directory, header: header, masterKey: masterKey, stateDirectory: stateDirectory)
        try vault.completeInterruptedRotation()
        _ = vault.syncFromDisk()
        return vault
    }

    static func makeHeader(
        vaultID: UUID, createdAt: Date, kdf: KDFParams,
        password: String, clientKey: SymmetricKey, masterKey: SymmetricKey
    ) throws -> VaultHeader {
        let kek = try KeySchedule.passwordKEK(password: password, clientKey: clientKey, kdf: kdf)
        let masterBytes = masterKey.withUnsafeBytes { Data($0) }
        let slot = try Sealed.seal(masterBytes, key: kek, aad: Sealed.aad(kind: .header, id: vaultID, label: "slot"))
        let checkKey = KeySchedule.fileKey(master: masterKey, kind: .header, id: vaultID)
        let check = try Sealed.seal(keyCheckPlaintext, key: checkKey, aad: Sealed.aad(kind: .header, id: vaultID, label: "check"))
        return VaultHeader(version: kdf.headerVersion, vaultID: vaultID, createdAt: createdAt, kdf: kdf, passwordSlot: slot, keyCheck: check)
    }

    // MARK: - Credentials

    public func changePassword(current: String, new: String, clientKey: SymmetricKey) throws {
        try verifyCredentials(password: current, clientKey: clientKey)
        try PasswordPolicy.validate(new)
        let kdf = KDFParams.recommended()
        let updated = try Self.makeHeader(
            vaultID: header.vaultID, createdAt: header.createdAt, kdf: kdf,
            password: new, clientKey: clientKey, masterKey: masterKey
        )
        try Self.writeHeader(updated, to: directory)
        header = updated
        try recordHeaderChange()
    }

    /// Re-derives the password slot with the recommended KDF (Argon2id), keeping the password,
    /// client key and master key. Files are not touched.
    public func upgradeKDF(password: String, clientKey: SymmetricKey) throws {
        try verifyCredentials(password: password, clientKey: clientKey)
        let updated = try Self.makeHeader(
            vaultID: header.vaultID, createdAt: header.createdAt, kdf: .recommended(),
            password: password, clientKey: clientKey, masterKey: masterKey
        )
        try Self.writeHeader(updated, to: directory)
        header = updated
        try recordHeaderChange()
    }

    /// Raw master key for storing in the biometric Keychain item. The caller should `wipe()` it after use.
    public func masterKeyBytes() -> Data {
        masterKey.withUnsafeBytes { Data($0) }
    }

    /// ML-DSA-87 key used to sign backups. Derived from the master key, so it needs no extra storage.
    func signingKey() throws -> MLDSA87.PrivateKey {
        var seed = KeySchedule.signingSeed(master: masterKey)
        defer { seed.wipe() }
        return try MLDSA87.PrivateKey(seedRepresentation: seed, publicKey: nil)
    }

    public func signingPublicKey() throws -> Data {
        try signingKey().publicKey.rawRepresentation
    }

    // MARK: - Notes and folders

    /// Writes the note and returns it with its revision history updated.
    @discardableResult
    public func save(_ note: Note) throws -> Note {
        var stored = note
        if recordsHistory {
            stored.revisions = NoteHistory.revisions(after: note, previous: notes[note.id])
        } else {
            stored.revisions = notes[note.id]?.revisions ?? note.revisions
        }
        try writeObject(stored, kind: .note, id: stored.id, directory: "notes", ext: "qn")
        notes[stored.id] = stored
        return stored
    }

    /// Replaces the note's title, body and tags with those of an earlier revision.
    ///
    /// The state being replaced is always kept as its own, closed revision first, so a restore
    /// can itself be undone and never folds into (and overwrites) a recent edit.
    @discardableResult
    public func restoreRevision(_ revisionID: UUID, in noteID: UUID, at date: Date = Date()) throws -> Note {
        guard let note = notes[noteID], let source = note.revisions.first(where: { $0.id == revisionID }) else {
            throw VaultError.notFound
        }
        var preserved = note
        if preserved.revisions.last?.hasSameContent(as: note) != true {
            preserved.revisions.append(NoteRevision(of: note, date: note.modifiedAt, updatedAt: note.modifiedAt, isOpen: false))
        }
        preserved.revisions[preserved.revisions.count - 1].isOpen = false

        var restored = preserved
        restored.title = source.title
        restored.body = source.body
        restored.tags = source.tags
        restored.modifiedAt = max(date, note.modifiedAt)
        restored.revisions = NoteHistory.revisions(after: restored, previous: preserved)
        try writeObject(restored, kind: .note, id: restored.id, directory: "notes", ext: "qn")
        notes[restored.id] = restored
        return restored
    }

    public func deleteNote(_ id: UUID) throws {
        guard let note = notes[id] else { throw VaultError.notFound }
        for attachment in note.attachments {
            try? removeFile(directory: "attachments", id: attachment.id, ext: "qa")
        }
        try removeFile(directory: "notes", id: id, ext: "qn")
        notes[id] = nil
    }

    public func save(_ folder: Folder) throws {
        var ancestor = folder.parentID
        while let current = ancestor {
            if current == folder.id { throw VaultError.corruptedData("mappa hurok") }
            ancestor = folders[current]?.parentID
        }
        try writeObject(folder, kind: .folder, id: folder.id, directory: "folders", ext: "qf")
        folders[folder.id] = folder
    }

    /// Removes the folder for good. Child folders and notes move to the deleted folder's parent.
    /// The app uses `moveFolderToTrash` instead, which keeps everything restorable.
    public func deleteFolder(_ id: UUID) throws {
        guard let folder = folders[id] else { throw VaultError.notFound }
        for var child in folders.values where child.parentID == id {
            child.parentID = folder.parentID
            try save(child)
        }
        for var note in notes.values where note.folderID == id {
            note.folderID = folder.parentID
            try save(note)
        }
        try removeFolderPermanently(id)
    }

    func removeFolderPermanently(_ id: UUID) throws {
        try removeFile(directory: "folders", id: id, ext: "qf")
        folders[id] = nil
    }

    // MARK: - Attachments

    public func addAttachment(data: Data, fileName: String) throws -> AttachmentRef {
        guard data.count <= Self.maxAttachmentSize else { throw VaultError.attachmentTooLarge }
        let ref = AttachmentRef(fileName: (fileName as NSString).lastPathComponent, size: data.count)
        let key = KeySchedule.fileKey(master: masterKey, kind: .attachment, id: ref.id)
        let sealed = try Sealed.seal(data, key: key, aad: Sealed.aad(kind: .attachment, id: ref.id))
        try write(sealed, directory: "attachments", id: ref.id, ext: "qa")
        return ref
    }

    public func attachmentData(_ ref: AttachmentRef) throws -> Data {
        let url = fileURL(directory: "attachments", id: ref.id, ext: "qa")
        guard let blob = try? Data(contentsOf: url) else { throw VaultError.notFound }
        let key = KeySchedule.fileKey(master: masterKey, kind: .attachment, id: ref.id)
        return try Sealed.open(blob, key: key, aad: Sealed.aad(kind: .attachment, id: ref.id))
    }

    public func removeAttachment(_ ref: AttachmentRef) throws {
        try removeFile(directory: "attachments", id: ref.id, ext: "qa")
    }

    // MARK: - Devices

    public func pendingDevices() -> [DeviceRecord] {
        deviceRecords().filter { $0.grant == nil }
    }

    public func deviceRecords() -> [DeviceRecord] {
        let dir = directory.appendingPathComponent("devices")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? Self.decoder.decode(DeviceRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    public func approve(device: DeviceRecord, clientKey: SymmetricKey) throws {
        var record = device
        record.grant = try DeviceEnrollment.makeGrant(for: device, clientKey: clientKey, vaultID: header.vaultID)
        try Self.writeDeviceRecord(record, to: directory)
    }

    public static func writeDeviceRecord(_ record: DeviceRecord, to directory: URL) throws {
        let url = directory.appendingPathComponent("devices").appendingPathComponent("\(record.id.uuidString).json")
        try createDirectory(url.deletingLastPathComponent())
        try write(encoder.encode(record), to: url)
    }

    public static func readDeviceRecord(id: UUID, at directory: URL) -> DeviceRecord? {
        let url = directory.appendingPathComponent("devices").appendingPathComponent("\(id.uuidString).json")
        return (try? Data(contentsOf: url)).flatMap { try? decoder.decode(DeviceRecord.self, from: $0) }
    }

    // MARK: - Sync from disk

    /// Re-reads files that changed on disk (for example delivered by iCloud Drive or
    /// Syncthing). Returns true when notes or folders changed.
    @discardableResult
    public func syncFromDisk() -> Bool {
        unreadableFiles = []
        var changed = false
        changed = refresh(kind: .note, directory: "notes", ext: "qn", store: &notes) || changed
        changed = refresh(kind: .folder, directory: "folders", ext: "qf", store: &folders) || changed
        return syncIntegrity() || changed
    }

    private func refresh<T: Codable & Identifiable>(
        kind: FileKind, directory name: String, ext: String, store: inout [UUID: T]
    ) -> Bool where T.ID == UUID {
        let dir = directory.appendingPathComponent(name)
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        var seen = Set<UUID>()
        var changed = false
        for url in urls where url.pathExtension == ext {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else {
                unreadableFiles.append("\(name)/\(url.lastPathComponent)")
                continue
            }
            seen.insert(id)
            let stamp = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let key = "\(name)/\(url.lastPathComponent)"
            if stamps[key] == stamp, store[id] != nil { continue }
            do {
                store[id] = try readObject(T.self, kind: kind, id: id, url: url)
                stamps[key] = stamp
                changed = true
            } catch {
                unreadableFiles.append(key)
            }
        }
        for id in Array(store.keys) where !seen.contains(id) {
            store[id] = nil
            stamps["\(name)/\(id.uuidString).\(ext)"] = nil
            changed = true
        }
        return changed
    }

    // MARK: - Encrypted file helpers

    private func writeObject<T: Encodable>(_ value: T, kind: FileKind, id: UUID, directory: String, ext: String) throws {
        let key = KeySchedule.fileKey(master: masterKey, kind: kind, id: id)
        let sealed = try Sealed.seal(Self.encoder.encode(value), key: key, aad: Sealed.aad(kind: kind, id: id), pad: true)
        try write(sealed, directory: directory, id: id, ext: ext)
    }

    private func readObject<T: Decodable>(_ type: T.Type, kind: FileKind, id: UUID, url: URL) throws -> T {
        let blob = try Data(contentsOf: url)
        let key = KeySchedule.fileKey(master: masterKey, kind: kind, id: id)
        let plain = try Sealed.open(blob, key: key, aad: Sealed.aad(kind: kind, id: id), padded: true)
        return try Self.decoder.decode(type, from: plain)
    }

    private func write(_ data: Data, directory name: String, id: UUID, ext: String) throws {
        let url = fileURL(directory: name, id: id, ext: ext)
        try Self.createDirectory(url.deletingLastPathComponent())
        try Self.write(data, to: url)
        stamps["\(name)/\(id.uuidString).\(ext)"] =
            try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        try recordWrite(path: "\(name)/\(id.uuidString).\(ext)", data: data, url: url)
    }

    private func removeFile(directory name: String, id: UUID, ext: String) throws {
        let url = fileURL(directory: name, id: id, ext: ext)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
        stamps["\(name)/\(id.uuidString).\(ext)"] = nil
        try recordRemoval(path: "\(name)/\(id.uuidString).\(ext)")
    }

    private func fileURL(directory name: String, id: UUID, ext: String) -> URL {
        directory.appendingPathComponent(name).appendingPathComponent("\(id.uuidString).\(ext)")
    }

    static func writeHeader(_ header: VaultHeader, to directory: URL) throws {
        try write(encoder.encode(header), to: directory.appendingPathComponent(headerFile))
    }

    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func createDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
