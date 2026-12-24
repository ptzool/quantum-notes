import Foundation

/// Images shown inside a note: `![alt](attachment:<attachment-id>)`.
///
/// The image itself is one of the note's encrypted attachments; the reference only names it.
/// Viewers decrypt it in memory, so no plaintext copy is written to disk.
public enum InlineImages {
    public static let scheme = "attachment"
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp"]

    public struct Reference: Equatable, Sendable {
        /// Range of the whole `![...](...)` in UTF-16 units (NSString / NSTextView compatible).
        public let range: NSRange
        public let alt: String
        public let attachmentID: UUID
    }

    private static let pattern = try! NSRegularExpression(
        pattern: #"!\[([^\]\n]*)\]\(attachment:([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12})\)"#
    )

    public static func markdown(for ref: AttachmentRef, alt: String? = nil) -> String {
        let label = (alt ?? (ref.fileName as NSString).deletingPathExtension)
            .replacingOccurrences(of: "]", with: ")").replacingOccurrences(of: "[", with: "(")
            .replacingOccurrences(of: "\n", with: " ")
        return "![\(label)](\(scheme):\(ref.id.uuidString))"
    }

    public static func parse(_ text: String) -> [Reference] {
        pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let altRange = Range(match.range(at: 1), in: text), let idRange = Range(match.range(at: 2), in: text),
                  let id = UUID(uuidString: String(text[idRange])) else { return nil }
            return Reference(range: match.range, alt: String(text[altRange]), attachmentID: id)
        }
    }

    public static func isImage(fileName: String) -> Bool {
        imageExtensions.contains((fileName as NSString).pathExtension.lowercased())
    }

    /// Splits a line into text and image parts, in order. Empty text parts are dropped.
    public enum Segment: Equatable, Sendable {
        case text(String)
        case image(alt: String, attachmentID: UUID)
    }

    public static func segments(of line: String) -> [Segment] {
        let references = parse(line)
        guard !references.isEmpty else { return [.text(line)] }
        let nsLine = line as NSString
        var result: [Segment] = []
        var cursor = 0
        for reference in references {
            let before = nsLine.substring(with: NSRange(location: cursor, length: reference.range.location - cursor))
            if !before.trimmingCharacters(in: .whitespaces).isEmpty { result.append(.text(before)) }
            result.append(.image(alt: reference.alt, attachmentID: reference.attachmentID))
            cursor = NSMaxRange(reference.range)
        }
        let after = nsLine.substring(from: cursor)
        if !after.trimmingCharacters(in: .whitespaces).isEmpty { result.append(.text(after)) }
        return result
    }
}
