import Testing
@testable import QuantumNotesCore

@Suite struct DiskEncryptionTests {
    @Test func parsesFdesetupOutput() {
        #expect(DiskEncryption.parse("true\n", exitCode: 0) == .on)
        #expect(DiskEncryption.parse("false\n", exitCode: 1) == .off)
        #expect(DiskEncryption.parse("", exitCode: 1) == .unknown)
        #expect(DiskEncryption.parse("true", exitCode: 1) == .unknown, "inconsistent answers are not trusted")
        #expect(DiskEncryption.parse("Error: something", exitCode: 2) == .unknown)
    }

    @Test func liveCheckReturnsAnAnswer() {
        // CI runners and developer Macs differ; only check that the call completes.
        let status = DiskEncryption.fileVaultStatus()
        #expect([.on, .off, .unknown].contains(status))
    }
}
