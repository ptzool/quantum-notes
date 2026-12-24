import CryptoKit
import Foundation

/// Human-readable encoding of the 256-bit client key (Base32 + 2-byte checksum).
public enum RecoveryKey {
    static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    public static func encode(_ key: SymmetricKey) -> String {
        let raw = key.withUnsafeBytes { Data($0) }
        let checksum = Data(SHA256.hash(data: raw).prefix(2))
        let text = base32Encode(raw + checksum)
        return stride(from: 0, to: text.count, by: 5)
            .map { String(text.dropFirst($0).prefix(5)) }
            .joined(separator: "-")
    }

    public static func decode(_ text: String) throws -> SymmetricKey {
        let cleaned = text.uppercased().filter { alphabet.contains($0) }
        guard let bytes = base32Decode(cleaned), bytes.count == 34 else { throw VaultError.invalidRecoveryKey }
        let raw = bytes.prefix(32)
        let checksum = bytes.suffix(2)
        guard Data(SHA256.hash(data: raw).prefix(2)) == checksum else { throw VaultError.invalidRecoveryKey }
        return SymmetricKey(data: raw)
    }

    /// Accepts either the full recovery key or at least `threshold` Shamir shares, one per line.
    public static func decodeAny(_ text: String) throws -> SymmetricKey {
        if let key = try? decode(text) { return key }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        var secret = try SecretSharing.combine(lines)
        defer { secret.wipe() }
        guard secret.count == 32 else { throw VaultError.invalidShares("a titok mérete nem 256 bit") }
        return SymmetricKey(data: secret)
    }

    static func base32Encode(_ data: Data) -> String {
        var output = ""
        var buffer = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                output.append(alphabet[(buffer >> (bits - 5)) & 31])
                bits -= 5
            }
            buffer &= (1 << bits) - 1
        }
        if bits > 0 { output.append(alphabet[(buffer << (5 - bits)) & 31]) }
        return output
    }

    static func base32Decode(_ text: String) -> Data? {
        var output = Data()
        var buffer = 0
        var bits = 0
        for character in text {
            guard let value = alphabet.firstIndex(of: character) else { return nil }
            buffer = (buffer << 5) | value
            bits += 5
            if bits >= 8 {
                output.append(UInt8((buffer >> (bits - 8)) & 0xFF))
                bits -= 8
            }
            buffer &= (1 << bits) - 1
        }
        return output
    }
}
