import CryptoKit
import Foundation

/// Rollback and deletion protection.
///
/// `manifest.qm` lists every note, folder and attachment file with a version counter and a
/// SHA-256 hash, plus the hash of `vault.json`. It is signed with ML-DSA-87 and sealed.
/// Each device also remembers (outside the vault folder) the highest manifest sequence it has
/// seen, so a sync provider that serves an older manifest or older files is detected.
///
/// Limits: two devices writing at the same time race on the single manifest file, which can
/// produce false warnings; `acceptCurrentState()` re-baselines. Between full checks (unlock),
/// files are re-hashed only when their modification time changes.
extension Vault {
    static let manifestFile = "manifest.qm"
    private static let protectedDirectories = ["notes", "folders", "attachments"]

    /// Where devices keep their last-seen manifest state by default.
    public static var defaultStateDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("QuantumNotes", isDirectory: true)
            .appendingPathComponent("State", isDirectory: true)
    }

    public var integrityIssues: [IntegrityIssue] { integrity.issues }

    /// Grows with every write to the vault by any device (the signed manifest sequence).
    /// Equal values mean nothing was written in between, which is what automatic backup checks.
    public var changeSequence: UInt64 { integrity.sequence }

    /// Trusts what is on disk now: rebuilds and re-signs the manifest. Use after the user has
    /// reviewed the warnings (for example after a deliberate restore from backup).
    public func acceptCurrentState() throws {
        integrity.manifestIssues = []
        try rebuildManifest()
        syncIntegrity()
    }

    // MARK: - Recording own writes

    func recordWrite(path: String, data: Data, url: URL) throws {
        let version = (integrity.entries[path]?.version ?? integrity.seen?.versions[path] ?? 0) + 1
        let hash = Data(SHA256.hash(data: data))
        integrity.entries[path] = ManifestEntry(version: version, hash: hash)
        if let stamp = Self.modificationDate(url) { integrity.hashResults[path] = (stamp, hash) }
        try persistManifest()
    }

    func recordRemoval(path: String) throws {
        guard integrity.entries.removeValue(forKey: path) != nil else { return }
        integrity.hashResults[path] = nil
        try persistManifest()
    }

    func recordHeaderChange() throws {
        integrity.headerHash = try headerHashOnDisk()
        try persistManifest()
    }

    // MARK: - Manifest file

    var manifestURL: URL { directory.appendingPathComponent(Self.manifestFile) }

    func persistManifest() throws {
        integrity.sequence = max(integrity.sequence, integrity.seen?.sequence ?? 0) + 1
        let payload = ManifestPayload(
            vaultID: header.vaultID, sequence: integrity.sequence, updatedAt: Date(),
            headerHash: integrity.headerHash, entries: integrity.entries
        )
        let blob = try ManifestCodec.seal(payload, master: masterKey, signingKey: signingKey())
        try Self.write(blob, to: manifestURL)
        integrity.manifestStamp = Self.modificationDate(manifestURL)
        try updateSeen()
    }

    /// Builds the manifest from the files on disk, keeping version counters monotonic.
    func rebuildManifest() throws {
        var entries: [String: ManifestEntry] = [:]
        for path in diskFiles() {
            let url = directory.appendingPathComponent(path)
            let hash = Data(SHA256.hash(data: try Data(contentsOf: url)))
            let previous = integrity.entries[path]
            let base = previous?.version ?? integrity.seen?.versions[path] ?? 0
            entries[path] = ManifestEntry(version: previous?.hash == hash ? base : base + 1, hash: hash)
            if let stamp = Self.modificationDate(url) { integrity.hashResults[path] = (stamp, hash) }
        }
        integrity.entries = entries
        integrity.headerHash = try headerHashOnDisk()
        try persistManifest()
    }

    func updateSeen(force: Bool = false) throws {
        var state = integrity.seen ?? SeenState()
        guard integrity.sequence >= state.sequence else { return }
        state.sequence = integrity.sequence
        state.versions = integrity.entries.mapValues(\.version)
        guard force || state != integrity.seen else { return }
        integrity.seen = state
        if let stateDirectory = integrity.stateDirectory {
            try SeenStateStore.save(state, directory: stateDirectory, vaultID: header.vaultID, master: masterKey)
        }
    }

    // MARK: - Verification

    /// Compares the vault folder with the manifest. Returns true when the issue list changed.
    @discardableResult
    func syncIntegrity() -> Bool {
        let before = integrity.issues
        let full = integrity.needsFullCheck
        integrity.needsFullCheck = false
        switch readManifest(force: full) {
        case .unchanged: break
        case .absent: handleAbsentManifest()
        case .invalid(let stamp):
            integrity.manifestStamp = stamp
            integrity.manifestIssues = [.manifestInvalid]
        case .loaded(let payload, let stamp): adopt(payload, stamp: stamp)
        }
        integrity.issues = (integrity.manifestIssues + checkFiles(full: full)).sorted { $0.description < $1.description }
        return integrity.issues != before
    }

    private enum ManifestRead {
        case unchanged, absent
        case invalid(Date?)
        case loaded(ManifestPayload, Date?)
    }

    private func readManifest(force: Bool) -> ManifestRead {
        guard let stamp = Self.modificationDate(manifestURL) else { return .absent }
        if !force, stamp == integrity.manifestStamp { return .unchanged }
        guard let blob = try? Data(contentsOf: manifestURL),
              let publicKey = try? signingKey().publicKey,
              let payload = try? ManifestCodec.open(blob, vaultID: header.vaultID, master: masterKey, publicKey: publicKey)
        else { return .invalid(stamp) }
        return .loaded(payload, stamp)
    }

    private func handleAbsentManifest() {
        integrity.manifestStamp = nil
        if max(integrity.sequence, integrity.seen?.sequence ?? 0) > 0 {
            integrity.manifestIssues = [.manifestMissing]
            return
        }
        // First contact with a vault that has no manifest yet (older vault or new device): adopt it.
        do {
            try rebuildManifest()
        } catch {
            integrity.manifestIssues = [.manifestMissing]
        }
    }

    private func adopt(_ payload: ManifestPayload, stamp: Date?) {
        var issues: [IntegrityIssue] = []
        if let seen = integrity.seen {
            if payload.sequence < seen.sequence {
                issues.append(.manifestRolledBack(seen: seen.sequence, found: payload.sequence))
            }
            for (path, entry) in payload.entries where entry.version < (seen.versions[path] ?? 0) {
                issues.append(.fileRolledBack(path))
            }
        }
        integrity.sequence = payload.sequence
        integrity.entries = payload.entries
        integrity.headerHash = payload.headerHash
        integrity.manifestStamp = stamp
        integrity.manifestIssues = issues
        // Best effort: a failed bookkeeping write is retried on the next manifest write.
        try? updateSeen()
    }

    private func checkFiles(full: Bool) -> [IntegrityIssue] {
        var issues: [IntegrityIssue] = []
        for (path, entry) in integrity.entries {
            let url = directory.appendingPathComponent(path)
            guard let stamp = Self.modificationDate(url) else {
                integrity.hashResults[path] = nil
                issues.append(.fileMissing(path))
                continue
            }
            if currentHash(path: path, url: url, stamp: stamp, full: full) != entry.hash {
                issues.append(.fileModified(path))
            }
        }
        for path in diskFiles() where integrity.entries[path] == nil {
            issues.append(.fileUnlisted(path))
        }
        if !integrity.headerHash.isEmpty, (try? headerHashOnDisk()) != integrity.headerHash {
            issues.append(.headerChanged)
        }
        return issues
    }

    private func currentHash(path: String, url: URL, stamp: Date, full: Bool) -> Data? {
        if !full, let cached = integrity.hashResults[path], cached.stamp == stamp { return cached.hash }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let hash = Data(SHA256.hash(data: data))
        integrity.hashResults[path] = (stamp, hash)
        return hash
    }

    // MARK: - Helpers

    private func diskFiles() -> [String] {
        Self.protectedDirectories.flatMap { sub -> [String] in
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: directory.appendingPathComponent(sub), includingPropertiesForKeys: nil
            )) ?? []
            return urls.map(\.lastPathComponent).filter { !$0.hasPrefix(".") && !$0.hasSuffix(Vault.pendingSuffix) }.sorted().map { "\(sub)/\($0)" }
        }
    }

    func headerHashOnDisk() throws -> Data {
        Data(SHA256.hash(data: try Data(contentsOf: directory.appendingPathComponent(Self.headerFile))))
    }

    static func modificationDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}
