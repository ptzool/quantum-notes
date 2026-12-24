import Foundation

/// Timestamped backups into a chosen folder, with pruning of the oldest ones.
///
/// Backups are the same signed, encrypted archives as manual ones, so the folder can sit on
/// an external drive or a synced folder without exposing any plaintext.
public enum AutoBackup {
    static let prefix = "QuantumNotes-"
    static let fileExtension = "qnbackup"
    private static let namePattern = try! NSRegularExpression(pattern: #"^QuantumNotes-\d{8}-\d{6}(-\d+)?\.qnbackup$"#)

    public static func fileName(for date: Date, suffix: Int = 0) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return prefix + formatter.string(from: date) + (suffix > 0 ? "-\(suffix)" : "") + "." + fileExtension
    }

    /// Writes a new backup and removes the oldest automatic backups beyond `keep` (at least 1).
    @discardableResult
    public static func run(vault: Vault, to directory: URL, keep: Int, now: Date = Date()) throws -> URL {
        guard !isInside(directory, of: vault.directory) else {
            throw VaultError.invalidBackup("a mentési mappa nem lehet a széf mappájában")
        }
        try Vault.createDirectory(directory)
        var suffix = 0
        var target = directory.appendingPathComponent(fileName(for: now))
        while FileManager.default.fileExists(atPath: target.path) {
            suffix += 1
            target = directory.appendingPathComponent(fileName(for: now, suffix: suffix))
        }
        try BackupArchive.export(vault: vault, to: target)
        try prune(in: directory, keep: keep)
        return target
    }

    /// Automatic backups in `directory`, newest first. Other files are never touched.
    public static func backups(in directory: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { url in
            let name = url.lastPathComponent
            return namePattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
        }
        .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func prune(in directory: URL, keep: Int) throws {
        for url in backups(in: directory).dropFirst(max(keep, 1)) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public static func isInside(_ candidate: URL, of container: URL) -> Bool {
        let child = candidate.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let parent = container.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return child.count >= parent.count && Array(child.prefix(parent.count)) == parent
    }
}
