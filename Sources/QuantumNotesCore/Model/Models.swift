import Foundation

public struct AttachmentRef: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var fileName: String
    public var size: Int

    public init(id: UUID = UUID(), fileName: String, size: Int) {
        self.id = id
        self.fileName = fileName
        self.size = size
    }
}

public struct Note: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var body: String
    public var folderID: UUID?
    public var tags: [String]
    public var attachments: [AttachmentRef]
    public var createdAt: Date
    public var modifiedAt: Date
    /// Saved states of this note, oldest first. Maintained by `Vault.save`.
    public var revisions: [NoteRevision]
    /// Position in the manual order (smaller is higher). nil until the user first arranges notes.
    public var manualOrder: Double?
    /// Set while the note is in the trash; nil for live notes.
    public var deletedAt: Date?

    public var isTrashed: Bool { deletedAt != nil }

    private enum CodingKeys: String, CodingKey {
        case id, title, body, folderID, tags, attachments, createdAt, modifiedAt, revisions, manualOrder, deletedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        body = try c.decode(String.self, forKey: .body)
        folderID = try c.decodeIfPresent(UUID.self, forKey: .folderID)
        tags = try c.decode([String].self, forKey: .tags)
        attachments = try c.decode([AttachmentRef].self, forKey: .attachments)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        modifiedAt = try c.decode(Date.self, forKey: .modifiedAt)
        revisions = try c.decodeIfPresent([NoteRevision].self, forKey: .revisions) ?? []
        manualOrder = try c.decodeIfPresent(Double.self, forKey: .manualOrder)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
    }

    public init(
        id: UUID = UUID(),
        title: String = "",
        body: String = "",
        folderID: UUID? = nil,
        tags: [String] = [],
        attachments: [AttachmentRef] = [],
        createdAt: Date = Date(),
        modifiedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.folderID = folderID
        self.tags = tags
        self.attachments = attachments
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.revisions = []
    }

    public var displayTitle: String { title.isEmpty ? L10n.tr("Névtelen jegyzet") : title }
}

public struct Folder: Codable, Hashable, Identifiable, Sendable {
    public static let maxLevel = 5

    public var id: UUID
    public var name: String
    public var parentID: UUID?
    public var modifiedAt: Date
    /// SF Symbol name chosen by the user; nil means the default folder icon.
    public var icon: String?
    /// 0 (none) to `maxLevel`. Higher levels are listed first among sibling folders.
    public var level: Int
    /// Name of a palette color (see `FolderColor`); nil means the default tint.
    public var color: String?
    /// Set while the folder is in the trash together with its notes.
    public var deletedAt: Date?
    /// Marks a folder with a special purpose (`templatesRole`, `dailyRole`) so it survives renaming.
    public var role: String?

    public static let templatesRole = "templates"
    public static let dailyRole = "daily"

    public var isTrashed: Bool { deletedAt != nil }

    private enum CodingKeys: String, CodingKey {
        case id, name, parentID, modifiedAt, icon, level, color, deletedAt, role
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        parentID = try c.decodeIfPresent(UUID.self, forKey: .parentID)
        modifiedAt = try c.decode(Date.self, forKey: .modifiedAt)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        level = min(max(try c.decodeIfPresent(Int.self, forKey: .level) ?? 0, 0), Self.maxLevel)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        role = try c.decodeIfPresent(String.self, forKey: .role)
    }

    public init(
        id: UUID = UUID(), name: String, parentID: UUID? = nil, modifiedAt: Date = Date(),
        icon: String? = nil, level: Int = 0, color: String? = nil, role: String? = nil
    ) {
        self.role = role
        self.id = id
        self.name = name
        self.parentID = parentID
        self.modifiedAt = modifiedAt
        self.icon = icon
        self.level = min(max(level, 0), Self.maxLevel)
        self.color = color
    }
}

public enum FolderColor {
    public static let names = ["red", "orange", "yellow", "green", "mint", "teal", "blue", "indigo", "purple", "pink", "brown", "gray"]
}

public enum Tag {
    /// Lowercase, no leading `#`, spaces replaced by dashes. Empty result means invalid.
    public static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
    }
}

public enum PasswordPolicy {
    public static let minimumLength = 12

    public static func validate(_ password: String) throws {
        guard password.count >= minimumLength else {
            throw VaultError.weakPassword(L10n.tr("A jelszó legalább %lld karakter legyen.", minimumLength))
        }
        let classes = [
            password.contains { $0.isLowercase },
            password.contains { $0.isUppercase },
            password.contains { $0.isNumber },
            password.contains { !$0.isLetter && !$0.isNumber },
        ].filter { $0 }.count
        guard classes >= 2 else {
            throw VaultError.weakPassword(L10n.tr("Használj legalább két fajta karaktert (kis/nagybetű, szám, szimbólum)."))
        }
    }
}
