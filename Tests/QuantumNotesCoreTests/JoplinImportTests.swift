import Foundation
import Testing
@testable import QuantumNotesCore

private let password = "correct horse 7 battery"

private func temp(_ prefix: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

private func hexID() -> String { UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() }

/// Serializes an item the way Joplin's RAW export does.
private func raw(title: String?, body: String? = nil, _ properties: [(String, String)]) -> String {
    var parts: [String] = []
    if let title { parts.append(title) }
    if let body { parts.append(body) }
    parts.append(properties.map { "\($0.0): \($0.1)" }.joined(separator: "\n"))
    return parts.joined(separator: "\n\n")
}

/// A small export: notebook "Munka" with sub-notebook "Projekt", two notes, a tag, an image
/// resource, a note link, a to-do, an encrypted item and a note in the trash.
private struct Sample {
    let work = hexID(), project = hexID(), plan = hexID(), report = hexID(), tag = hexID(), image = hexID()
    let encrypted = hexID(), trashed = hexID()

    func write(to directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory.appendingPathComponent("resources"), withIntermediateDirectories: true)
        func item(_ id: String, _ text: String) throws {
            try text.write(to: directory.appendingPathComponent("\(id).md"), atomically: true, encoding: .utf8)
        }
        try item(work, raw(title: "Munka", [("id", work), ("parent_id", ""), ("type_", "2")]))
        try item(project, raw(title: "Projekt", [("id", project), ("parent_id", work), ("type_", "2")]))
        try item(plan, raw(title: "Terv", body: "Első sor\n\n![ábra](:/\(image))\n\nLásd: [a jelentés](:/\(report))", [
            ("id", plan), ("parent_id", project), ("is_todo", "1"),
            ("created_time", "2024-03-01T10:00:00.000Z"), ("updated_time", "2024-03-02T11:30:00.000Z"),
            ("user_created_time", "2024-03-01T10:00:00.000Z"), ("user_updated_time", "2024-03-02T11:30:00.000Z"),
            ("encryption_applied", "0"), ("type_", "1"),
        ]))
        try item(report, raw(title: "Jelentés", body: "Kép: <img src=\":/\(image)\" width=\"200\"/>", [
            ("id", report), ("parent_id", "nincs-ilyen-mappa"), ("type_", "1"),
        ]))
        try item(tag, raw(title: "Fontos Dolog", [("id", tag), ("type_", "5")]))
        try item(hexID(), raw(title: nil, [("id", hexID()), ("note_id", plan), ("tag_id", tag), ("type_", "6")]))
        try item(image, raw(title: "abra.png", [("id", image), ("mime", "image/png"), ("filename", ""), ("file_extension", "png"), ("type_", "4")]))
        try Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]).write(to: directory.appendingPathComponent("resources/\(image).png"))
        try item(encrypted, raw(title: "", [("id", encrypted), ("encryption_applied", "1"), ("type_", "1")]))
        try item(trashed, raw(title: "Kuka", body: "x", [("id", trashed), ("deleted_time", "1700000000000"), ("type_", "1")]))
    }
}

@Suite struct JoplinImportTests {
    private func checkImported(_ vault: Vault, _ summary: JoplinImportSummary) throws {
        #expect(summary.notes == 2)
        #expect(summary.folders == 2)
        #expect(summary.skippedEncrypted == 1)
        #expect(summary.skippedDeletedOrConflict == 1)
        #expect(summary.skippedAttachments == 0)

        let root = try #require(summary.rootFolderID)
        #expect(vault.folders[root]?.name == "Joplin")
        let work = try #require(vault.folders.values.first { $0.name == "Munka" })
        let project = try #require(vault.folders.values.first { $0.name == "Projekt" })
        #expect(work.parentID == root)
        #expect(project.parentID == work.id)

        let plan = try #require(vault.notes.values.first { $0.title == "Terv" })
        #expect(plan.folderID == project.id)
        #expect(plan.tags.sorted() == ["fontos-dolog", "todo"])
        #expect(plan.body.contains("![ábra](attachment:\(plan.attachments[0].id.uuidString))"))
        #expect(plan.body.contains("[[Jelentés|a jelentés]]"))
        #expect(plan.attachments.map(\.fileName) == ["abra.png"])
        #expect(try vault.attachmentData(plan.attachments[0]) == Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]))
        #expect(plan.createdAt == ISO8601DateFormatter().date(from: "2024-03-01T10:00:00Z"))
        #expect(plan.modifiedAt == ISO8601DateFormatter().date(from: "2024-03-02T11:30:00Z"))

        let report = try #require(vault.notes.values.first { $0.title == "Jelentés" })
        #expect(report.folderID == root, "unknown parent falls back to the import folder")
        #expect(report.body == "Kép: ![abra](attachment:\(report.attachments[0].id.uuidString))")
        #expect(report.attachments.count == 1, "each note owns its own copy")
    }

    @Test func importsRawExportFolder() throws {
        let export = temp("joplin-raw"), dir = temp("qn-jop")
        defer { for url in [export, dir] { try? FileManager.default.removeItem(at: url) } }
        try Sample().write(to: export)
        let (vault, clientKey) = try Vault.create(at: dir, password: password, kdf: .testing)

        let summary = try JoplinImporter.run(from: export, into: vault, rootFolderName: "Joplin")
        try checkImported(vault, summary)
        try checkImported(try Vault.unlock(at: dir, password: password, clientKey: clientKey), summary)
        #expect(vault.integrityIssues.isEmpty)
    }

    @Test func importsJexArchiveMadeWithTar() throws {
        let export = temp("joplin-raw"), archive = temp("joplin").appendingPathExtension("jex"), dir = temp("qn-jop")
        defer { for url in [export, archive, dir] { try? FileManager.default.removeItem(at: url) } }
        try Sample().write(to: export)
        for format in ["ustar", "pax"] {
            try? FileManager.default.removeItem(at: archive)
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["--format", format, "-cf", archive.path, "-C", export.path, "."]
            try tar.run()
            tar.waitUntilExit()
            #expect(tar.terminationStatus == 0)

            try? FileManager.default.removeItem(at: dir)
            let (vault, _) = try Vault.create(at: dir, password: password, kdf: .testing)
            try checkImported(vault, try JoplinImporter.run(from: archive, into: vault, rootFolderName: "Joplin"))
        }
    }

    @Test func notAJoplinExportChangesNothing() throws {
        let junk = temp("junk"), dir = temp("qn-jop"), empty = temp("empty")
        defer { for url in [junk, dir, empty] { try? FileManager.default.removeItem(at: url) } }
        try Data(repeating: 7, count: 2048).write(to: junk)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let (vault, _) = try Vault.create(at: dir, password: password, kdf: .testing)
        #expect(throws: VaultError.self) { try JoplinImporter.run(from: junk, into: vault, rootFolderName: "Joplin") }
        #expect(throws: VaultError.self) { try JoplinImporter.run(from: empty, into: vault, rootFolderName: "Joplin") }
        #expect(vault.folders.isEmpty && vault.notes.isEmpty)
    }

    @Test func truncatedArchiveIsRejected() throws {
        let export = temp("joplin-raw"), archive = temp("joplin").appendingPathExtension("jex")
        defer { for url in [export, archive] { try? FileManager.default.removeItem(at: url) } }
        try Sample().write(to: export)
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["--format", "ustar", "-cf", archive.path, "-C", export.path, "."]
        try tar.run()
        tar.waitUntilExit()
        let bytes = try Data(contentsOf: archive)
        try bytes.prefix(512 + 100).write(to: archive)
        #expect(throws: VaultError.self) { try JoplinExport.load(from: archive) }
    }

    @Test func symlinkedFilesInRawFolderAreIgnored() throws {
        let export = temp("joplin-raw"), outside = temp("secret")
        defer { for url in [export, outside] { try? FileManager.default.removeItem(at: url) } }
        let sample = Sample()
        try sample.write(to: export)
        try Data("titok".utf8).write(to: outside)
        let link = export.appendingPathComponent("resources/\(sample.image).png")
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let loaded = try JoplinExport.load(from: export)
        #expect(loaded.resourceData[sample.image] == nil)
    }

    @Test func parsesItemsLikeJoplin() {
        let item = JoplinItem.parse("Cím\n\nelső\n\nmásodik: nem tulajdonság\n\nid: abc\ntype_: 1\nbody_extra: a\\nb\n")
        #expect(item.title == "Cím")
        #expect(item.body == "első\n\nmásodik: nem tulajdonság")
        #expect(item.properties["id"] == "abc")
        #expect(item.properties["body_extra"] == "a\nb")
        #expect(item.kind == .note)
        let propertiesOnly = JoplinItem.parse("id: x\ntype_: 6")
        #expect(propertiesOnly.title.isEmpty && propertiesOnly.kind == .noteTag)
    }
}
