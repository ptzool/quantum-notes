import Foundation
import Testing
@testable import QuantumNotesCore

@Suite struct CodeHighlighterTests {
    private func spans(_ code: String, _ language: String) -> [(CodeTokenKind, String)] {
        let text = code as NSString
        return CodeHighlighter.tokens(in: code, language: language).map { ($0.kind, text.substring(with: $0.range)) }
    }

    @Test func swiftKeywordsStringsCommentsAndNumbers() {
        let result = spans("let x = \"a\\\"b\" // note\nfunc f() -> Int { 42 }", "swift")
        #expect(result.contains { $0.0 == .keyword && $0.1 == "let" })
        #expect(result.contains { $0.0 == .string && $0.1 == "\"a\\\"b\"" })
        #expect(result.contains { $0.0 == .comment && $0.1 == "// note" })
        #expect(result.contains { $0.0 == .type && $0.1 == "Int" })
        #expect(result.contains { $0.0 == .number && $0.1 == "42" })
    }

    @Test func pythonTripleQuotesAndHashComments() {
        let result = spans("def f():\n    \"\"\"doc\nmore\"\"\"  # c\n", "python")
        #expect(result.contains { $0.0 == .string && $0.1 == "\"\"\"doc\nmore\"\"\"" })
        #expect(result.contains { $0.0 == .comment && $0.1 == "# c" })
    }

    @Test func blockCommentAndUnterminatedInputDoNotCrash() {
        #expect(spans("/* a\nb */ int", "c").first?.1 == "/* a\nb */")
        _ = spans("\"open", "json")
        _ = spans("/* open", "c")
    }

    @Test func keywordsInsideIdentifiersAndNumbersStayPlain() {
        #expect(!spans("letter x1 = 2", "swift").contains { $0.1 == "let" })
        #expect(!spans("x1", "swift").contains { $0.0 == .number })
    }

    @Test func languageAliases() {
        #expect(CodeHighlighter.language(forInfo: "TS") == "javascript")
        #expect(CodeHighlighter.language(forInfo: " swift title=x") == "swift")
        #expect(CodeHighlighter.language(forInfo: "klingon") == nil)
    }

    @Test func utf16OffsetsSurviveEmoji() {
        #expect(spans("😀 \"x\"", "json").first?.1 == "\"x\"")
    }
}
