import CryptoKit
import Foundation

/// Shamir secret sharing over GF(256) (AES polynomial 0x11B), byte by byte.
///
/// A share is Base32 text of `version | threshold | x | SHA-256(secret)[0..<4] | y bytes`
/// plus a 2-byte checksum. Any `threshold` shares recover the secret; fewer reveal nothing
/// about it. The embedded hash lets `combine` detect shares from different splits.
public enum SecretSharing {
    private static let version: UInt8 = 1
    private static let headerLength = 7

    public static func split(_ secret: Data, threshold: Int, count: Int) throws -> [String] {
        guard (2...255).contains(count), (2...count).contains(threshold), !secret.isEmpty else {
            throw VaultError.invalidShares("érvénytelen küszöb vagy darabszám")
        }
        let check = Data(SHA256.hash(data: secret).prefix(4))
        var ys = [[UInt8]](repeating: [], count: count)
        for byte in secret {
            let coefficients = [byte] + (1..<threshold).map { _ in UInt8.random(in: 0...255) }
            for index in 0..<count {
                ys[index].append(evaluate(coefficients, at: UInt8(index + 1)))
            }
        }
        return (0..<count).map { index in
            let bytes = Data([version, UInt8(threshold), UInt8(index + 1)]) + check + Data(ys[index])
            return format(bytes + Data(SHA256.hash(data: bytes).prefix(2)))
        }
    }

    public static func combine(_ texts: [String]) throws -> Data {
        let shares = try texts.map(parse)
        guard let first = shares.first else { throw VaultError.invalidShares("nincs megadva rész") }
        guard shares.allSatisfy({ $0.threshold == first.threshold && $0.check == first.check && $0.y.count == first.y.count }) else {
            throw VaultError.invalidShares("a részek nem ugyanabból a felosztásból valók")
        }
        let unique = Dictionary(shares.map { ($0.x, $0) }, uniquingKeysWith: { first, _ in first }).values.sorted { $0.x < $1.x }
        guard unique.count >= Int(first.threshold) else {
            throw VaultError.invalidShares(L10n.tr("kevés rész: %lld van, %lld kell", unique.count, Int(first.threshold)))
        }
        let used = Array(unique.prefix(Int(first.threshold)))
        let secret = Data((0..<first.y.count).map { position in interpolateAtZero(used.map { ($0.x, $0.y[position]) }) })
        guard Data(SHA256.hash(data: secret).prefix(4)) == first.check else {
            throw VaultError.invalidShares("az összerakott titok ellenőrzőösszege hibás")
        }
        return secret
    }

    // MARK: - Encoding

    private struct Share {
        let threshold: UInt8
        let x: UInt8
        let check: Data
        let y: [UInt8]
    }

    private static func parse(_ text: String) throws -> Share {
        let cleaned = text.uppercased().filter { RecoveryKey.alphabet.contains($0) }
        guard let bytes = RecoveryKey.base32Decode(cleaned), bytes.count > headerLength + 2 else {
            throw VaultError.invalidShares("hibás formátum")
        }
        let body = bytes.prefix(bytes.count - 2)
        guard Data(SHA256.hash(data: body).prefix(2)) == bytes.suffix(2) else {
            throw VaultError.invalidShares("elgépelés (az ellenőrzőösszeg nem egyezik)")
        }
        let b = Array(body)
        guard b[0] == version, b[1] >= 2, b[2] >= 1 else { throw VaultError.invalidShares("ismeretlen verzió") }
        return Share(threshold: b[1], x: b[2], check: Data(b[3..<7]), y: Array(b[7...]))
    }

    private static func format(_ bytes: Data) -> String {
        let text = RecoveryKey.base32Encode(bytes)
        return stride(from: 0, to: text.count, by: 5).map { String(text.dropFirst($0).prefix(5)) }.joined(separator: "-")
    }

    // MARK: - GF(256)

    private static func multiply(_ a: UInt8, _ b: UInt8) -> UInt8 {
        var (a, b, product) = (a, b, UInt8(0))
        while b != 0 {
            if b & 1 != 0 { product ^= a }
            let carry = a & 0x80
            a <<= 1
            if carry != 0 { a ^= 0x1B }
            b >>= 1
        }
        return product
    }

    private static func inverse(_ a: UInt8) -> UInt8 {
        var result: UInt8 = 1
        for _ in 0..<254 { result = multiply(result, a) }
        return result
    }

    private static func evaluate(_ coefficients: [UInt8], at x: UInt8) -> UInt8 {
        coefficients.reversed().reduce(0) { multiply($0, x) ^ $1 }
    }

    private static func interpolateAtZero(_ points: [(x: UInt8, y: UInt8)]) -> UInt8 {
        var result: UInt8 = 0
        for (i, point) in points.enumerated() {
            var numerator: UInt8 = 1
            var denominator: UInt8 = 1
            for (j, other) in points.enumerated() where i != j {
                numerator = multiply(numerator, other.x)
                denominator = multiply(denominator, point.x ^ other.x)
            }
            result ^= multiply(point.y, multiply(numerator, inverse(denominator)))
        }
        return result
    }
}
