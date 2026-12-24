import CryptoKit
import Foundation
import QuantumNotesCore

// qn: command line access to a Quantum Notes vault.
// Secrets are read from the terminal without echo, never from arguments or the environment.

let usage = L10n.tr("""
Használat: qn [--vault <mappa>] <parancs> [argumentumok]

Parancsok:
  list                      jegyzetek listája (azonosító, dátum, mappa, cím)
  show <id>                 egy jegyzet kiírása (az azonosító egyedi előtagja elég)
  search <kifejezés> [--tag <címke>]
  tags                      címkék és darabszámuk
  folders                   mappák
  attachment <id> <melléklet-sorszám> <kimeneti-fájl>
  export <mappa> [--yes]    minden jegyzet és melléklet TITKOSÍTATLAN kiírása

A széf helye: --vault, a QN_VAULT környezeti változó, vagy
~/Library/Application Support/QuantumNotes/Vault.
A jelszót a terminálon kéri. A kliens kulcsot a Kulcstárból olvassa, ennek hiányában
a helyreállítási kulcsot kéri (--recovery-key kapcsoló kikényszeríti).
""")

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func printError(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

/// Reads a line without echo. Unlike `getpass`, this does not cut the input at 128 characters,
/// and the buffer is wiped after use.
func prompt(_ label: String) throws -> String {
    var buffer = [CChar](repeating: 0, count: 1024)
    defer { buffer.withUnsafeMutableBytes { _ = memset_s($0.baseAddress, $0.count, 0, $0.count) } }
    guard readpassphrase(label, &buffer, buffer.count, RPP_ECHO_OFF) != nil else {
        throw CLIError(L10n.tr("Nem sikerült beolvasni a terminálról."))
    }
    return String(cString: buffer)
}

func loadClientKey(header: VaultHeader, forceRecoveryKey: Bool) async throws -> SymmetricKey {
    if !forceRecoveryKey,
       let data = try? await KeychainSecretStore().load(account: SecretAccount.clientKey(header.vaultID), biometric: false, prompt: "") {
        return SymmetricKey(data: data)
    }
    var lines = [try prompt(L10n.tr("Helyreállítási kulcs (vagy az első rész): "))]
    while (try? RecoveryKey.decodeAny(lines.joined(separator: "\n"))) == nil {
        let next = try prompt(L10n.tr("Következő rész (üres sor: vége): "))
        if next.isEmpty { break }
        lines.append(next)
    }
    return try RecoveryKey.decodeAny(lines.joined(separator: "\n"))
}

func openVault(path: URL, forceRecoveryKey: Bool) async throws -> Vault {
    guard Vault.exists(at: path) else { throw CLIError(L10n.tr("Nincs széf itt: %@", path.path)) }
    let header = try Vault.readHeader(at: path)
    let clientKey = try await loadClientKey(header: header, forceRecoveryKey: forceRecoveryKey)
    let password = try prompt(L10n.tr("Jelszó: "))
    return try Vault.unlock(at: path, password: password, clientKey: clientKey, stateDirectory: Vault.defaultStateDirectory)
}

func resolveNote(_ prefix: String, in vault: Vault) throws -> Note {
    let matches = liveNotes(vault).filter { $0.id.uuidString.lowercased().hasPrefix(prefix.lowercased()) }
    guard let first = matches.first else { throw CLIError(L10n.tr("Nincs ilyen jegyzet: %@", prefix)) }
    guard matches.count == 1 else { throw CLIError(L10n.tr("Az azonosító nem egyértelmű (%lld találat).", matches.count)) }
    return first
}

func folderPath(_ id: UUID?, in vault: Vault) -> String {
    var parts: [String] = []
    var current = id
    var guardCount = 0
    while let folderID = current, let folder = vault.folders[folderID], guardCount < 64 {
        parts.insert(folder.name, at: 0)
        current = folder.parentID
        guardCount += 1
    }
    return parts.joined(separator: "/")
}

let dateFormat = Date.ISO8601FormatStyle()

func shortID(_ note: Note) -> String { String(note.id.uuidString.prefix(8)).lowercased() }

/// Notes that are not in the trash; `qn` never shows trashed notes.
func liveNotes(_ vault: Vault) -> [Note] { vault.notes.values.filter { !$0.isTrashed } }

func commandList(_ vault: Vault) {
    for note in liveNotes(vault).sorted(by: { $0.modifiedAt > $1.modifiedAt }) {
        let folder = folderPath(note.folderID, in: vault)
        let tags = note.tags.map { "#\($0)" }.joined(separator: " ")
        print([shortID(note), note.modifiedAt.formatted(dateFormat), folder.isEmpty ? "-" : folder, note.displayTitle, tags].joined(separator: "\t"))
    }
}

func commandShow(_ vault: Vault, _ prefix: String) throws {
    let note = try resolveNote(prefix, in: vault)
    print("# \(note.displayTitle)")
    print("id: \(note.id.uuidString)")
    print(L10n.tr("mappa: %@", folderPath(note.folderID, in: vault)))
    print(L10n.tr("címkék: %@", note.tags.joined(separator: ", ")))
    print(L10n.tr("módosítva: %@", note.modifiedAt.formatted(dateFormat)))
    for (index, attachment) in note.attachments.enumerated() {
        print(L10n.tr("melléklet %lld: %@ (%lld bájt)", index + 1, attachment.fileName, attachment.size))
    }
    print("\n\(note.body)")
}

func commandSearch(_ vault: Vault, _ args: [String]) throws {
    var terms: [String] = []
    var tag: String?
    var iterator = args.makeIterator()
    while let arg = iterator.next() {
        if arg == "--tag" { tag = iterator.next().map(Tag.normalize) } else { terms.append(arg) }
    }
    let index = SearchIndex(notes: liveNotes(vault))
    for id in index.search(query: terms.joined(separator: " "), tag: tag) {
        if let note = vault.notes[id] { print("\(shortID(note))\t\(note.displayTitle)") }
    }
}

func commandTags(_ vault: Vault) {
    let counts = Dictionary(grouping: liveNotes(vault).flatMap(\.tags), by: { $0 }).mapValues(\.count)
    for (tag, count) in counts.sorted(by: { $0.key < $1.key }) { print("\(tag)\t\(count)") }
}

func commandFolders(_ vault: Vault) {
    for path in vault.folders.values.filter({ !$0.isTrashed }).map({ folderPath($0.id, in: vault) }).sorted() { print(path) }
}

func commandAttachment(_ vault: Vault, _ args: [String]) throws {
    guard args.count == 3, let number = Int(args[1]) else { throw CLIError(L10n.tr("Használat: qn attachment <id> <sorszám> <kimeneti-fájl>")) }
    let note = try resolveNote(args[0], in: vault)
    guard note.attachments.indices.contains(number - 1) else { throw CLIError(L10n.tr("Nincs ilyen sorszámú melléklet.")) }
    let data = try vault.attachmentData(note.attachments[number - 1])
    try write(data, to: URL(fileURLWithPath: args[2]))
    printError(L10n.tr("Kiírva: %@ (titkosítatlan)", args[2]))
}

func safeName(_ text: String) -> String {
    let cleaned = text.map { "/:\\\0".contains($0) || $0.isNewline ? "_" : $0 }
    let name = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
    return String(name.prefix(80))
}

func write(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700]
    )
    guard !FileManager.default.fileExists(atPath: url.path) else { throw CLIError(L10n.tr("A fájl már létezik: %@", url.path)) }
    guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
        throw CLIError(L10n.tr("Nem írható: %@", url.path))
    }
}

func exportNote(_ note: Note, vault: Vault, to root: URL) throws {
    let folder = folderPath(note.folderID, in: vault).split(separator: "/").map { safeName(String($0)) }
    let directory = folder.reduce(root) { $0.appendingPathComponent($1) }
    let base = "\(safeName(note.displayTitle))-\(shortID(note))"
    var header = "---\nid: \(note.id.uuidString)\ntitle: \(note.title.debugDescription)\n"
    header += "tags: [\(note.tags.joined(separator: ", "))]\ncreated: \(note.createdAt.formatted(dateFormat))\n"
    header += "modified: \(note.modifiedAt.formatted(dateFormat))\n---\n\n"
    try write(Data((header + exportBody(note, attachmentsFolder: "\(base).attachments") + "\n").utf8),
              to: directory.appendingPathComponent("\(base).md"))
    for attachment in note.attachments {
        let target = directory.appendingPathComponent("\(base).attachments").appendingPathComponent(safeName(attachment.fileName))
        try write(try vault.attachmentData(attachment), to: target)
    }
}

/// Points inline images (`attachment:<id>`) at the exported attachment files.
func exportBody(_ note: Note, attachmentsFolder: String) -> String {
    var body = note.body as NSString
    for reference in InlineImages.parse(note.body).reversed() {
        guard let ref = note.attachments.first(where: { $0.id == reference.attachmentID }) else { continue }
        let path = "\(attachmentsFolder)/\(safeName(ref.fileName))"
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        body = body.replacingCharacters(in: reference.range, with: "![\(reference.alt)](\(encoded))") as NSString
    }
    return body as String
}

func commandExport(_ vault: Vault, _ args: [String]) throws {
    guard let path = args.first(where: { !$0.hasPrefix("--") }) else { throw CLIError(L10n.tr("Használat: qn export <mappa> [--yes]")) }
    let root = URL(fileURLWithPath: path)
    if let existing = try? FileManager.default.contentsOfDirectory(atPath: root.path), !existing.isEmpty {
        throw CLIError(L10n.tr("A célmappa nem üres: %@", root.path))
    }
    if !args.contains("--yes") {
        printError(L10n.tr("FIGYELEM: %lld jegyzet kerül titkosítatlanul a lemezre: %@", liveNotes(vault).count, root.path))
        guard (try prompt(L10n.tr("Folytatáshoz írd be: igen "))) == L10n.tr("igen") else { throw CLIError(L10n.tr("Megszakítva.")) }
    }
    for note in liveNotes(vault) { try exportNote(note, vault: vault, to: root) }
    printError(L10n.tr("%lld jegyzet exportálva: %@", liveNotes(vault).count, root.path))
}

func parseVaultPath(_ args: inout [String]) -> URL {
    if let index = args.firstIndex(of: "--vault"), args.indices.contains(index + 1) {
        let path = args[index + 1]
        args.removeSubrange(index...(index + 1))
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }
    if let path = ProcessInfo.processInfo.environment["QN_VAULT"] {
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("QuantumNotes/Vault")
}

func run() async throws {
    var args = Array(CommandLine.arguments.dropFirst())
    if args.first == "--version" || args.first == "version" {
        print("qn \(AppVersion.display)")
        return
    }
    let vaultPath = parseVaultPath(&args)
    let forceRecovery = args.contains("--recovery-key")
    args.removeAll { $0 == "--recovery-key" }
    guard let command = args.first, !["-h", "--help", "help"].contains(command) else {
        print(usage)
        return
    }
    let rest = Array(args.dropFirst())
    let known: Set = ["list", "show", "search", "tags", "folders", "attachment", "export"]
    guard known.contains(command) else { throw CLIError(L10n.tr("Ismeretlen parancs: %@", command) + "\n\n" + usage) }

    if DiskEncryption.fileVaultStatus() == .off {
        printError(L10n.tr("Figyelem: a FileVault ki van kapcsolva, a rendszer titkosítatlanul írhat memóriatartalmat a lemezre."))
    }
    let vault = try await openVault(path: vaultPath, forceRecoveryKey: forceRecovery)
    for issue in vault.integrityIssues { printError(L10n.tr("Integritás: %@", "\(issue)")) }
    if !vault.unreadableFiles.isEmpty { printError(L10n.tr("Figyelem: %lld fájl nem olvasható.", vault.unreadableFiles.count)) }
    switch command {
    case "list": commandList(vault)
    case "show":
        guard let id = rest.first else { throw CLIError(L10n.tr("Használat: qn show <id>")) }
        try commandShow(vault, id)
    case "search": try commandSearch(vault, rest)
    case "tags": commandTags(vault)
    case "folders": commandFolders(vault)
    case "attachment": try commandAttachment(vault, rest)
    default: try commandExport(vault, rest)
    }
}

do {
    try await run()
} catch let error as VaultError {
    printError(L10n.tr("Hiba: %@", error.localizedDescription))
    exit(1)
} catch {
    printError(L10n.tr("Hiba: %@", "\(error)"))
    exit(1)
}
