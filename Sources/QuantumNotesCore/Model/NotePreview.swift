import Foundation

/// Plain-text summary of a note body for lists: Markdown syntax removed, one line.
public enum NotePreview {
    private static func rule(_ pattern: String, _ template: String, _ options: NSRegularExpression.Options = []) -> (NSRegularExpression, String) {
        // The patterns are constants; a failure is a programming error.
        (try! NSRegularExpression(pattern: pattern, options: options), template)
    }

    private static let rules: [(NSRegularExpression, String)] = [
        rule(#"!\[([^\]\n]*)\]\([^)\n]*\)"#, "🖼 $1"),                  // images
        rule(#"\[\[([^\]|\n]*)\|([^\]\n]*)\]\]"#, "$2"),                // [[title|label]]
        rule(#"\[\[([^\]\n]*)\]\]"#, "$1"),                              // [[title]]
        rule(#"\[([^\]\n]*)\]\([^)\n]*\)"#, "$1"),                      // [label](url)
        rule(#"^\s*<!-- /?ai -->\s*$"#, "", [.anchorsMatchLines]),      // AI result markers
        rule(#"^\s{0,3}```.*$"#, "", [.anchorsMatchLines]),             // code fences
        rule(#"^\s{0,3}#{1,6}\s+"#, "", [.anchorsMatchLines]),          // headings
        rule(#"^\s{0,3}>\s?"#, "", [.anchorsMatchLines]),               // quotes
        rule(#"^\s*(?:[-*+]|\d+\.)\s+(?:\[[ xX]\]\s+)?"#, "", [.anchorsMatchLines]), // list and task markers
        rule(#"^\s*(?:-{3,}|\*{3,}|_{3,})\s*$"#, "", [.anchorsMatchLines]), // rules
        rule(#"(\*\*|__)(.+?)\1"#, "$2"),                                // bold
        rule(#"(?<![*\w])\*(?=\S)([^*\n]*?\S)\*(?![*\w])"#, "$1"),               // italic
        rule(#"`([^`\n]+)`"#, "$1"),                                     // inline code
    ]

    public static func summary(of body: String, limit: Int = 240) -> String {
        // Only the start is needed, which keeps long notes cheap.
        var text = String(body.prefix(limit * 4))
        for (expression, template) in rules {
            text = expression.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template
            )
        }
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(collapsed.prefix(limit))
    }
}
