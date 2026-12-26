import Foundation
import Testing
@testable import QuantumNotesCore

@Suite struct LinkGraphTests {
    private func sample() -> (notes: [Note], a: Note, b: Note, c: Note, d: Note) {
        let a = Note(title: "A", body: "see [[B]] and [[A]]")
        let b = Note(title: "B", body: "back to \(NoteLinks.idLinkMarkdown(for: a))")
        let c = Note(title: "C", body: "[[B]] [[Missing]]")
        var d = Note(title: "D", body: "[[A]]")
        d.deletedAt = Date()
        return ([a, b, c, d], a, b, c, d)
    }

    @Test func connectsTitleAndIDLinksAndSkipsSelfLinksAndTrash() {
        let s = sample()
        let graph = LinkGraph.build(s.notes)
        #expect(graph.nodes.count == 3)
        #expect(Set(graph.edges) == [.init(from: s.a.id, to: s.b.id), .init(from: s.b.id, to: s.a.id), .init(from: s.c.id, to: s.b.id)])
        #expect(graph.nodes.first { $0.id == s.b.id }?.degree == 3)
    }

    @Test func neighbourhoodFollowsLinksBothWays() {
        let s = sample()
        let graph = LinkGraph.build(s.notes)
        #expect(Set(graph.neighbourhood(of: s.a.id, depth: 1).nodes.map(\.id)) == [s.a.id, s.b.id])
        #expect(graph.neighbourhood(of: s.a.id, depth: 2).nodes.count == 3)
        #expect(graph.neighbourhood(of: UUID(), depth: 2).nodes.isEmpty)
    }

    @Test func limitKeepsTheMostConnectedNotes() {
        let s = sample()
        let limited = LinkGraph.build(s.notes).limited(to: 2)
        #expect(limited.nodes.count == 2)
        #expect(limited.nodes.contains { $0.id == s.b.id })
    }

    @Test func layoutIsDeterministicAndInsideTheUnitSquare() {
        let notes = (0..<40).map { Note(title: "N\($0)", body: "[[N\(($0 + 1) % 40)]] [[N\(($0 * 7) % 40)]]") }
        let graph = LinkGraph.build(notes)
        let first = GraphLayout.positions(for: graph)
        #expect(first == GraphLayout.positions(for: graph))
        #expect(first.count == 40)
        #expect(first.values.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        #expect(Set(first.values.map { "\($0.x),\($0.y)" }).count == 40)
    }

    @Test func layoutHandlesEmptyAndSingleGraphs() {
        #expect(GraphLayout.positions(for: LinkGraph.build([])).isEmpty)
        let single = LinkGraph.build([Note(title: "x")])
        #expect(GraphLayout.positions(for: single).count == 1)
    }
}
