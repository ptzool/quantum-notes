import Foundation
import Testing
@testable import QuantumNotesCore

@Suite struct AIBlocksTests {
    private let note = "# T\n\n```ai\nsummarize the list\n```\n- a\n- b\n"

    @Test func findsCompleteBlocksOnly() {
        let blocks = AIBlocks.blocks(in: note)
        #expect(blocks.count == 1)
        #expect(blocks[0].prompt == "summarize the list")
        #expect(AIBlocks.blocks(in: "```ai\nno end").isEmpty)
        #expect(AIBlocks.blocks(in: "```swift\nlet a = 1\n```\n").isEmpty)
    }

    @Test func aiFenceInsideOtherCodeIsNotABlock() {
        #expect(AIBlocks.blocks(in: "```md\n```ai\nx\n```\n").isEmpty)
    }

    @Test func caretLookup() {
        let location = (note as NSString).range(of: "summarize").location
        #expect(AIBlocks.block(containing: location, in: note)?.index == 0)
        #expect(AIBlocks.block(containing: 2, in: note) == nil)
    }

    @Test func resultIsAddedThenReplaced() throws {
        let first = AIBlocks.replacingResult(of: AIBlocks.blocks(in: note)[0], with: "one", in: note)
        #expect(first.contains("```\n<!-- ai -->\none\n<!-- /ai -->\n- a"))
        let block = try #require(AIBlocks.blocks(in: first).first)
        #expect(block.resultRange != nil)
        let second = AIBlocks.replacingResult(of: block, with: "two", in: first)
        #expect(second.contains("two") && !second.contains("one"))
        #expect(second.components(separatedBy: "<!-- ai -->").count == 2)
        #expect(AIBlocks.removingResult(of: try #require(AIBlocks.blocks(in: second).first), in: second) == note)
    }

    @Test func blockAtEndOfTextWithoutNewline() {
        let text = "```ai\nx\n```"
        let result = AIBlocks.replacingResult(of: AIBlocks.blocks(in: text)[0], with: "y", in: text)
        #expect(result == "```ai\nx\n```\n<!-- ai -->\ny\n<!-- /ai -->\n")
    }

    @Test func fencesInsideAResultDoNotDisturbBlocks() {
        let text = AIBlocks.replacingResult(of: AIBlocks.blocks(in: note)[0], with: "```swift\nlet a = 1\n```", in: note)
            + "\n```ai\nsecond\n```\n"
        #expect(AIBlocks.blocks(in: text).map(\.prompt) == ["summarize the list", "second"])
    }

    @Test func sanitizeRemovesMarkersAndAIFences() {
        #expect(AIBlocks.sanitize("a\n<!-- /ai -->\n```ai\nb\n```") == "a\n\n```text\nb\n```")
    }

    @Test func contextDropsBlocksAndResults() {
        let withResult = AIBlocks.replacingResult(of: AIBlocks.blocks(in: note)[0], with: "old", in: note)
        #expect(AIBlocks.contextText(of: withResult) == "# T\n\n- a\n- b")
    }
}

@Suite struct OllamaClientTests {
    @Test func localAddressesOnlyUnlessAllowed() throws {
        #expect(try OllamaConfig(host: "localhost:11434").baseURL().host == "localhost")
        #expect(try OllamaConfig(host: "http://127.0.0.1:11434").baseURL().port == 11434)
        #expect(throws: OllamaError.remoteNotAllowed("example.com")) { try OllamaConfig(host: "https://example.com").baseURL() }
        #expect(try OllamaConfig(host: "https://example.com", allowRemote: true).baseURL().host == "example.com")
        #expect(throws: OllamaError.invalidHost) { try OllamaConfig(host: "ftp://localhost").baseURL() }
        #expect(throws: OllamaError.invalidHost) { try OllamaConfig(host: "  ").baseURL() }
    }

    @Test func decodesStreamLines() throws {
        #expect(try OllamaClient.decode(line: "") == nil)
        #expect(try OllamaClient.decode(line: #"{"message":{"role":"assistant","content":"Hi"},"done":false}"#) == .init(content: "Hi", done: false))
        #expect(try OllamaClient.decode(line: #"{"message":{"content":""},"done":true}"#) == .init(content: "", done: true))
        #expect(throws: OllamaError.server("model 'x' not found")) { try OllamaClient.decode(line: #"{"error":"model 'x' not found"}"#) }
        #expect(throws: OllamaError.badResponse) { try OllamaClient.decode(line: "nope") }
    }

    @Test func longNotesAreCutAtTheEnd() {
        let message = AIPrompt.userMessage(title: "T", context: String(repeating: "a", count: 100_000), instruction: "do", contextLength: 4096)
        #expect(message.count < 4096 * 3 + 200 && message.contains("[…]") && message.contains("Instruction:\ndo"))
    }
}
