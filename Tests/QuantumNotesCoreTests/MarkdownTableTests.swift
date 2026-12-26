import Testing
@testable import QuantumNotesCore

@Suite struct MarkdownTableTests {
    @Test func parsesHeaderAlignmentAndRows() throws {
        let lines = ["| Név | Db | Ár |", "|:---|:---:|---:|", "| alma | 3 | 10 |", "| körte | 5 | 20 |", "", "szöveg"]
        let (table, count) = try #require(MarkdownTable.parse(lines, from: 0))
        #expect(table.header == ["Név", "Db", "Ár"])
        #expect(table.alignments == [.leading, .center, .trailing])
        #expect(table.rows == [["alma", "3", "10"], ["körte", "5", "20"]])
        #expect(count == 4)
    }

    @Test func worksWithoutOuterPipesAndPadsShortRows() throws {
        let (table, _) = try #require(MarkdownTable.parse(["a | b", "--- | ---", "1 |", "1 | 2 | 3"], from: 0))
        #expect(table.rows == [["1", ""], ["1", "2"]])
    }

    @Test func escapedPipesStayInTheCell() throws {
        let (table, _) = try #require(MarkdownTable.parse(["| a | b |", "|-|-|", "| x \\| y | z |"], from: 0))
        #expect(table.rows == [["x | y", "z"]])
    }

    @Test func emptyCellsAreKept() throws {
        let (table, _) = try #require(MarkdownTable.parse(["| a | b | c |", "|-|-|-|", "| | x | |"], from: 0))
        #expect(table.rows == [["", "x", ""]])
    }

    @Test func nonTablesAreRejected() {
        #expect(MarkdownTable.parse(["a | b", "text"], from: 0) == nil)
        #expect(MarkdownTable.parse(["| a | b |", "|---|"], from: 0) == nil)
        #expect(MarkdownTable.parse(["| a |"], from: 0) == nil)
        #expect(MarkdownTable.parse(["plain", "---"], from: 0) == nil)
    }
}
