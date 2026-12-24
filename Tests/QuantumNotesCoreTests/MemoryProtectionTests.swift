import Foundation
import Testing
@testable import QuantumNotesCore

@Suite struct MemoryProtectionTests {
    @Test func dataWipeZeroesBytes() {
        var data = Data(repeating: 0xAB, count: 64)
        data.wipe()
        #expect(data == Data(count: 64))
    }

    @Test func secureBytesKeepsContentAndReportsLockState() {
        let secret = Data((0..<32).map { UInt8($0) })
        let buffer = SecureBytes(copying: secret)
        #expect(buffer.count == 32)
        #expect(buffer.withUnsafeBytes { Data($0) } == secret)
        #expect(buffer.isLocked)
    }

    @Test func emptySecureBytesIsSafe() {
        let buffer = SecureBytes(copying: Data())
        #expect(buffer.count == 0)
    }
}
