import AppKit
import QuantumNotesCore
import SwiftUI
import UniformTypeIdentifiers

struct NoteEditorView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var ai: AIAssistant
    @StateObject private var controller = EditorController()
    let noteID: UUID
    @LocalState private var newTag = ""
    @LocalState private var showPreview = false
    @LocalState private var importing = false
    @LocalState private var importingImages = false
    @LocalState private var confirmingPermanentDelete = false
    @LocalState private var pickingLink = false
    @LocalState private var linkSearch = ""
    @LocalState private var dropTargeted = false

    var body: some View {
        if let note = app.notes[noteID] {
            VStack(alignment: .leading, spacing: 0) {
                if note.isTrashed { trashBanner(note) }
                header(note)
                    .disabled(note.isTrashed)
                if !showPreview, !note.isTrashed { formatBar }
                content(note)
                if !(showPreview || note.isTrashed) {
                    // While editing, attachments sit in a strip of limited height so the text keeps most of the space.
                    ScrollView { footer(note) }
                        .frame(maxHeight: 200)
                        .fixedSize(horizontal: false, vertical: false)
                        .scrollBounceBehavior(.basedOnSize)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.background)
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [8]))
                        .padding(8).allowsHitTesting(false)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                // Dropping on the preview or the header: images go to the end of the note.
                let markdown = app.addDroppedFiles(urls.filter(\.isFileURL), to: noteID)
                if !markdown.isEmpty { app.updateNote(noteID) { $0.body += ($0.body.isEmpty ? "" : "\n\n") + markdown } }
                return true
            } isTargeted: { dropTargeted = $0 }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { app.addAttachments(urls, to: noteID) }
            }
            .task(id: app.pendingReveal?.line) { await revealPendingLine() }
            .inspector(isPresented: $app.showHistory) {
                HistoryPanel(noteID: noteID)
                    .inspectorColumnWidth(min: 260, ideal: 330, max: 480)
            }
        }
    }

    private func revealPendingLine() async {
        guard let reveal = app.pendingReveal, reveal.noteID == noteID else { return }
        try? await Task.sleep(for: .milliseconds(150))
        showPreview = false
        controller.reveal(line: reveal.line)
        app.pendingReveal = nil
    }

    // MARK: - Header

    /// A trashed note is read-only; it can be restored or deleted permanently from here.
    private func trashBanner(_ note: Note) -> some View {
        HStack {
            Label(L10n.tr("Ez a jegyzet a kukában van (%@). Szerkesztéshez állítsd vissza.",
                          (note.deletedAt ?? Date()).formatted(.dateTime.year().month().day().hour().minute())),
                  systemImage: "trash")
            Spacer()
            Button("Visszaállítás") { app.restoreFromTrash(noteID) }
            Button("Végleges törlés…", role: .destructive) { confirmingPermanentDelete = true }
        }
        .font(.callout)
        .padding(.horizontal, 28).padding(.vertical, 8)
        .background(.orange.opacity(0.15))
        .confirmationDialog("Biztosan véglegesen törlöd a jegyzetet?", isPresented: $confirmingPermanentDelete) {
            Button("Végleges törlés", role: .destructive) { app.deleteNotePermanently(noteID) }
        } message: {
            Text(L10n.tr("„%@” és a mellékletei véglegesen törlődnek.", note.displayTitle))
        }
    }

    private func header(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Cím", text: binding(\.title))
                .font(.system(size: 32, weight: .bold))
                .textFieldStyle(.plain)
            HStack(spacing: 14) {
                Menu {
                    Picker("Mappa", selection: folderBinding) {
                        Text("Mappa nélkül").tag(UUID?.none)
                        ForEach(app.folderRows, id: \.folder.id) { row in
                            Text(String(repeating: "  ", count: row.depth) + row.folder.name).tag(Optional(row.folder.id))
                        }
                    }
                } label: {
                    Label(folderName(note), systemImage: "folder")
                }
                .menuStyle(.borderlessButton).fixedSize()
                Label(note.modifiedAt.formatted(.dateTime.year().month().day().hour().minute()), systemImage: "clock")
                    .lineLimit(1).fixedSize()
                    .layoutPriority(1)
                Label(L10n.tr("%lld szó", wordCount(note.body)), systemImage: "text.word.spacing")
                    .lineLimit(1).fixedSize()
                    .layoutPriority(1)
                Spacer()
                Picker("Mód", selection: $showPreview) {
                    Image(systemName: "pencil").tag(false)
                    Image(systemName: "eye").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 84)
                .help("Szerkesztés / előnézet")
            }
            .font(.callout).foregroundStyle(.secondary)
            tagRow(note)
        }
        .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 12)
    }

    private func folderName(_ note: Note) -> String {
        note.folderID.flatMap { app.folders[$0]?.name } ?? L10n.tr("Mappa nélkül")
    }

    private func wordCount(_ text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }

    private func tagRow(_ note: Note) -> some View {
        HStack(spacing: 6) {
            ForEach(note.tags, id: \.self) { tag in
                HStack(spacing: 4) {
                    Text("#\(tag)")
                    Button { app.removeTag(tag, from: noteID) } label: { Image(systemName: "xmark") .font(.system(size: 8, weight: .bold)) }
                        .buttonStyle(.plain)
                }
                .font(.callout)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(.tint.opacity(0.14), in: .capsule)
            }
            Image(systemName: "tag").foregroundStyle(.tertiary)
            TextField("új címke", text: $newTag)
                .textFieldStyle(.plain)
                .frame(width: 100)
                .onSubmit {
                    app.addTag(newTag, to: noteID)
                    newTag = ""
                }
        }
    }

    // MARK: - Formatting bar

    private var formatBar: some View {
        HStack(spacing: 2) {
            formatButton("bold", "Félkövér (**)") { controller.wrapSelection(prefix: "**", suffix: "**", placeholder: L10n.tr("szöveg")) }
            formatButton("italic", "Dőlt (*)") { controller.wrapSelection(prefix: "*", suffix: "*", placeholder: L10n.tr("szöveg")) }
            formatButton("textformat.size", "Címsor") { controller.toggleLinePrefix("## ") }
            formatButton("list.bullet", "Lista") { controller.toggleLinePrefix("- ") }
            formatButton("quote.opening", "Idézet") { controller.toggleLinePrefix("> ") }
            formatButton("chevron.left.forwardslash.chevron.right", "Kód") { controller.wrapSelection(prefix: "`", suffix: "`", placeholder: L10n.tr("kód")) }
            Divider().frame(height: 16).padding(.horizontal, 6)
            formatButton("link", "Hivatkozás másik jegyzetre ([[ ]])") { pickingLink = true }
                .popover(isPresented: $pickingLink, arrowEdge: .bottom) { linkPicker }
            formatButton("photo", "Kép beszúrása") { importingImages = true }
                .fileImporter(isPresented: $importingImages, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                    guard case .success(let urls) = result else { return }
                    controller.insert(app.addDroppedFiles(urls, to: noteID) + "\n")
                }
            formatButton("paperclip", "Melléklet hozzáadása") { importing = true }
            formatButton(ai.run == nil ? "sparkles" : "stop.circle", ai.run == nil ? "AI blokk beszúrása, vagy a blokkban állva futtatása" : "AI leállítása") { aiAction() }
            Spacer()
        }
        .padding(.horizontal, 24).padding(.vertical, 4)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
        .padding(.horizontal, 22).padding(.bottom, 6)
    }

    /// Runs the `ai` block the caret is in, stops a running request, or inserts a new empty block.
    private func aiAction() {
        if ai.run != nil { ai.stop(); return }
        guard let caret = controller.caret else { return }
        if let block = AIBlocks.block(containing: caret.location, in: caret.text) {
            ai.start(noteID: noteID, blockIndex: block.index)
        } else {
            controller.insertAIBlock()
        }
    }

    private func formatButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 26, height: 22) }
            .buttonStyle(.borderless)
            .help(L10n.tr(help))
    }

    private var linkPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Jegyzet keresése…", text: $linkSearch).textFieldStyle(.roundedBorder)
            let matches = app.liveNotes
                .filter { $0.id != noteID && !$0.title.isEmpty && (linkSearch.isEmpty || $0.title.localizedCaseInsensitiveContains(linkSearch)) }
                .sorted { $0.modifiedAt > $1.modifiedAt }
            if matches.isEmpty {
                Text("Nincs találat").foregroundStyle(.secondary).padding(.vertical, 8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(matches.prefix(30)) { other in
                        Button {
                            controller.insert(NoteLinks.idLinkMarkdown(for: other))
                            pickingLink = false
                            linkSearch = ""
                        } label: {
                            Label(other.title, systemImage: "note.text").frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain).padding(.vertical, 3)
                    }
                }
            }
            .frame(maxHeight: 220)
            Text("Új jegyzet létrehozásához írd be: [[Új cím]], majd kattints rá.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12).frame(width: 300)
    }

    // MARK: - Content

    @ViewBuilder private func content(_ note: Note) -> some View {
        Group {
            if showPreview || note.isTrashed {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        MarkdownPreview(text: Linkify.markdown(app.editorBody(of: noteID), isKnown: app.isKnownLinkTarget, titleOf: app.titleOfLinkedNote), image: { app.inlineImage($0, in: noteID) },
                                        aiRunning: { ai.isRunning(noteID: noteID, blockIndex: $0) },
                                        onAIRun: { index in
                                            if ai.run != nil { ai.stop() } else { ai.start(noteID: noteID, blockIndex: index) }
                                        })
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 28).padding(.top, 12)
                        Divider().padding(.horizontal, 28).padding(.top, 8)
                        footer(note).disabled(note.isTrashed)
                    }
                    .padding(.bottom, 12)
                }
                .environment(\.openURL, OpenURLAction { url in
                    guard let target = Linkify.target(of: url) else { return .systemAction }
                    app.openLink(target)
                    return .handled
                })
            } else {
                MarkdownEditor(
                    text: Binding(get: { app.editorBody(of: noteID) }, set: { app.editBody(noteID, $0) }),
                    controller: controller,
                    knownKeys: app.linkKeys,
                    onOpenLink: { app.openLink($0) },
                    onImages: { app.addInlineImages($0, to: noteID) },
                    onFiles: { app.addDroppedFiles($0, to: noteID) }
                )
                .padding(.horizontal, 24)
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - Footer: attachments and backlinks

    private func footer(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            attachmentSection(note)
            backlinkSection
        }
        .padding(.horizontal, 28).padding(.vertical, 12)
    }

    private func attachmentSection(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L10n.tr("Mellékletek (%lld)", note.attachments.count), systemImage: "paperclip").font(.subheadline.bold())
                Spacer()
                Button("Hozzáadás…") { importing = true }.controlSize(.small)
            }
            if note.attachments.isEmpty {
                Text("Húzz ide egy vagy több fájlt, vagy használd a Hozzáadás gombot.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(note.attachments) { ref in
                HStack(spacing: 10) {
                    Image(systemName: Self.symbol(for: ref.fileName)).font(.title3).foregroundStyle(.tint).frame(width: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ref.fileName).lineLimit(1)
                        Text(ByteCountFormatter.string(fromByteCount: Int64(ref.size), countStyle: .file))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Mentés másként…") { app.exportAttachment(ref) }.controlSize(.small)
                    Button(role: .destructive) { app.removeAttachment(ref, from: noteID) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                }
                .padding(8)
                .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
            }
        }
    }

    @ViewBuilder private var backlinkSection: some View {
        let backlinks = app.backlinks(for: noteID)
        if !backlinks.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label(L10n.tr("Hivatkozások erre (%lld)", backlinks.count), systemImage: "arrow.turn.down.left").font(.subheadline.bold())
                ForEach(backlinks) { other in
                    Button { app.openNote(other.id) } label: { Label(other.displayTitle, systemImage: "note.text") }
                        .buttonStyle(.link)
                }
            }
        }
    }

    private static func symbol(for fileName: String) -> String {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "pdf": "doc.richtext"
        case "png", "jpg", "jpeg", "gif", "heic", "webp", "tiff": "photo"
        case "zip", "gz", "tar", "7z": "doc.zipper"
        case "txt", "md", "rtf": "doc.text"
        case "mp3", "wav", "m4a", "flac": "waveform"
        case "mp4", "mov", "mkv": "film"
        default: "doc"
        }
    }

    private func binding(_ keyPath: WritableKeyPath<Note, String>) -> Binding<String> {
        Binding(
            get: { app.notes[noteID]?[keyPath: keyPath] ?? "" },
            set: { value in app.updateNote(noteID) { $0[keyPath: keyPath] = value } }
        )
    }

    private var folderBinding: Binding<UUID?> {
        Binding(get: { app.notes[noteID]?.folderID }, set: { app.moveNote(noteID, to: $0) })
    }
}

/// Turns `[[Cím]]` into Markdown links with a private URL scheme the preview and editor understand.
enum Linkify {
    static func markdown(_ text: String, isKnown: (String) -> Bool, titleOf: (String) -> String?) -> String {
        var result = text as NSString
        for link in NoteLinks.parse(text).reversed() {
            let known = isKnown(link.target)
            let shown = link.label.isEmpty ? (link.isIDLink ? titleOf(link.target) ?? link.target : link.target) : link.label
            let label = shown.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
            let encoded = link.target.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            let markdown = "[\(known ? "" : "＋ ")\(label)](\(MarkdownStyle.linkScheme)://open?target=\(encoded))"
            result = result.replacingCharacters(in: link.range, with: markdown) as NSString
        }
        return result as String
    }

    static func target(of url: URL) -> String? {
        guard url.scheme == MarkdownStyle.linkScheme else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "target" }?.value
    }
}

/// Minimal Markdown renderer: headings, bullet lists, quotes, code fences, inline styles and
/// inline images (`![alt](attachment:<id>)`, decrypted in memory by `image`).
struct MarkdownPreview: View {
    let text: String
    var image: (UUID) -> NSImage? = { _ in nil }
    var aiRunning: (Int) -> Bool = { _ in false }
    var onAIRun: (Int) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let content):
                    inline(content).font(.system(size: [28, 22, 18, 16, 14, 13][min(level, 6) - 1], weight: .bold))
                case .bullet(let content):
                    HStack(alignment: .firstTextBaseline) { Text("•"); inline(content) }
                case .numbered(let number, let content):
                    HStack(alignment: .firstTextBaseline) { Text(number).monospacedDigit(); inline(content) }
                case .rule:
                    Divider()
                case .quote(let content):
                    inline(content).foregroundStyle(.secondary).padding(.leading, 10)
                        .overlay(alignment: .leading) { Rectangle().fill(.secondary).frame(width: 2) }
                case .code(let language, let content):
                    CodeBlockView(code: content, text: highlighted(content, language: language))
                case .ai(let index, let prompt):
                    aiCard(index: index, prompt: prompt)
                case .paragraph(let content):
                    inline(content).lineSpacing(4)
                case .image(let alt, let id):
                    InlineImageView(alt: alt, image: image(id))
                case .table(let table):
                    tableView(table)
                }
            }
        }
        .textSelection(.enabled)
    }

    private enum Block {
        case heading(Int, String), bullet(String), numbered(String, String), quote(String), code(language: String, content: String), paragraph(String), rule
        case image(alt: String, id: UUID)
        case ai(index: Int, prompt: String)
        case table(MarkdownTable)
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var code: [String]?
        var codeLanguage = ""
        var codeIsAI = false
        var aiCount = 0
        let lines = text.components(separatedBy: "\n")
        var skip = 0
        for (index, line) in lines.enumerated() {
            if skip > 0 { skip -= 1; continue }
            if code == nil, AIBlocks.isMarkerLine(line) { continue }
            if code == nil, let parsed = MarkdownTable.parse(lines, from: index) {
                result.append(.table(parsed.table))
                skip = parsed.lineCount - 1
            } else if line.hasPrefix("```") {
                if let lines = code {
                    if codeIsAI {
                        result.append(.ai(index: aiCount, prompt: lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)))
                        aiCount += 1
                    } else {
                        result.append(.code(language: codeLanguage, content: lines.joined(separator: "\n")))
                    }
                    code = nil
                } else {
                    code = []
                    codeIsAI = AIBlocks.isAIInfo(line.drop { $0 == "`" }.trimmingCharacters(in: .whitespaces))
                    codeLanguage = CodeHighlighter.language(forInfo: String(line.drop { $0 == "`" })) ?? ""
                }
            } else if code != nil {
                code?.append(line)
            } else if let level = headingLevel(line) {
                result.append(.heading(level, String(line.dropFirst(level + 1))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                result.append(.bullet(String(line.dropFirst(2))))
            } else if ["---", "***", "___"].contains(line.trimmingCharacters(in: .whitespaces)) {
                result.append(.rule)
            } else if let dot = line.firstIndex(of: "."), !line[..<dot].isEmpty, line[..<dot].allSatisfy(\.isNumber),
                      line[line.index(after: dot)...].hasPrefix(" ") {
                result.append(.numbered(String(line[...dot]), String(line[line.index(dot, offsetBy: 2)...])))
            } else if line.hasPrefix("> ") {
                result.append(.quote(String(line.dropFirst(2))))
            } else if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                for segment in InlineImages.segments(of: line) {
                    switch segment {
                    case .text(let content): result.append(.paragraph(content))
                    case .image(let alt, let id): result.append(.image(alt: alt, id: id))
                    }
                }
            }
        }
        if let lines = code { result.append(.code(language: codeLanguage, content: lines.joined(separator: "\n"))) }
        return result
    }

    private func aiCard(index: Int, prompt: String) -> some View {
        let running = aiRunning(index)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(.tint)
            Text(verbatim: prompt.isEmpty ? "–" : prompt).frame(maxWidth: .infinity, alignment: .leading)
            Button { onAIRun(index) } label: {
                Label(running ? "Leállítás" : "Futtatás", systemImage: running ? "stop.circle" : "play.fill")
            }
            .controlSize(.small)
            .disabled(prompt.isEmpty)
        }
        .padding(10)
        .background(.tint.opacity(0.1), in: .rect(cornerRadius: 8))
    }

    private func highlighted(_ code: String, language: String) -> AttributedString {
        let storage = NSMutableAttributedString(string: code)
        for token in CodeHighlighter.tokens(in: code, language: language) {
            storage.addAttribute(.foregroundColor, value: CodeTheme.color(for: token.kind), range: token.range)
        }
        return (try? AttributedString(storage, including: \.appKit)) ?? AttributedString(code)
    }

    private func tableView(_ table: MarkdownTable) -> some View {
        func alignment(_ column: Int) -> Alignment {
            switch table.alignments[column] {
            case .leading: .leading
            case .center: .center
            case .trailing: .trailing
            }
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(table.header.enumerated()), id: \.offset) { column, cell in
                        inline(cell).bold().padding(6)
                            .gridColumnAlignment(alignment(column).horizontal)
                            .frame(maxWidth: .infinity, alignment: alignment(column))
                    }
                }
                .background(.quaternary.opacity(0.6))
                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                    Divider()
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                            inline(cell).padding(6)
                                .frame(maxWidth: .infinity, alignment: alignment(column))
                        }
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            .clipShape(.rect(cornerRadius: 6))
        }
    }

    private func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        return (1...6).contains(hashes) && line.dropFirst(hashes).hasPrefix(" ") ? hashes : nil
    }

    private func inline(_ content: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: content, options: options)) ?? AttributedString(content))
    }
}

/// A code block with a button that copies its whole content.
private struct CodeBlockView: View {
    let code: String
    let text: AttributedString
    @LocalState private var copied = false

    var body: some View {
        Text(text).font(.system(.callout, design: .monospaced))
            .padding(8)
            .padding(.trailing, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: .rect(cornerRadius: 6))
            .overlay(alignment: .topTrailing) {
                Button(action: copy) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? Color.green : Color.secondary)
                .padding(4)
                .help(copied ? L10n.tr("Másolva") : L10n.tr("Kód másolása"))
                .accessibilityLabel(L10n.tr("Kód másolása"))
            }
    }

    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(code, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// An inline image, shown at its natural size up to the available width.
private struct InlineImageView: View {
    let alt: String
    let image: NSImage?

    var body: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: min(image.size.width, 900), alignment: .leading)
                .clipShape(.rect(cornerRadius: 6))
                .accessibilityLabel(alt)
                .help(alt)
        } else {
            Label(alt.isEmpty ? L10n.tr("A kép nem található") : L10n.tr("A kép nem található: %@", alt), systemImage: "photo.badge.exclamationmark")
                .font(.callout).foregroundStyle(.secondary)
                .padding(8)
                .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 6))
        }
    }
}
