import CryptoKit
import Foundation
import Testing
@testable import QuantumNotesCore

private let password = "correct horse 7 battery"

private func temp(_ prefix: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

@Suite struct UnlockThrottleTests {
    @Test func delaysGrowAfterTheFreeAttempts() {
        #expect((0...3).map(UnlockThrottle.delay(afterFailures:)) == [0, 0, 0, 0])
        #expect(UnlockThrottle.delay(afterFailures: 4) == 5)
        #expect(UnlockThrottle.delay(afterFailures: 5) == 15)
        #expect(UnlockThrottle.delay(afterFailures: 100) == 900)
    }

    @Test func waitCountsDownAndIgnoresClockGoingBack() {
        let dir = temp("qn-throttle")
        defer { try? FileManager.default.removeItem(at: dir) }
        let throttle = UnlockThrottle(directory: dir, vaultID: UUID())
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        for _ in 0..<4 { throttle.recordFailure(now: t0) }
        #expect(throttle.remainingWait(now: t0) == 5)
        #expect(throttle.remainingWait(now: t0.addingTimeInterval(3)) == 2)
        #expect(throttle.remainingWait(now: t0.addingTimeInterval(6)) == 0)
        #expect(throttle.remainingWait(now: t0.addingTimeInterval(-3600)) == 5, "moving the clock back does not help")
        throttle.recordSuccess()
        #expect(throttle.failures == 0 && throttle.remainingWait(now: t0) == 0)
    }

    @Test func unlockIsDelayedAfterRepeatedWrongPasswords() throws {
        let dir = temp("qn-throttle-vault"), state = temp("qn-throttle-state")
        defer { for url in [dir, state] { try? FileManager.default.removeItem(at: url) } }
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)
        let throttle = UnlockThrottle(directory: state, vaultID: vault.header.vaultID)

        for _ in 0..<UnlockThrottle.freeAttempts {
            #expect(throws: VaultError.invalidCredentials) {
                try Vault.unlock(at: dir, password: "wrong password 123", clientKey: clientKey, stateDirectory: state)
            }
        }
        #expect(throttle.failures == 3)
        #expect(throws: VaultError.invalidCredentials) {
            try Vault.unlock(at: dir, password: "wrong password 123", clientKey: clientKey, stateDirectory: state)
        }
        // Now even the right password has to wait, and the attempt is not counted.
        #expect(throws: VaultError.tooManyAttempts(5)) {
            try Vault.unlock(at: dir, password: password, clientKey: clientKey, stateDirectory: state)
        }
        #expect(throttle.failures == 4)
        let wrongKey = SymmetricKey(size: .bits256)
        #expect(throws: VaultError.tooManyAttempts(5)) {
            try Vault.unlock(at: dir, password: password, clientKey: wrongKey, stateDirectory: state)
        }
    }

    @Test func successResetsAndPasswordChecksInsideTheVaultAreThrottled() throws {
        let dir = temp("qn-throttle-vault"), state = temp("qn-throttle-state")
        defer { for url in [dir, state] { try? FileManager.default.removeItem(at: url) } }
        let (created, clientKey) = try Vault.create(at: dir, password: password, stateDirectory: state, kdf: .testing)
        let throttle = UnlockThrottle(directory: state, vaultID: created.header.vaultID)
        #expect(throws: VaultError.invalidCredentials) {
            try Vault.unlock(at: dir, password: "wrong password 123", clientKey: clientKey, stateDirectory: state)
        }
        let vault = try Vault.unlock(at: dir, password: password, clientKey: clientKey, stateDirectory: state)
        #expect(throttle.failures == 0)

        for _ in 0..<4 {
            #expect(throws: VaultError.invalidCredentials) { try vault.verifyCredentials(password: "nope nope nope 1", clientKey: clientKey) }
        }
        #expect(throws: VaultError.tooManyAttempts(5)) { try vault.verifyCredentials(password: password, clientKey: clientKey) }

        // Touch ID (master key) unlock clears the counter.
        _ = try Vault.unlock(at: dir, masterKey: SymmetricKey(data: vault.masterKeyBytes()), stateDirectory: state)
        #expect(throttle.failures == 0)
        try vault.verifyCredentials(password: password, clientKey: clientKey)
    }

    @Test func unreadableCounterFileDoesNotBlock() throws {
        let state = temp("qn-throttle-state")
        defer { try? FileManager.default.removeItem(at: state) }
        let id = UUID()
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        try Data("nem json".utf8).write(to: state.appendingPathComponent("\(id.uuidString).attempts"))
        #expect(UnlockThrottle(directory: state, vaultID: id).remainingWait() == 0)
    }
}
