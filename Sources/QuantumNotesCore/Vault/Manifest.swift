import CryptoKit
import Foundation

/// A discrepancy between the vault folder and the signed manifest, or between the manifest
/// and what this device has seen before. Issues are warnings: the data stays readable.
public enum IntegrityIssue: Hashable, Sendable, CustomStringConvertible {
    case manifestMissing
    case manifestInvalid
    case manifestRolledBack(seen: UInt64, found: UInt64)
    case headerChanged
    case fileMissing(String)
    case fileModified(String)
    case fileUnlisted(String)
    case fileRolledBack(String)

    public var description: String {
        switch self {
        case .manifestMissing: L10n.tr("A manifest hiányzik, pedig ez az eszköz már látott egyet.")
        case .manifestInvalid: L10n.tr("A manifest sérült, hamisított vagy nem ehhez a széfhez tartozik.")
        case .manifestRolledBack(let seen, let found):
            L10n.tr("A manifest régebbi állapotra lépett vissza (látott: %lld, most: %lld).", Int(seen), Int(found))
        case .headerChanged: L10n.tr("A vault.json eltér a manifestben rögzítettől.")
        case .fileMissing(let path): L10n.tr("Hiányzó fájl: %@", path)
        case .fileModified(let path): L10n.tr("Megváltozott vagy visszacserélt fájl: %@", path)
        case .fileUnlisted(let path): L10n.tr("Ismeretlen fájl a manifestben nem szereplő helyen: %@", path)
        case .fileRolledBack(let path): L10n.tr("Régebbi verzióra visszaállított fájl: %@", path)
        }
    }
}

struct ManifestEntry: Codable, Equatable {
    /// Increases with every write of this file by any device.
    var version: UInt64
    /// SHA-256 of the file bytes as stored (the ciphertext).
    var hash: Data
}

struct ManifestPayload: Codable {
    var vaultID: UUID
    /// Increases with every manifest write. A lower value than this device has seen means rollback.
    var sequence: UInt64
    var updatedAt: Date
    var headerHash: Data
    var entries: [String: ManifestEntry]
}

/// The payload bytes and an ML-DSA-87 signature over exactly those bytes.
private struct SignedManifest: Codable {
    var payload: Data
    var signature: Data
}

/// `manifest.qm`: the signed payload, sealed with AES-256-GCM under a key derived from the master key.
enum ManifestCodec {
    private static func key(master: SymmetricKey, vaultID: UUID) -> SymmetricKey {
        KeySchedule.fileKey(master: master, kind: .manifest, id: vaultID)
    }

    static func seal(_ payload: ManifestPayload, master: SymmetricKey, signingKey: MLDSA87.PrivateKey) throws -> Data {
        let bytes = try Vault.encoder.encode(payload)
        let signed = SignedManifest(payload: bytes, signature: try signingKey.signature(for: bytes))
        return try Sealed.seal(
            Vault.encoder.encode(signed),
            key: key(master: master, vaultID: payload.vaultID),
            aad: Sealed.aad(kind: .manifest, id: payload.vaultID),
            pad: true
        )
    }

    static func open(
        _ blob: Data, vaultID: UUID, master: SymmetricKey, publicKey: MLDSA87.PublicKey
    ) throws -> ManifestPayload {
        let plain = try Sealed.open(
            blob, key: key(master: master, vaultID: vaultID),
            aad: Sealed.aad(kind: .manifest, id: vaultID), padded: true
        )
        let signed = try Vault.decoder.decode(SignedManifest.self, from: plain)
        guard publicKey.isValidSignature(signed.signature, for: signed.payload) else {
            throw VaultError.corruptedData("manifest aláírás")
        }
        let payload = try Vault.decoder.decode(ManifestPayload.self, from: signed.payload)
        guard payload.vaultID == vaultID else { throw VaultError.corruptedData("manifest széf-azonosító") }
        return payload
    }
}

/// What this device last saw. Lives outside the vault folder so the sync provider cannot roll it back.
struct SeenState: Codable, Equatable {
    var sequence: UInt64 = 0
    var versions: [String: UInt64] = [:]
}

enum SeenStateStore {
    private static func url(_ directory: URL, _ vaultID: UUID) -> URL {
        directory.appendingPathComponent("\(vaultID.uuidString).qs")
    }

    static func load(directory: URL, vaultID: UUID, master: SymmetricKey) -> SeenState? {
        guard let blob = try? Data(contentsOf: url(directory, vaultID)),
              let plain = try? Sealed.open(
                blob, key: KeySchedule.fileKey(master: master, kind: .state, id: vaultID),
                aad: Sealed.aad(kind: .state, id: vaultID)
              )
        else { return nil }
        return try? Vault.decoder.decode(SeenState.self, from: plain)
    }

    static func save(_ state: SeenState, directory: URL, vaultID: UUID, master: SymmetricKey) throws {
        try Vault.createDirectory(directory)
        let sealed = try Sealed.seal(
            Vault.encoder.encode(state),
            key: KeySchedule.fileKey(master: master, kind: .state, id: vaultID),
            aad: Sealed.aad(kind: .state, id: vaultID)
        )
        try Vault.write(sealed, to: url(directory, vaultID))
    }
}

/// Mutable integrity bookkeeping of one open vault.
struct IntegrityTracker {
    var stateDirectory: URL?
    var sequence: UInt64 = 0
    var entries: [String: ManifestEntry] = [:]
    var headerHash = Data()
    var seen: SeenState?
    var manifestStamp: Date?
    /// Problems found when the manifest itself was last loaded.
    var manifestIssues: [IntegrityIssue] = []
    var hashResults: [String: (stamp: Date, hash: Data)] = [:]
    var issues: [IntegrityIssue] = []
    var needsFullCheck = true
}
