import Foundation

/// FileVault status of the startup disk.
///
/// The vault files are encrypted either way. FileVault matters for what the system writes to
/// disk on its own while the vault is open: swap, the sleep image, temporary files and crash
/// reports can contain decrypted note text.
///
/// `URLResourceValues.volumeIsEncrypted` reports `false` on Apple silicon even with FileVault
/// on, so this asks `fdesetup isactive` (read-only, no admin rights needed).
public enum DiskEncryption {
    public enum Status: Equatable, Sendable {
        case on, off, unknown
    }

    public static func fileVaultStatus(timeout: TimeInterval = 5) -> Status {
        #if os(macOS)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/fdesetup")
        process.arguments = ["isactive"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return .unknown
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        guard !process.isRunning else {
            process.terminate()
            return .unknown
        }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return parse(text, exitCode: process.terminationStatus)
        #else
        return .unknown
        #endif
    }

    /// `fdesetup isactive` prints "true" and exits 0 when FileVault is on, "false" / 1 when off.
    static func parse(_ output: String, exitCode: Int32) -> Status {
        switch output.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true" where exitCode == 0: .on
        case "false": .off
        default: .unknown
        }
    }
}
