import Foundation

/// One serialized Joplin item: title, body and the trailing `key: value` properties.
struct JoplinItem {
    enum Kind: Int { case note = 1, folder = 2, resource = 4, tag = 5, noteTag = 6 }

    let title: String
    let body: String
    let properties: [String: String]

    var id: String { properties["id"] ?? "" }
    var kind: Kind? { properties["type_"].flatMap(Int.init).flatMap(Kind.init(rawValue:)) }
    var parentID: String { properties["parent_id"] ?? "" }
    var isEncrypted: Bool { properties["encryption_applied"] == "1" }
    var isDeleted: Bool { (properties["deleted_time"].flatMap(Int.init) ?? 0) > 0 }
    var isConflict: Bool { properties["is_conflict"] == "1" }

    func date(_ key: String) -> Date? {
        guard let text = properties[key], !text.isEmpty else { return nil }
        return JoplinItem.isoFractional.date(from: text) ?? JoplinItem.iso.date(from: text)
    }

    nonisolated(unsafe) private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated(unsafe) private static let iso = ISO8601DateFormatter()

    /// Joplin's RAW format: properties are the trailing lines up to the last blank line;
    /// before them come the title, a blank line and the body.
    static func parse(_ text: String) -> JoplinItem {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        while lines.last == "" { lines.removeLast() }
        var properties: [String: String] = [:]
        while let line = lines.last, !line.isEmpty {
            lines.removeLast()
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            properties[key] = value.replacingOccurrences(of: "\\n", with: "\n")
        }
        while lines.last == "" { lines.removeLast() }
        let title = lines.first ?? ""
        let body = lines.count > 2 ? lines[2...].joined(separator: "\n") : ""
        return JoplinItem(title: title, body: body, properties: properties)
    }
}

/// The parsed contents of a JEX archive or a RAW export folder.
struct JoplinExport {
    var items: [JoplinItem] = []
    /// Resource id -> file contents, loaded lazily for folders.
    var resourceData: [String: () throws -> Data] = [:]

    private static let itemName = try! NSRegularExpression(pattern: #"^([0-9a-f]{32})\.md$"#)
    private static let resourceName = try! NSRegularExpression(pattern: #"^resources/([0-9a-f]{32})(\.[^/]*)?$"#)
    static let maxItemSize = 64 * 1024 * 1024

    static func load(from url: URL) throws -> JoplinExport {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { throw VaultError.notFound }
        let export = isDirectory.boolValue ? try loadDirectory(url) : try loadArchive(url)
        guard export.items.contains(where: { $0.kind != nil }) else { throw VaultError.invalidImport("nem Joplin export") }
        return export
    }

    private static func loadArchive(_ url: URL) throws -> JoplinExport {
        var export = JoplinExport()
        for entry in try TarReader.entries(Data(contentsOf: url, options: .mappedIfSafe)) {
            let name = entry.name.hasPrefix("./") ? String(entry.name.dropFirst(2)) : entry.name
            if match(itemName, name) != nil, entry.data.count <= maxItemSize {
                export.items.append(JoplinItem.parse(String(decoding: entry.data, as: UTF8.self)))
            } else if let id = match(resourceName, name) {
                let data = entry.data
                export.resourceData[id] = { data }
            }
        }
        return export
    }

    /// Reads only regular files directly in the folder and in `resources/`; symlinks are skipped.
    private static func loadDirectory(_ root: URL) throws -> JoplinExport {
        var export = JoplinExport()
        for (url, name) in regularFiles(in: root, prefix: "") where match(itemName, name) != nil {
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxItemSize else { continue }
            export.items.append(JoplinItem.parse(String(decoding: try Data(contentsOf: url), as: UTF8.self)))
        }
        for (url, name) in regularFiles(in: root.appendingPathComponent("resources"), prefix: "resources/") {
            if let id = match(resourceName, name) { export.resourceData[id] = { try Data(contentsOf: url) } }
        }
        return export
    }

    private static func regularFiles(in directory: URL, prefix: String) -> [(URL, String)] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return urls.compactMap { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true, values?.isSymbolicLink != true else { return nil }
            return (url, prefix + url.lastPathComponent)
        }
    }

    private static func match(_ expression: NSRegularExpression, _ name: String) -> String? {
        guard let result = expression.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              let range = Range(result.range(at: 1), in: name) else { return nil }
        return String(name[range])
    }
}
