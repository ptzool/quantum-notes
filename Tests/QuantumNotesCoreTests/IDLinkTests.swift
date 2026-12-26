import Foundation
import Testing
@testable import QuantumNotesCore

@Suite struct IDLinkTests {
    @Test func shortIDIsTwelveLowercaseHexDigits() {
        let id = UUID(uuidString: "3F2A9C1B-7D4E-4A60-8B12-0123456789AB")!
        #expect(NoteLinks.shortID(of: id) == "3f2a9c1b7d4e")
    }

    @Test func parsesIDLinksAndKeepsTitleLinks() {
        let links = NoteLinks.parse("a [[id:3F2A9C1B7D4E|Terv]] b [[id:3f2a9c1b7d4e]] c [[Régi]] d [[id:xyz|rossz]] e [[id:3f2a9c1b7d|rövid]]")
        #expect(links.count == 5)
        #expect(links[0].shortID == "3f2a9c1b7d4e" && links[0].label == "Terv" && links[0].target == "id:3f2a9c1b7d4e")
        #expect(links[0].idPrefixLength == 16)
        #expect(links[1].shortID == "3f2a9c1b7d4e" && links[1].label.isEmpty && links[1].idPrefixLength == 0)
        #expect(links[2].shortID == nil && links[2].target == "Régi")
        #expect(links[3].shortID == nil, "not hex: treated as a title")
        #expect(links[4].shortID == nil, "too short: treated as a title")
    }

    @Test func idLinkMarkdownEscapesBracketsAndPipes() {
        let note = Note(title: "A [b] | c")
        let markdown = NoteLinks.idLinkMarkdown(for: note)
        #expect(markdown == "[[id:\(NoteLinks.shortID(of: note.id))|A (b) / c]]")
        #expect(NoteLinks.parse(markdown).count == 1)
        #expect(NoteLinks.idLinkMarkdown(for: Note(title: "")).hasSuffix("]]") && !NoteLinks.idLinkMarkdown(for: Note(title: "")).contains("|"))
    }

    @Test func resolveByIDInPlainCollections() {
        let a = Note(title: "Egy"), b = Note(title: "Kettő")
        #expect(NoteLinks.resolve("id:" + NoteLinks.shortID(of: b.id), in: [a, b])?.id == b.id)
        #expect(NoteLinks.resolve("id:000000000000", in: [a, b]) == nil)
        #expect(NoteLinks.backlinks(to: b, in: [a, b, Note(title: "L", body: NoteLinks.idLinkMarkdown(for: b))]).count == 1)
    }

    @Test func renameUpdatesIDLabelsAndOrphanedTitleLinks() {
        let target = Note(title: "Új cím")
        let body = "x \(NoteLinks.idLinkMarkdown(for: Note(id: target.id, title: "Régi cím"))) y [[régi cím]] z [[Régi cím|saját szöveg]] w [[Másik]]"
        let updated = NoteLinks.rewriteAfterRename(in: body, noteID: target.id, from: "Régi cím", to: "Új cím", rewriteTitleLinks: true)
        #expect(updated == "x [[id:\(NoteLinks.shortID(of: target.id))|Új cím]] y [[Új cím]] z [[Új cím|saját szöveg]] w [[Másik]]")
    }

    @Test func titleLinksAreLeftAloneWhileAnotherNoteKeepsTheOldTitle() {
        let id = UUID()
        let body = "[[Régi]] és \(NoteLinks.idLinkMarkdown(for: Note(id: id, title: "Régi")))"
        let updated = NoteLinks.rewriteAfterRename(in: body, noteID: id, from: "Régi", to: "Új", rewriteTitleLinks: false)
        #expect(updated == "[[Régi]] és [[id:\(NoteLinks.shortID(of: id))|Új]]")
    }

    @Test func customIDLabelsAndOtherNotesLinksAreKept() {
        let id = UUID(), other = UUID()
        let body = "[[id:\(NoteLinks.shortID(of: id))|saját]] és [[id:\(NoteLinks.shortID(of: other))|Régi]]"
        #expect(NoteLinks.rewriteAfterRename(in: body, noteID: id, from: "Régi", to: "Új", rewriteTitleLinks: true) == nil)
    }

    @Test func renamingToAnEmptyTitleLeavesTitleLinksAlone() {
        #expect(NoteLinks.rewriteAfterRename(in: "[[Régi]]", noteID: UUID(), from: "Régi", to: "", rewriteTitleLinks: true) == nil)
    }
}
