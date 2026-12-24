import Foundation
import Testing
@testable import QuantumNotesCore

private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

private func edited(_ note: Note, body: String, at offset: TimeInterval) -> Note {
    var copy = note
    copy.body = body
    copy.modifiedAt = t0.addingTimeInterval(offset)
    return copy
}

@Suite struct HistoryTests {
    @Test func emptyNewNoteGetsNoRevision() {
        let note = Note(createdAt: t0, modifiedAt: t0)
        #expect(NoteHistory.revisions(after: note, previous: nil).isEmpty)
    }

    @Test func editsWithinWindowAreCoalesced() {
        var note = Note(title: "T", body: "a", createdAt: t0, modifiedAt: t0)
        note.revisions = NoteHistory.revisions(after: note, previous: nil)
        var stored = note
        for (index, body) in ["ab", "abc", "abcd"].enumerated() {
            stored = edited(stored, body: body, at: TimeInterval(30 * (index + 1)))
            stored.revisions = NoteHistory.revisions(after: stored, previous: stored.revisions.isEmpty ? nil : stored)
        }
        #expect(stored.revisions.count == 1)
        #expect(stored.revisions[0].body == "abcd")
        #expect(stored.revisions[0].date == t0)
        #expect(stored.revisions[0].updatedAt == t0.addingTimeInterval(90))
    }

    @Test func editAfterWindowStartsNewRevision() {
        var note = Note(title: "T", body: "eleje", createdAt: t0, modifiedAt: t0)
        note.revisions = NoteHistory.revisions(after: note, previous: nil)
        var later = edited(note, body: "eleje és vége", at: NoteHistory.coalescingWindow + 1)
        later.revisions = NoteHistory.revisions(after: later, previous: note)
        #expect(later.revisions.map(\.body) == ["eleje", "eleje és vége"])
        #expect(later.revisions[0].isOpen == false)
    }

    @Test func existingNoteWithoutHistoryGetsBaseline() {
        let old = Note(title: "Régi", body: "korábbi", createdAt: t0, modifiedAt: t0)
        let new = edited(old, body: "új", at: 10_000)
        let revisions = NoteHistory.revisions(after: new, previous: old)
        #expect(revisions.map(\.body) == ["korábbi", "új"])
        #expect(revisions[0].date == t0)
    }

    @Test func unchangedContentAddsNothing() {
        var note = Note(title: "T", body: "x", createdAt: t0, modifiedAt: t0)
        note.revisions = NoteHistory.revisions(after: note, previous: nil)
        var again = note
        again.modifiedAt = t0.addingTimeInterval(10_000)
        #expect(NoteHistory.revisions(after: again, previous: note).count == 1)
    }

    @Test func historyIsCapped() {
        var note = Note(title: "T", body: "0", createdAt: t0, modifiedAt: t0)
        note.revisions = NoteHistory.revisions(after: note, previous: nil)
        for index in 1...(NoteHistory.maxRevisions + 20) {
            let next = edited(note, body: "\(index)", at: Double(index) * 1000)
            var stored = next
            stored.revisions = NoteHistory.revisions(after: next, previous: note)
            note = stored
        }
        #expect(note.revisions.count == NoteHistory.maxRevisions)
        #expect(note.revisions.last?.body == "\(NoteHistory.maxRevisions + 20)")
    }

    @Test func vaultKeepsRevisionsAndOldNotesStillDecode() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qn-hist-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, clientKey) = try Vault.create(at: dir, password: "correct horse 7 battery", kdf: .testing)
        var note = Note(title: "T", body: "egy", createdAt: t0, modifiedAt: t0)
        note = try vault.save(note)
        note.body = "kettő"
        note.modifiedAt = t0.addingTimeInterval(1000)
        try vault.save(note)

        let reopened = try Vault.unlock(at: dir, password: "correct horse 7 battery", clientKey: clientKey)
        #expect(reopened.notes[note.id]?.revisions.map(\.body) == ["egy", "kettő"])

        vault.recordsHistory = false
        note.body = "három"
        note.modifiedAt = t0.addingTimeInterval(5000)
        try vault.save(note)
        #expect(vault.notes[note.id]?.revisions.count == 2)

        let legacy = Data(#"{"id":"\#(UUID().uuidString)","title":"t","body":"b","tags":[],"attachments":[],"createdAt":"2024-01-01T00:00:00Z","modifiedAt":"2024-01-01T00:00:00Z"}"#.utf8)
        let decoded = try Vault.decoder.decode(Note.self, from: legacy)
        #expect(decoded.revisions.isEmpty)
    }

    @Test func deltaDescribesChanges() {
        let before = NoteRevision(of: Note(title: "A", body: "egy\nkettő\nhárom", tags: ["x"]), date: t0, updatedAt: t0, isOpen: false)
        var after = Note(title: "B", body: "egy\nkettő módosítva\nhárom\nnégy", tags: ["y"])
        after.attachments = [AttachmentRef(fileName: "a.pdf", size: 1)]
        let revision = NoteRevision(of: after, date: t0, updatedAt: t0, isOpen: false)
        let delta = NoteHistory.delta(of: revision, after: before)
        #expect(delta.titleChange?.from == "A" && delta.titleChange?.to == "B")
        #expect(delta.tagsAdded == ["y"] && delta.tagsRemoved == ["x"])
        #expect(delta.attachmentsAdded == ["a.pdf"])
        #expect(delta.addedLines == 2 && delta.removedLines == 1)
        #expect(NoteHistory.delta(of: before, after: nil).isInitial)
    }

    @Test func diffKeepsOrderOfLines() {
        let lines = TextDiff.lines(from: "a\nb\nc", to: "a\nc\nd")
        #expect(lines == [
            DiffLine(kind: .same, text: "a"), DiffLine(kind: .removed, text: "b"),
            DiffLine(kind: .same, text: "c"), DiffLine(kind: .added, text: "d"),
        ])
        #expect(TextDiff.lines(from: "", to: "").isEmpty)
    }
}

@Suite struct RestoreTests {
    @Test func restoreKeepsTheReplacedStateAsOwnRevision() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qn-rest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, _) = try Vault.create(at: dir, password: "correct horse 7 battery", kdf: .testing)
        var note = try vault.save(Note(title: "T", body: "első", createdAt: t0, modifiedAt: t0))
        note.body = "második, még az első ablakon belül"
        note.modifiedAt = t0.addingTimeInterval(30)
        note = try vault.save(note)
        #expect(note.revisions.count == 1)
        note.body = "harmadik, ez a legfrissebb"
        note.modifiedAt = t0.addingTimeInterval(NoteHistory.coalescingWindow + 60)
        note = try vault.save(note)
        #expect(note.revisions.count == 2)

        let restored = try vault.restoreRevision(note.revisions[0].id, in: note.id, at: t0.addingTimeInterval(1000))
        #expect(restored.body == "második, még az első ablakon belül")
        #expect(restored.revisions.map(\.body).contains("harmadik, ez a legfrissebb"))
        #expect(restored.revisions.count == 3)
        #expect(restored.revisions.dropLast().allSatisfy { !$0.isOpen })

        let again = try vault.restoreRevision(restored.revisions[1].id, in: note.id, at: t0.addingTimeInterval(2000))
        #expect(again.body == "harmadik, ez a legfrissebb")
    }

    @Test func restoreUnknownRevisionFails() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qn-rest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, _) = try Vault.create(at: dir, password: "correct horse 7 battery", kdf: .testing)
        let note = try vault.save(Note(title: "T", body: "x", createdAt: t0, modifiedAt: t0))
        #expect(throws: VaultError.notFound) { try vault.restoreRevision(UUID(), in: note.id) }
    }
}

@Suite struct LinkTests {
    @Test func parsesTargetsAndLabels() {
        let links = NoteLinks.parse("Lásd [[Terv]] és [[Árvíztűrő jegyzet|ez]], de nem [[ ]] vagy [x].")
        #expect(links.map(\.target) == ["Terv", "Árvíztűrő jegyzet"])
        #expect(links.map(\.label) == ["Terv", "ez"])
    }

    @Test func resolvesIgnoringCaseAndAccents() {
        let plan = Note(title: "Árvíztűrő Terv", modifiedAt: t0)
        let other = Note(title: "Más")
        #expect(NoteLinks.resolve("arvizturo terv", in: [plan, other])?.id == plan.id)
        #expect(NoteLinks.resolve("nincs ilyen", in: [plan, other]) == nil)
    }

    @Test func duplicateTitlePicksNewest() {
        let old = Note(title: "Egy", modifiedAt: t0)
        let new = Note(title: "egy", modifiedAt: t0.addingTimeInterval(5))
        #expect(NoteLinks.resolve("EGY", in: [old, new])?.id == new.id)
    }

    @Test func backlinksFindOtherNotes() {
        let target = Note(title: "Cél")
        let linker = Note(title: "A", body: "lásd [[cél]]")
        let unrelated = Note(title: "B", body: "semmi")
        let selfLink = Note(title: "Cél2", body: "[[Cél2]]")
        #expect(NoteLinks.backlinks(to: target, in: [target, linker, unrelated]).map(\.id) == [linker.id])
        #expect(NoteLinks.backlinks(to: selfLink, in: [selfLink]).isEmpty)
    }
}

@Suite struct FolderStyleTests {
    @Test func legacyFolderDecodesWithDefaults() throws {
        let json = Data(#"{"id":"\#(UUID().uuidString)","name":"Régi","modifiedAt":"2024-01-01T00:00:00Z"}"#.utf8)
        let folder = try Vault.decoder.decode(Folder.self, from: json)
        #expect(folder.icon == nil && folder.level == 0 && folder.color == nil)
    }

    @Test func iconAndLevelSurviveSaveAndClamp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qn-fs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, clientKey) = try Vault.create(at: dir, password: "correct horse 7 battery", kdf: .testing)
        let folder = Folder(name: "Munka", icon: "briefcase", level: 99, color: "teal")
        #expect(folder.level == Folder.maxLevel)
        try vault.save(folder)
        let reopened = try Vault.unlock(at: dir, password: "correct horse 7 battery", clientKey: clientKey)
        #expect(reopened.folders[folder.id]?.icon == "briefcase")
        #expect(reopened.folders[folder.id]?.color == "teal")
        #expect(reopened.folders[folder.id]?.level == Folder.maxLevel)
    }
}

@Suite struct SortTests {
    private let a = Note(title: "Alma", createdAt: t0.addingTimeInterval(30), modifiedAt: t0.addingTimeInterval(10))
    private let b = Note(title: "árvíz", createdAt: t0.addingTimeInterval(10), modifiedAt: t0.addingTimeInterval(30))
    private let c = Note(title: "", createdAt: t0.addingTimeInterval(20), modifiedAt: t0.addingTimeInterval(20))
    private let d = Note(title: "Cserép 10", createdAt: t0, modifiedAt: t0)

    @Test func sortsByModifiedAndCreated() {
        let all = [a, b, c, d]
        #expect(NoteSort.sorted(all, by: .modified, ascending: false).map(\.id) == [b.id, c.id, a.id, d.id])
        #expect(NoteSort.sorted(all, by: .modified, ascending: true).map(\.id) == [d.id, a.id, c.id, b.id])
        #expect(NoteSort.sorted(all, by: .created, ascending: false).map(\.id) == [a.id, c.id, b.id, d.id])
    }

    @Test func titleSortIgnoresCaseAndAccentsAndPutsUntitledLast() {
        let all = [d, c, b, a]
        #expect(NoteSort.sorted(all, by: .title, ascending: true).map(\.id) == [a.id, b.id, d.id, c.id])
        #expect(NoteSort.sorted(all, by: .title, ascending: false).map(\.id) == [c.id, d.id, b.id, a.id])
    }

    @Test func numbersInTitlesSortNaturally() {
        let two = Note(title: "Jegyzet 2"), ten = Note(title: "Jegyzet 10")
        #expect(NoteSort.sorted([ten, two], by: .title, ascending: true).map(\.id) == [two.id, ten.id])
    }
}

@Suite struct ManualOrderTests {
    private func notes(_ orders: [Double?]) -> [Note] {
        orders.enumerated().map { index, order in
            var note = Note(title: "n\(index)", modifiedAt: t0.addingTimeInterval(Double(index)))
            note.manualOrder = order
            return note
        }
    }

    @Test func manualSortPutsNewNotesFirstThenByPosition() {
        let all = notes([200, nil, 100, nil])
        let sorted = NoteSort.sorted(all, by: .manual, ascending: false)
        #expect(sorted.map(\.title) == ["n3", "n1", "n2", "n0"])
    }

    @Test func movingBetweenNeighborsChangesOnlyTheMovedNote() {
        let list = notes([1000, 2000, 3000])
        let ordered = [list[0], list[2], list[1]].map { (id: $0.id, order: $0.manualOrder) }
        let updates = ManualOrder.updates(ordered: ordered, moved: list[2].id, trustExisting: true)
        #expect(updates == [list[2].id: 1500])
    }

    @Test func edgesExtendBeyondTheNeighbor() {
        let list = notes([1000, 2000])
        let top = ManualOrder.updates(ordered: [list[1], list[0]].map { (id: $0.id, order: $0.manualOrder) }, moved: list[1].id, trustExisting: true)
        #expect(top == [list[1].id: 0])
        let bottom = ManualOrder.updates(ordered: [list[1], list[0]].map { (id: $0.id, order: $0.manualOrder) }, moved: list[0].id, trustExisting: true)
        #expect(bottom == [list[0].id: 3000])
    }

    @Test func missingPositionsOrExhaustedGapRenumberEverything() {
        let list = notes([1000, nil, 3000])
        let ordered = list.map { (id: $0.id, order: $0.manualOrder) }
        let renumbered = ManualOrder.updates(ordered: ordered, moved: list[0].id, trustExisting: true)
        #expect(renumbered.count == 3)
        #expect(renumbered[list[0].id] == 1000 && renumbered[list[1].id] == 2000 && renumbered[list[2].id] == 3000)

        let tight = notes([1, 1 + 1e-9, 2])
        let tightUpdates = ManualOrder.updates(ordered: [tight[0], tight[2], tight[1]].map { (id: $0.id, order: $0.manualOrder) }, moved: tight[2].id, trustExisting: true)
        #expect(tightUpdates.count == 3)
        // Leaving another sort order always freezes the visible order.
        #expect(ManualOrder.updates(ordered: ordered, moved: list[0].id, trustExisting: false).count == 3)
    }

    @Test func positionIsStoredWithoutNewHistory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qn-mo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, clientKey) = try Vault.create(at: dir, password: "correct horse 7 battery", kdf: .testing)
        var note = Note(title: "T", body: "x", createdAt: t0, modifiedAt: t0)
        note = try vault.save(note)
        let revisionsBefore = note.revisions.count
        note.manualOrder = 1500
        try vault.save(note)
        let reopened = try Vault.unlock(at: dir, password: "correct horse 7 battery", clientKey: clientKey)
        #expect(reopened.notes[note.id]?.manualOrder == 1500)
        #expect(reopened.notes[note.id]?.revisions.count == revisionsBefore)
    }
}
