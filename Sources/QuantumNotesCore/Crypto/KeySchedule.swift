import CommonCrypto
import CryptoKit
import Foundation

/// The kind of encrypted object. Part of every key derivation and AAD so that
/// a ciphertext can never be replayed as a different kind of object.
public enum FileKind: String, Sendable {
    case note, folder, attachment, header, backup, manifest, state
}

/// Password key derivation settings, stored in `vault.json`.
///
/// `algorithm` versions the scheme. Vaults created before 0.6 use PBKDF2; new vaults, password
/// changes, key rotations and the explicit upgrade use Argon2id. Older app versions refuse
/// Argon2id vaults through the header version (2) instead of misreading them.
public struct KDFParams: Codable, Equatable, Sendable {
    public var algorithm: String
    /// PBKDF2 rounds, or Argon2id passes (t).
    public var iterations: Int
    public var salt: Data
    /// Argon2id memory in KiB (m). nil for PBKDF2.
    public var memoryKiB: Int?
    /// Argon2id lanes (p). nil for PBKDF2.
    public var parallelism: Int?

    public static let pbkdf2 = "pbkdf2-hmac-sha512"
    public static let argon2id = "argon2id-v19"

    /// Bounds checked before any work, since the header is not authenticated. Weakening the
    /// parameters does not help an attacker (the password slot only opens with the original
    /// ones); the bounds stop a tampered header from hanging or exhausting memory.
    public static let argon2MemoryRange = 19_456...1_048_576   // 19 MiB (OWASP minimum) to 1 GiB
    public static let argon2IterationRange = 1...10
    public static let argon2ParallelismRange = 1...16

    /// t=3, 256 MiB, 4 lanes: about 0.2 s on Apple silicon, above RFC 9106's 64 MiB profile.
    public static func recommended() -> KDFParams {
        KDFParams(algorithm: argon2id, iterations: 3, salt: KeySchedule.randomBytes(32), memoryKiB: 262_144, parallelism: 4)
    }

    public static func legacyPBKDF2() -> KDFParams {
        KDFParams(algorithm: pbkdf2, iterations: Vault.defaultIterations, salt: KeySchedule.randomBytes(32))
    }

    /// True when this vault should move to the current recommendation.
    public var isOutdated: Bool {
        let current = KDFParams.recommended()
        return algorithm != KDFParams.argon2id || iterations < current.iterations
            || (memoryKiB ?? 0) < (current.memoryKiB ?? 0)
    }

    public var displayName: String {
        switch algorithm {
        case KDFParams.argon2id: "Argon2id (t=\(iterations), \((memoryKiB ?? 0) / 1024) MiB, p=\(parallelism ?? 0))"
        case KDFParams.pbkdf2: "PBKDF2-HMAC-SHA512 (\(iterations))"
        default: algorithm
        }
    }

    /// Header format version that matches this KDF.
    var headerVersion: Int { algorithm == KDFParams.argon2id ? 2 : 1 }
}

extension UUID {
    var bytes: Data { withUnsafeBytes(of: uuid) { Data($0) } }
}

enum KeySchedule {
    /// Per-object key derived from the master key. Every file gets its own AES key,
    /// so random 96-bit nonces never accumulate on a single key.
    static func fileKey(master: SymmetricKey, kind: FileKind, id: UUID) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: master,
            salt: id.bytes,
            info: Data("qn/v1/\(kind.rawValue)".utf8),
            outputByteCount: 32
        )
    }

    /// 32-byte seed for the ML-DSA-87 backup signing key, derived from the master key.
    static func signingSeed(master: SymmetricKey) -> Data {
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: master,
            salt: Data(),
            info: Data("qn/v1/backup-signing".utf8),
            outputByteCount: 32
        )
        return key.withUnsafeBytes { Data($0) }
    }

    /// Key-encryption key for the password slot. Requires BOTH the password and the
    /// 256-bit client key, so a stolen vault plus a guessed password is not enough.
    static func passwordKEK(password: String, clientKey: SymmetricKey, kdf: KDFParams) throws -> SymmetricKey {
        var stretched = try stretch(password: password, kdf: kdf)
        var clientKeyBytes = clientKey.withUnsafeBytes { Data($0) }
        var material = stretched + clientKeyBytes
        defer {
            stretched.wipe()
            clientKeyBytes.wipe()
            material.wipe()
        }
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: material),
            salt: kdf.salt,
            info: Data(kdf.algorithm == KDFParams.pbkdf2 ? "qn/v1/password-kek".utf8 : "qn/v2/password-kek/\(kdf.algorithm)".utf8),
            outputByteCount: 32
        )
    }

    /// The slow, salted part. `vault.json` is unauthenticated input, so every parameter is
    /// bounded before any work is done.
    private static func stretch(password: String, kdf: KDFParams) throws -> Data {
        guard kdf.salt.count >= 16, kdf.salt.count <= 64 else { throw VaultError.corruptedData("KDF paraméterek") }
        switch kdf.algorithm {
        case KDFParams.pbkdf2:
            guard (Vault.minimumIterations...Vault.maximumIterations).contains(kdf.iterations),
                  kdf.memoryKiB == nil, kdf.parallelism == nil
            else { throw VaultError.corruptedData("KDF paraméterek") }
            return try pbkdf2(password: password, salt: kdf.salt, iterations: kdf.iterations)
        case KDFParams.argon2id:
            guard let memory = kdf.memoryKiB, let lanes = kdf.parallelism,
                  KDFParams.argon2MemoryRange.contains(memory),
                  KDFParams.argon2IterationRange.contains(kdf.iterations),
                  KDFParams.argon2ParallelismRange.contains(lanes),
                  memory >= 8 * lanes
            else { throw VaultError.corruptedData("KDF paraméterek") }
            var passwordBytes = Array(password.precomposedStringWithCanonicalMapping.utf8)
            defer { passwordBytes.wipe() }
            return try Argon2id.derive(
                password: passwordBytes, salt: Array(kdf.salt),
                parameters: .init(iterations: kdf.iterations, memoryKiB: memory, parallelism: lanes)
            )
        default:
            throw VaultError.corruptedData("KDF paraméterek")
        }
    }

    private static func pbkdf2(password: String, salt: Data, iterations: Int) throws -> Data {
        var passwordUTF8 = Array(password.precomposedStringWithCanonicalMapping.utf8)
        let passwordBytes = passwordUTF8.map { Int8(bitPattern: $0) }
        var derived = [UInt8](repeating: 0, count: 64)
        defer {
            passwordUTF8.wipe()
            derived.wipe()
        }
        let status = salt.withUnsafeBytes { saltBuffer in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                passwordBytes, passwordBytes.count,
                saltBuffer.bindMemory(to: UInt8.self).baseAddress, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512),
                UInt32(iterations),
                &derived, derived.count
            )
        }
        guard status == kCCSuccess else { throw VaultError.corruptedData("PBKDF2") }
        return Data(derived)
    }

    static func randomBytes(_ count: Int) -> Data {
        SymmetricKey(size: SymmetricKeySize(bitCount: count * 8)).withUnsafeBytes { Data($0) }
    }
}
