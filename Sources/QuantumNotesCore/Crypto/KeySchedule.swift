import CommonCrypto
import CryptoKit
import Foundation

/// The kind of encrypted object. Part of every key derivation and AAD so that
/// a ciphertext can never be replayed as a different kind of object.
public enum FileKind: String, Sendable {
    case note, folder, attachment, header, backup, manifest, state
}

public struct KDFParams: Codable, Equatable, Sendable {
    public var algorithm: String
    public var iterations: Int
    public var salt: Data

    public static let pbkdf2 = "pbkdf2-hmac-sha512"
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
        // vault.json is unauthenticated input: bound the work and the salt so a tampered header
        // cannot hang or crash the unlock (UInt32 conversion below) or weaken the salt.
        guard kdf.algorithm == KDFParams.pbkdf2,
              (Vault.minimumIterations...Vault.maximumIterations).contains(kdf.iterations),
              kdf.salt.count >= 16, kdf.salt.count <= 64
        else {
            throw VaultError.corruptedData("KDF paraméterek")
        }
        var stretched = try pbkdf2(password: password, salt: kdf.salt, iterations: kdf.iterations)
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
            info: Data("qn/v1/password-kek".utf8),
            outputByteCount: 32
        )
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
