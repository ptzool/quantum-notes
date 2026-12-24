import CryptoKit
import Foundation

public struct DeviceGrant: Codable, Equatable, Sendable {
    public var encapsulated: Data
    public var sealedClientKey: Data
    public var grantedAt: Date
}

public struct DeviceRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var publicKey: Data
    public var createdAt: Date
    public var grant: DeviceGrant?

    public var fingerprint: String { DeviceEnrollment.fingerprint(of: publicKey) }
}

/// Secret half of a pending device enrollment. The caller keeps it in the Keychain.
public struct DeviceKeyMaterial: Codable, Sendable {
    public var id: UUID
    public var seed: Data
}

/// Post-quantum device pairing over an untrusted sync folder.
///
/// The new device publishes an ML-KEM-1024 public key. An unlocked device encapsulates
/// to it and seals the client key under the resulting shared secret (AES-256-GCM).
/// Both users compare the key fingerprint out of band before approving, so a party
/// that can write to the sync folder cannot substitute its own key unnoticed.
public enum DeviceEnrollment {
    public static func createRequest(deviceName: String) throws -> (record: DeviceRecord, material: DeviceKeyMaterial) {
        let privateKey = try MLKEM1024.PrivateKey.generate()
        let id = UUID()
        let record = DeviceRecord(
            id: id,
            name: deviceName,
            publicKey: privateKey.publicKey.rawRepresentation,
            createdAt: Date(),
            grant: nil
        )
        return (record, DeviceKeyMaterial(id: id, seed: privateKey.seedRepresentation))
    }

    public static func makeGrant(for record: DeviceRecord, clientKey: SymmetricKey, vaultID: UUID) throws -> DeviceGrant {
        do {
            let publicKey = try MLKEM1024.PublicKey(rawRepresentation: record.publicKey)
            let result = try publicKey.encapsulate()
            let wrapKey = grantKey(sharedSecret: result.sharedSecret, vaultID: vaultID, deviceID: record.id)
            let clientKeyBytes = clientKey.withUnsafeBytes { Data($0) }
            let sealed = try Sealed.seal(clientKeyBytes, key: wrapKey, aad: grantAAD(vaultID: vaultID, deviceID: record.id))
            return DeviceGrant(encapsulated: result.encapsulated, sealedClientKey: sealed, grantedAt: Date())
        } catch {
            throw VaultError.enrollmentFailed(error.localizedDescription)
        }
    }

    public static func openGrant(_ grant: DeviceGrant, material: DeviceKeyMaterial, vaultID: UUID) throws -> SymmetricKey {
        do {
            let privateKey = try MLKEM1024.PrivateKey(seedRepresentation: material.seed, publicKey: nil)
            let sharedSecret = try privateKey.decapsulate(grant.encapsulated)
            let wrapKey = grantKey(sharedSecret: sharedSecret, vaultID: vaultID, deviceID: material.id)
            let bytes = try Sealed.open(grant.sealedClientKey, key: wrapKey, aad: grantAAD(vaultID: vaultID, deviceID: material.id))
            guard bytes.count == 32 else { throw VaultError.corruptedData("kliens kulcs hossza") }
            return SymmetricKey(data: bytes)
        } catch let error as VaultError {
            throw error
        } catch {
            throw VaultError.enrollmentFailed(error.localizedDescription)
        }
    }

    /// Short, comparable digest of the public key, e.g. `A1B2-C3D4-E5F6-0718-293A`.
    public static func fingerprint(of publicKey: Data) -> String {
        let digest = SHA256.hash(data: publicKey).prefix(10).map { String(format: "%02X", $0) }
        return stride(from: 0, to: digest.count, by: 2).map { digest[$0] + digest[$0 + 1] }.joined(separator: "-")
    }

    private static func grantKey(sharedSecret: SymmetricKey, vaultID: UUID, deviceID: UUID) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: sharedSecret,
            salt: vaultID.bytes + deviceID.bytes,
            info: Data("qn/v1/device-grant".utf8),
            outputByteCount: 32
        )
    }

    private static func grantAAD(vaultID: UUID, deviceID: UUID) -> Data {
        Data("qn/v1/device-grant/\(vaultID.uuidString)/\(deviceID.uuidString)".utf8)
    }
}
