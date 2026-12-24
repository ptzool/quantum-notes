@testable import QuantumNotesCore

extension KDFParams {
    /// The smallest Argon2id settings the vault accepts, so the many vaults the tests create in
    /// parallel stay fast and light. Production code always uses `KDFParams.recommended()`.
    static var testing: KDFParams {
        KDFParams(
            algorithm: argon2id, iterations: 1, salt: KeySchedule.randomBytes(16),
            memoryKiB: argon2MemoryRange.lowerBound, parallelism: 1
        )
    }
}
