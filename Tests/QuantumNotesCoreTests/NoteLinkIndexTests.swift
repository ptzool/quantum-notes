import Foundation
import Testing
@testable import QuantumNotesCore

/// The original O(n²) definitions, used as the reference for the index.
private enum Naive {
    static func key(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    static func resolve(_ target: String, in notes: [Note]) -> Note? {
        notes.filter { key($0.title) == key(target) }.max { lhs, rhs in
            lhs.modifiedAt != rhs.modifiedAt ? lhs.modifiedAt < rhs.modifiedAt : lhs.id.uuidString > rhs.id.uuidString
        }
    }

    static func backlinks(to note: Note, in notes: [Note]) -> Set<UUID> {
        Set(notes.filter { other in
            other.id != note.id && NoteLinks.parse(other.body).contains { link in
                if let short = link.shortID { return short == NoteLinks.shortID(of: note.id) }
                return !note.title.isEmpty && resolve(link.target, in: notes)?.id == note.id
            }
        }.map(\.id))
    }
}

@Suite struct NoteLinkIndexTests {
    private static let titles = ["Alma", "alma", "Árvíz", "arviz", "Terv", "", "Napló", "Napló 2"]
    /// Ids that id links may point at; the first notes of every scenario use them.
    private static let pool = (0..<12).map { _ in UUID() }

    private static func randomNote(_ generator: inout SystemRandomNumberGenerator, id: UUID = UUID()) -> Note {
        let links = (0..<Int.random(in: 0...4, using: &generator)).map { _ -> String in
            if Int.random(in: 0..<3, using: &generator) == 0 {
                return "[[id:\(NoteLinks.shortID(of: pool.randomElement(using: &generator)!))|etikett]]"
            }
            let title = titles.randomElement(using: &generator)!
            return "[[\(title.isEmpty ? "Alma" : title)]]"
        }
        var note = Note(
            id: id, title: titles.randomElement(using: &generator)!, body: "szöveg " + links.joined(separator: " "),
            modifiedAt: Date(timeIntervalSince1970: Double(Int.random(in: 0...5, using: &generator)))
        )
        if Int.random(in: 0..<6, using: &generator) == 0 { note.deletedAt = Date() }
        return note
    }

    private func expectMatchesNaive(_ index: NoteLinkIndex, _ notes: [Note]) {
        let live = notes.filter { !$0.isTrashed }
        for note in live {
            #expect(index.backlinks(to: note.id) == Naive.backlinks(to: note, in: live), "backlinks of \(note.title)")
        }
        for title in Self.titles where !title.isEmpty {
            #expect(index.resolve(title) == Naive.resolve(title, in: live)?.id, "resolve \(title)")
        }
        #expect(index.titleKeys == Set(live.filter { !$0.title.isEmpty }.map { Naive.key($0.title) }))
    }

    @Test func matchesNaiveDefinitionUnderRandomEdits() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<30 {
            var notes = (0..<25).map { index in
                Self.randomNote(&generator, id: index < Self.pool.count ? Self.pool[index] : UUID())
            }
            var index = NoteLinkIndex(notes: notes)
            expectMatchesNaive(index, notes)
            for _ in 0..<20 {
                let position = Int.random(in: 0..<notes.count, using: &generator)
                if Bool.random(using: &generator) {
                    notes[position] = Self.randomNote(&generator, id: notes[position].id)
                    index.upsert(notes[position])
                } else {
                    index.remove(notes[position].id)
                    notes.remove(at: position)
                    let added = Self.randomNote(&generator)
                    notes.append(added)
                    index.upsert(added)
                }
            }
            expectMatchesNaive(index, notes)
        }
    }

    @Test func newerNoteWithSameTitleTakesTheLinks() {
        let old = Note(title: "Terv", modifiedAt: Date(timeIntervalSince1970: 1))
        let new = Note(title: "terv", modifiedAt: Date(timeIntervalSince1970: 2))
        let linker = Note(title: "Más", body: "[[Terv]]")
        var index = NoteLinkIndex(notes: [old, new, linker])
        #expect(index.backlinks(to: new.id) == [linker.id])
        #expect(index.backlinks(to: old.id).isEmpty)
        var trashed = new
        trashed.deletedAt = Date()
        index.upsert(trashed)
        #expect(index.backlinks(to: old.id) == [linker.id])
        #expect(index.resolve("TERV") == old.id)
    }

    @Test func largeVaultIsFast() {
        let notes = (0..<2000).map { index in
            Note(title: "Jegyzet \(index)", body: "[[Jegyzet \((index * 7) % 2000)]] [[Jegyzet \((index * 13) % 2000)]]")
        }
        let start = Date()
        var index = NoteLinkIndex(notes: notes)
        for note in notes.prefix(200) { _ = index.backlinks(to: note.id) }
        index.upsert(Note(id: notes[0].id, title: "Jegyzet 0", body: "módosítva [[Jegyzet 5]]"))
        #expect(Date().timeIntervalSince(start) < 2, "index build and 200 lookups should take well under a second")
    }

    @Test func idLinksFollowTheNoteThroughRenames() {
        var target = Note(title: "Terv")
        let linker = Note(title: "Más", body: "lásd \(NoteLinks.idLinkMarkdown(for: target))")
        var index = NoteLinkIndex(notes: [target, linker])
        #expect(index.backlinks(to: target.id) == [linker.id])
        #expect(index.resolve("id:" + NoteLinks.shortID(of: target.id)) == target.id)

        target.title = "Teljesen új cím"
        index.upsert(target)
        #expect(index.backlinks(to: target.id) == [linker.id], "the id link still points at the renamed note")
        #expect(index.outgoing(from: linker.id) == [target.id])
        #expect(index.knownKeys.contains("id:" + NoteLinks.shortID(of: target.id)))

        index.remove(target.id)
        #expect(index.outgoing(from: linker.id).isEmpty)
        #expect(!index.knownKeys.contains("id:" + NoteLinks.shortID(of: target.id)))
    }

    @Test func titleLinkersAreFoundForRenaming() {
        let target = Note(title: "Régi cím")
        let linker = Note(title: "Más", body: "[[régi cim]] és [[Régi cím|szöveg]]")
        let index = NoteLinkIndex(notes: [target, linker])
        #expect(index.linkers(ofTitle: "Régi cím") == [linker.id])
    }
}
