import Foundation
import Testing
@testable import QuantumNotesCore

@Suite struct Argon2Tests {
    /// RFC 9106, section 5.3 (Argon2id test vector, version 0x13).
    @Test func matchesRFC9106TestVector() throws {
        let tag = try Argon2id.derive(
            password: [UInt8](repeating: 0x01, count: 32),
            salt: [UInt8](repeating: 0x02, count: 16),
            parameters: .init(iterations: 3, memoryKiB: 32, parallelism: 4),
            length: 32,
            secret: [UInt8](repeating: 0x03, count: 8),
            associatedData: [UInt8](repeating: 0x04, count: 12)
        )
        let expected = "0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659"
        #expect(tag.map { String(format: "%02x", $0) }.joined() == expected)
    }

    @Test func differentInputsGiveDifferentKeys() throws {
        let parameters = Argon2id.Parameters(iterations: 1, memoryKiB: 1024, parallelism: 1)
        let a = try Argon2id.derive(password: Array("jelszó".utf8), salt: [UInt8](repeating: 1, count: 16), parameters: parameters)
        let b = try Argon2id.derive(password: Array("jelszó".utf8), salt: [UInt8](repeating: 2, count: 16), parameters: parameters)
        let c = try Argon2id.derive(password: Array("jelszo".utf8), salt: [UInt8](repeating: 1, count: 16), parameters: parameters)
        #expect(a.count == 64 && a != b && a != c)
        #expect(try Argon2id.derive(password: Array("jelszó".utf8), salt: [UInt8](repeating: 1, count: 16), parameters: parameters) == a)
    }

    @Test func rejectsInvalidParameters() {
        #expect(throws: VaultError.self) {
            try Argon2id.derive(password: [1], salt: [UInt8](repeating: 0, count: 16), parameters: .init(iterations: 0, memoryKiB: 1024, parallelism: 1))
        }
        #expect(throws: VaultError.self) {
            try Argon2id.derive(password: [1], salt: [1, 2], parameters: .init(iterations: 1, memoryKiB: 1024, parallelism: 1))
        }
    }

    @Test(.disabled("manual timing"), arguments: [(3, 65_536, 4), (3, 131_072, 4), (3, 262_144, 4), (2, 19_456, 1)])
    func timing(_ t: Int, _ m: Int, _ p: Int) throws {
        let start = Date()
        _ = try Argon2id.derive(password: Array("correct horse".utf8), salt: [UInt8](repeating: 7, count: 32),
                                parameters: .init(iterations: t, memoryKiB: m, parallelism: p))
        print("ARGON2 t=\(t) m=\(m / 1024)MiB p=\(p): \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    }
}
