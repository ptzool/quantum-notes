import Foundation

public struct JoplinImportSummary: Equatable, Sendable {
    public var rootFolderID: UUID?
    public var notes = 0
    public var folders = 0
    public var attachments = 0
    /// Items Joplin had end-to-end encrypted (not decrypted in the export).
    public var skippedEncrypted = 0
    /// Notes in Joplin's trash or marked as conflicts.
    public var skippedDeletedOrConflict = 0
    /// Attachment links whose file was missing, unreadable or over the size limit.
    public var skippedAttachments = 0
}

/// Imports a Joplin JEX archive or RAW export folder into a new top-level folder.
///
/// Notebooks become folders (nesting kept), tags and to-do state become tags, attachments are
/// encrypted into the vault, and Joplin links (`[label](:/id)`) become `[[Title|label]]` links
/// or an attachment marker. Everything is parsed before the first write, so a malformed export
/// changes nothing.
public enum JoplinImporter {
    public static let todoTag = "todo"

    @discardableResult
    public static func run(from url: URL, into vault: Vault, rootFolderName: String) throws -> JoplinImportSummary {
        let export = try JoplinExport.load(from: url)
        var plan = Plan(export: export)
        return try plan.apply(to: vault, rootFolderName: rootFolderName)
    }

    struct Plan {
        let items: [JoplinItem]
        let resources: [String: JoplinItem]
        let resourceData: [String: () throws -> Data]
        let notesByID: [String: JoplinItem]
        let tagsByNote: [String: [String]]
        var summary = JoplinImportSummary()

        init(export: JoplinExport) {
            let usable = export.items.filter { !$0.isEncrypted }
            summary.skippedEncrypted = export.items.count - usable.count
            items = usable
            resources = Dictionary(usable.filter { $0.kind == .resource }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            resourceData = export.resourceData
            let notes = usable.filter { $0.kind == .note }
            notesByID = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let tagNames = Dictionary(
                usable.filter { $0.kind == .tag }.map { ($0.id, Tag.normalize($0.title)) }, uniquingKeysWith: { a, _ in a }
            )
            var tags: [String: [String]] = [:]
            for link in usable where link.kind == .noteTag {
                guard let note = link.properties["note_id"], let name = link.properties["tag_id"].flatMap({ tagNames[$0] }),
                      !name.isEmpty else { continue }
                if tags[note]?.contains(name) != true { tags[note, default: []].append(name) }
            }
            tagsByNote = tags
        }

        mutating func apply(to vault: Vault, rootFolderName: String) throws -> JoplinImportSummary {
            let root = Folder(name: rootFolderName)
            try vault.save(root)
            summary.rootFolderID = root.id
            let folderMap = try importFolders(into: vault, root: root.id)
            for item in items where item.kind == .note {
                if item.isDeleted || item.isConflict {
                    summary.skippedDeletedOrConflict += 1
                    continue
                }
                try importNote(item, folderID: folderMap[item.parentID] ?? root.id, into: vault)
            }
            return summary
        }

        /// Saves notebooks parents first. Missing parents and cycles fall back to the import root.
        private mutating func importFolders(into vault: Vault, root: UUID) throws -> [String: UUID] {
            let notebooks = items.filter { $0.kind == .folder && !$0.isDeleted }
            let byID = Dictionary(notebooks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            func depth(_ item: JoplinItem) -> Int? {
                var seen: Set<String> = [item.id]
                var current = item
                var level = 0
                while let parent = byID[current.parentID] {
                    guard seen.insert(parent.id).inserted else { return nil }
                    current = parent
                    level += 1
                }
                return level
            }
            var map: [String: UUID] = [:]
            let ordered = notebooks.map { ($0, depth($0)) }.sorted { ($0.1 ?? 0) < ($1.1 ?? 0) }
            for (item, level) in ordered {
                let parent = level == nil ? root : (map[item.parentID] ?? root)
                let folder = Folder(name: item.title.isEmpty ? "Joplin" : item.title, parentID: parent,
                                    modifiedAt: item.date("updated_time") ?? Date())
                try vault.save(folder)
                map[item.id] = folder.id
                summary.folders += 1
            }
            return map
        }

        private mutating func importNote(_ item: JoplinItem, folderID: UUID, into vault: Vault) throws {
            var attachments: [String: AttachmentRef] = [:]
            let body = rewriteLinks(item.body) { resourceID in
                if let existing = attachments[resourceID] { return existing }
                guard let ref = addAttachment(resourceID, to: vault) else { return nil }
                attachments[resourceID] = ref
                return ref
            }
            var tags = tagsByNote[item.id] ?? []
            if item.properties["is_todo"] == "1", !tags.contains(JoplinImporter.todoTag) { tags.append(JoplinImporter.todoTag) }
            let created = item.date("user_created_time") ?? item.date("created_time") ?? Date()
            let note = Note(
                title: item.title, body: body, folderID: folderID, tags: tags,
                attachments: attachments.values.sorted { $0.fileName < $1.fileName },
                createdAt: created, modifiedAt: item.date("user_updated_time") ?? item.date("updated_time") ?? created
            )
            try vault.save(note)
            summary.notes += 1
            summary.attachments += attachments.count
        }

        private mutating func addAttachment(_ resourceID: String, to vault: Vault) -> AttachmentRef? {
            guard let load = resourceData[resourceID], let data = try? load(), data.count <= Vault.maxAttachmentSize,
                  let ref = try? vault.addAttachment(data: data, fileName: fileName(for: resourceID))
            else {
                summary.skippedAttachments += 1
                return nil
            }
            return ref
        }

        func fileName(for resourceID: String) -> String {
            let item = resources[resourceID]
            let ext = item?.properties["file_extension"] ?? ""
            for candidate in [item?.properties["filename"], item?.title] {
                if let name = candidate, !name.isEmpty { return name }
            }
            return ext.isEmpty ? resourceID : "\(resourceID).\(ext)"
        }

        private static let markdownLink = try! NSRegularExpression(pattern: #"(!?)\[([^\]\n]*)\]\(:/([0-9a-f]{32})(?:#[^)\s]*)?\)"#)
        private static let imageTag = try! NSRegularExpression(pattern: #"<img\b[^>]*\bsrc=["']:/([0-9a-f]{32})["'][^>]*>"#)

        /// Images become inline images, other files an attachment marker.
        private func marker(for ref: AttachmentRef, alt: String?) -> String {
            guard InlineImages.isImage(fileName: ref.fileName) else { return "📎 \(ref.fileName)" }
            return InlineImages.markdown(for: ref, alt: alt.flatMap { $0.isEmpty ? nil : $0 })
        }

        /// Replaces Joplin links. Unknown targets are left as they are.
        func rewriteLinks(_ body: String, attach: (String) -> AttachmentRef?) -> String {
            var text = body
            for match in Self.markdownLink.matches(in: body, range: NSRange(body.startIndex..., in: body)).reversed() {
                guard let whole = Range(match.range, in: text), let labelRange = Range(match.range(at: 2), in: text),
                      let idRange = Range(match.range(at: 3), in: text) else { continue }
                let label = String(text[labelRange]), id = String(text[idRange])
                if let target = notesByID[id] {
                    let title = target.title.replacingOccurrences(of: "|", with: "/")
                    text.replaceSubrange(whole, with: label.isEmpty || label == target.title ? "[[\(title)]]" : "[[\(title)|\(label)]]")
                } else if resources[id] != nil || resourceData[id] != nil, let ref = attach(id) {
                    text.replaceSubrange(whole, with: marker(for: ref, alt: label))
                }
            }
            for match in Self.imageTag.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
                guard let whole = Range(match.range, in: text), let idRange = Range(match.range(at: 1), in: text),
                      let ref = attach(String(text[idRange])) else { continue }
                text.replaceSubrange(whole, with: marker(for: ref, alt: nil))
            }
            return text
        }
    }
}
