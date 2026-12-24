import CryptoKit
import Foundation

/// Authenticated encryption container: `"QN1"` + AES-256-GCM(nonce || ciphertext || tag).
/// The AAD binds each ciphertext to its kind and id.
enum Sealed {
    private static let magic = Data("QN1".utf8)
    private static let paddingBlock = 512

    static func aad(kind: FileKind, id: UUID, label: String = "") -> Data {
        Data("qn/v1/\(kind.rawValue)/\(id.uuidString)/\(label)".utf8)
    }

    static func seal(_ plaintext: Data, key: SymmetricKey, aad: Data, pad: Bool = false) throws -> Data {
        let payload = pad ? addPadding(plaintext) : plaintext
        let box = try AES.GCM.seal(payload, using: key, authenticating: aad)
        guard let combined = box.combined else { throw VaultError.corruptedData("nonce") }
        return magic + combined
    }

    static func open(_ blob: Data, key: SymmetricKey, aad: Data, padded: Bool = false) throws -> Data {
        guard blob.count > magic.count + 28, blob.prefix(magic.count) == magic else {
            throw VaultError.corruptedData("formátum")
        }
        do {
            let box = try AES.GCM.SealedBox(combined: blob.dropFirst(magic.count))
            let plaintext = try AES.GCM.open(box, using: key, authenticating: aad)
            return padded ? try removePadding(plaintext) : plaintext
        } catch let error as VaultError {
            throw error
        } catch {
            throw VaultError.corruptedData("hitelesítés sikertelen")
        }
    }

    /// Length-prefixed zero padding to a multiple of 512 bytes to hide exact note sizes.
    private static func addPadding(_ data: Data) -> Data {
        var out = Data()
        withUnsafeBytes(of: UInt32(data.count).bigEndian) { out.append(contentsOf: $0) }
        out.append(data)
        let remainder = out.count % paddingBlock
        if remainder != 0 { out.append(Data(count: paddingBlock - remainder)) }
        return out
    }

    private static func removePadding(_ data: Data) throws -> Data {
        guard data.count >= 4 else { throw VaultError.corruptedData("padding") }
        let length = data.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        guard length <= data.count - 4 else { throw VaultError.corruptedData("padding") }
        return Data(data.dropFirst(4).prefix(length))
    }
}
