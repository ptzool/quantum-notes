import AppKit
import QuantumNotesCore
import SwiftUI

/// Lets SwiftUI buttons act on the text view inside `MarkdownEditor`.
@MainActor
final class EditorController: ObservableObject {
    fileprivate weak var textView: NSTextView?

    /// Wraps the selection in `prefix`/`suffix`, or inserts them around a placeholder.
    func wrapSelection(prefix: String, suffix: String, placeholder: String) {
        guard let textView else { return }
        let range = textView.selectedRange()
        let selected = (textView.string as NSString).substring(with: range)
        let inner = selected.isEmpty ? placeholder : selected
        textView.insertText(prefix + inner + suffix, replacementRange: range)
        textView.setSelectedRange(NSRange(location: range.location + (prefix as NSString).length, length: (inner as NSString).length))
        textView.window?.makeFirstResponder(textView)
    }

    /// Toggles `prefix` at the start of every selected line.
    func toggleLinePrefix(_ prefix: String) {
        guard let textView else { return }
        let text = textView.string as NSString
        let lineRange = text.lineRange(for: textView.selectedRange())
        let lines = text.substring(with: lineRange).components(separatedBy: "\n")
        let allPrefixed = lines.filter { !$0.isEmpty }.allSatisfy { $0.hasPrefix(prefix) }
        let changed = lines.map { line -> String in
            if line.isEmpty { return line }
            return allPrefixed ? String(line.dropFirst(prefix.count)) : prefix + line
        }
        textView.insertText(changed.joined(separator: "\n"), replacementRange: lineRange)
        textView.window?.makeFirstResponder(textView)
    }

    /// Selects the given zero-based line and scrolls it into view.
    func reveal(line: Int) {
        guard let textView else { return }
        let text = textView.string as NSString
        var location = 0
        var current = 0
        while current < line, location < text.length {
            location = NSMaxRange(text.lineRange(for: NSRange(location: location, length: 0)))
            current += 1
        }
        guard location <= text.length else { return }
        let range = text.lineRange(for: NSRange(location: min(location, text.length), length: 0))
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        textView.showFindIndicator(for: range)
    }

    /// The text and the caret (UTF-16 offset), for finding the `ai` block the caret is in.
    var caret: (location: Int, text: String)? {
        guard let textView else { return nil }
        return (textView.selectedRange().location, textView.string)
    }

    /// Inserts an empty ` ```ai ` block on its own lines and puts the caret inside it.
    func insertAIBlock() {
        guard let textView else { return }
        let range = textView.selectedRange()
        let text = textView.string as NSString
        let lead = range.location > 0 && text.character(at: range.location - 1) != 10 ? "\n" : ""
        textView.insertText(lead + "```ai\n\n```\n", replacementRange: range)
        textView.setSelectedRange(NSRange(location: range.location + (lead as NSString).length + 6, length: 0))
        textView.window?.makeFirstResponder(textView)
    }

    func insert(_ string: String) {
        guard let textView else { return }
        textView.insertText(string, replacementRange: textView.selectedRange())
        textView.window?.makeFirstResponder(textView)
    }
}

/// Text view that turns pasted or dropped images (and dropped files) into inline Markdown
/// through the owner's callbacks, instead of inserting file paths.
final class ImageAwareTextView: NSTextView {
    /// Stores images and returns the Markdown that references them.
    var onImages: (([(data: Data, fileName: String)]) -> String)?
    /// Handles dropped files and returns the Markdown to insert (may be empty).
    var onFiles: (([URL]) -> String)?

    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        let files = Self.fileURLs(on: pasteboard)
        if !files.isEmpty, let onFiles {
            insertMarkdown(onFiles(files))
        } else if let image = Self.imageData(on: pasteboard), let onImages {
            insertMarkdown(onImages([image]))
        } else {
            super.paste(sender)
        }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = Self.fileURLs(on: sender.draggingPasteboard)
        guard !files.isEmpty, let onFiles else { return super.performDragOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        setSelectedRange(NSRange(location: characterIndexForInsertion(at: point), length: 0))
        insertMarkdown(onFiles(files))
        return true
    }

    private func insertMarkdown(_ markdown: String) {
        guard !markdown.isEmpty else { return }
        let range = selectedRange()
        let text = string as NSString
        let needsLeadingBreak = range.location > 0 && text.character(at: range.location - 1) != 10
        insertText((needsLeadingBreak ? "\n" : "") + markdown + "\n", replacementRange: range)
    }

    private static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    /// PNG data for a bitmap on the pasteboard (screenshots, copied images).
    private static func imageData(on pasteboard: NSPasteboard) -> (data: Data, fileName: String)? {
        let stamp = stampFormatter.string(from: Date())
        if let png = pasteboard.data(forType: .png) { return (png, "image-\(stamp).png") }
        guard let tiff = pasteboard.data(forType: .tiff), let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
        return (png, "image-\(stamp).png")
    }
}

/// A Markdown text editor with live syntax highlighting. `[[note links]]` are clickable,
/// pasted or dropped images are stored as attachments and shown inline in the preview.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    let controller: EditorController
    /// Titles that currently resolve to a note; changes re-run the highlighter.
    let knownKeys: Set<String>
    let onOpenLink: (String) -> Void
    var onImages: (([(data: Data, fileName: String)]) -> String)?
    var onFiles: (([URL]) -> String)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let textView = ImageAwareTextView(frame: .zero)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = textView
        textView.onImages = onImages
        textView.onFiles = onFiles
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 4, height: 12)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.linkTextAttributes = [:]
        textView.string = text
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        controller.textView = textView
        context.coordinator.rehighlight(textView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        if let imageView = textView as? ImageAwareTextView {
            imageView.onImages = onImages
            imageView.onFiles = onFiles
        }
        controller.textView = textView
        if textView.string != text {
            let selection = textView.selectedRange()
            textView.string = text
            textView.setSelectedRange(NSRange(location: min(selection.location, (text as NSString).length), length: 0))
            context.coordinator.rehighlight(textView)
        } else if context.coordinator.lastKeys != knownKeys {
            context.coordinator.rehighlight(textView)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditor
        var lastKeys: Set<String> = []

        init(_ parent: MarkdownEditor) { self.parent = parent }

        /// Characters changed since the last highlight; lets typing restyle only the lines it touched.
        private var pendingEdit: NSRange?
        private var lastCodeRanges: [NSRange] = []

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            let edit = NSRange(location: range.location, length: (replacementString as NSString?)?.length ?? 0)
            pendingEdit = pendingEdit.map { NSUnionRange($0, edit) } ?? edit
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            if !textView.hasMarkedText() { rehighlight(textView, edited: pendingEdit) }
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL, url.scheme == MarkdownStyle.linkScheme,
                  let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "target" })?.value
            else { return false }
            parent.onOpenLink(target)
            return true
        }

        /// Restyles the whole text, or only the lines around `edited` when fenced code did not change.
        func rehighlight(_ textView: NSTextView, edited: NSRange? = nil) {
            lastKeys = parent.knownKeys
            pendingEdit = nil
            guard let storage = textView.textStorage else { return }
            lastCodeRanges = MarkdownStyle.apply(
                to: storage, knownKeys: parent.knownKeys, edited: edited, previousCodeRanges: lastCodeRanges)
            textView.typingAttributes = MarkdownStyle.baseAttributes
        }
    }
}

/// Attribute-only syntax highlighting; never changes the characters, so undo stays intact.
enum MarkdownStyle {
    static let linkScheme = "qn-note"
    static let bodySize: CGFloat = 15

    static var paragraph: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        style.paragraphSpacing = 4
        return style
    }

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: bodySize), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
    }

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = [.anchorsMatchLines]) -> NSRegularExpression {
        // The patterns are constants; a failure here is a programming error.
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static let heading = regex(#"^(#{1,6}) .*$"#)
    private static let quote = regex(#"^> .*$"#)
    private static let listMarker = regex(#"^\s*([-*+]|\d+\.) "#)
    private static let bold = regex(#"\*\*[^*\n]+\*\*"#)
    private static let italic = regex(#"(?<![*\w])\*(?=\S)[^*\n]*?\S\*(?![*\w])"#)
    private static let inlineCode = regex(#"`[^`\n]+`"#)
    private static let aiMarker = regex(#"^<!-- /?ai -->$"#)

    /// Applies the styles and returns the fenced code ranges. With `edited`, only the lines around the
    /// edit are restyled, unless the fenced code blocks changed (then everything is).
    @discardableResult
    static func apply(
        to storage: NSTextStorage, knownKeys: Set<String>, edited: NSRange? = nil, previousCodeRanges: [NSRange] = []
    ) -> [NSRange] {
        let text = storage.string
        let nsText = text as NSString
        let codeRanges = fencedCodeRanges(in: text)
        var whole = NSRange(location: 0, length: storage.length)
        if let edited, codeRanges == previousCodeRanges, NSMaxRange(edited) <= nsText.length {
            whole = nsText.lineRange(for: edited)
            // Comments and strings can span lines, so an edit inside a code block restyles the whole block.
            for code in codeRanges where NSIntersectionRange(code, whole).length > 0 || NSLocationInRange(whole.location, code) {
                whole = NSUnionRange(whole, code)
            }
        }
        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: whole)
        for range in codeRanges.map({ NSIntersectionRange($0, whole) }) where range.length > 0 {
            storage.addAttributes([
                .font: NSFont.monospacedSystemFont(ofSize: bodySize - 1, weight: .regular),
                .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.25),
            ], range: range)
            highlightCode(in: storage, block: range, text: nsText)
        }
        func outsideCode(_ range: NSRange) -> Bool { !codeRanges.contains { NSIntersectionRange($0, range).length > 0 } }

        for match in heading.matches(in: text, range: whole) where outsideCode(match.range) {
            let level = match.range(at: 1).length
            let sizes: [CGFloat] = [28, 22, 18, 16, 15, 15]
            storage.addAttribute(.font, value: NSFont.systemFont(ofSize: sizes[level - 1], weight: .bold), range: match.range)
            storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: match.range(at: 1))
        }
        for match in quote.matches(in: text, range: whole) where outsideCode(match.range) {
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: match.range)
        }
        for match in aiMarker.matches(in: text, range: whole) where outsideCode(match.range) {
            storage.addAttributes([
                .foregroundColor: NSColor.tertiaryLabelColor,
                .font: NSFont.monospacedSystemFont(ofSize: bodySize - 3, weight: .regular),
            ], range: match.range)
        }
        for match in listMarker.matches(in: text, range: whole) where outsideCode(match.range) {
            storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: match.range(at: 1))
        }
        styleInline(bold, in: storage, text: text, whole: whole, outsideCode: outsideCode) { font in
            NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        }
        styleInline(italic, in: storage, text: text, whole: whole, outsideCode: outsideCode) { font in
            NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        for match in inlineCode.matches(in: text, range: whole) where outsideCode(match.range) {
            storage.addAttributes([
                .font: NSFont.monospacedSystemFont(ofSize: bodySize - 1, weight: .regular),
                .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.25),
            ], range: match.range)
        }
        styleLinks(in: storage, text: text, knownKeys: knownKeys, region: whole, outsideCode: outsideCode)
        for image in InlineImages.parse(text) where outsideCode(image.range) && NSIntersectionRange(image.range, whole).length > 0 {
            storage.addAttributes([
                .foregroundColor: NSColor.secondaryLabelColor,
                .font: NSFont.monospacedSystemFont(ofSize: bodySize - 3, weight: .regular),
            ], range: image.range)
        }
        storage.endEditing()
        return codeRanges
    }

    /// Colors the tokens of one fenced block, using the language named on its opening fence.
    private static func highlightCode(in storage: NSTextStorage, block: NSRange, text: NSString) {
        let opening = text.lineRange(for: NSRange(location: block.location, length: 0))
        let info = text.substring(with: opening).trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "`" }
        var body = NSRange(location: NSMaxRange(opening), length: NSMaxRange(block) - NSMaxRange(opening))
        guard body.length > 0 else { return }
        let last = text.lineRange(for: NSRange(location: NSMaxRange(block) - 1, length: 0))
        if last.location >= body.location, text.substring(with: last).trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("```") {
            body.length = last.location - body.location
        }
        if AIBlocks.isAIInfo(String(info)) {
            // An instruction for the model: prose, not code, so no token colors.
            storage.addAttributes([
                .font: NSFont.systemFont(ofSize: bodySize),
                .backgroundColor: NSColor.controlAccentColor.withAlphaComponent(0.12),
            ], range: block)
            return
        }
        guard body.length > 0 else { return }
        let language = CodeHighlighter.language(forInfo: String(info)) ?? ""
        for token in CodeHighlighter.tokens(in: text.substring(with: body), language: language) {
            let range = NSRange(location: body.location + token.range.location, length: token.range.length)
            storage.addAttribute(.foregroundColor, value: CodeTheme.color(for: token.kind), range: range)
        }
    }

    private static func styleInline(
        _ expression: NSRegularExpression, in storage: NSTextStorage, text: String, whole: NSRange,
        outsideCode: (NSRange) -> Bool, convert: (NSFont) -> NSFont
    ) {
        for match in expression.matches(in: text, range: whole) where outsideCode(match.range) {
            let current = storage.attribute(.font, at: match.range.location, effectiveRange: nil) as? NSFont
            storage.addAttribute(.font, value: convert(current ?? NSFont.systemFont(ofSize: bodySize)), range: match.range)
        }
    }

    private static func styleLinks(
        in storage: NSTextStorage, text: String, knownKeys: Set<String>, region: NSRange, outsideCode: (NSRange) -> Bool
    ) {
        for link in NoteLinks.parse(text) where outsideCode(link.range) && NSIntersectionRange(link.range, region).length > 0 {
            var components = URLComponents()
            components.scheme = linkScheme
            components.host = "open"
            components.queryItems = [URLQueryItem(name: "target", value: link.target)]
            let known = knownKeys.contains(link.isIDLink ? link.target : titleKey(link.target))
            storage.addAttributes([
                .foregroundColor: known ? NSColor.controlAccentColor : NSColor.systemOrange,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .link: components.url as Any,
                .cursor: NSCursor.pointingHand,
            ], range: link.range)
            if link.idPrefixLength > 0 {
                // The `id:…|` part stays editable but fades into the background.
                let prefix = NSRange(location: link.range.location + 2, length: link.idPrefixLength)
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: prefix)
            }
        }
    }

    /// Key used to compare link targets with note titles (same as `NoteLinkIndex`).
    static func titleKey(_ title: String) -> String { NoteLinkIndex.key(title) }

    private static func fencedCodeRanges(in text: String) -> [NSRange] {
        var ranges: [NSRange] = []
        var start: Int?
        let nsText = text as NSString
        var location = 0
        while location < nsText.length {
            let lineRange = nsText.lineRange(for: NSRange(location: location, length: 0))
            let line = nsText.substring(with: lineRange).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("```") {
                if let from = start {
                    ranges.append(NSRange(location: from, length: NSMaxRange(lineRange) - from))
                    start = nil
                } else {
                    start = lineRange.location
                }
            }
            location = NSMaxRange(lineRange)
        }
        if let from = start { ranges.append(NSRange(location: from, length: nsText.length - from)) }
        return ranges
    }
}

/// Token colors shared by the editor and the preview; dynamic colors follow light and dark mode.
enum CodeTheme {
    static func color(for kind: CodeTokenKind) -> NSColor {
        switch kind {
        case .keyword: .systemPink
        case .string: .systemRed
        case .comment: .secondaryLabelColor
        case .number, .literal: .systemBlue
        case .type: .systemTeal
        }
    }
}
