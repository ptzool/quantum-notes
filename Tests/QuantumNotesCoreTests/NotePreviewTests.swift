import Testing
@testable import QuantumNotesCore

@Suite struct NotePreviewTests {
    @Test func stripsMarkdownSyntax() {
        let body = """
        # Welcome

        Everything is **encrypted** and *private*, see `code`.

        - Link [[Project Aurora kickoff]] or [[Weekly review|the review]]
        > Quoted [site](https://example.com)
        1. First
        - [ ] Task
        """
        #expect(NotePreview.summary(of: body)
            == "Welcome Everything is encrypted and private, see code. Link Project Aurora kickoff or the review Quoted site First Task")
    }

    @Test func imagesBecomeAMarkerAndFencesDisappear() {
        let body = "![Sunset](attachment:8C4F3B2A-1111-2222-3333-444455556666)\n```swift\nlet x = 1\n```\n---\nEnd"
        #expect(NotePreview.summary(of: body) == "🖼 Sunset let x = 1 End")
    }

    @Test func keepsPlainTextAndLimitsLength() {
        #expect(NotePreview.summary(of: "a * b * c and 2*3") == "a * b * c and 2*3")
        #expect(NotePreview.summary(of: String(repeating: "word ", count: 500), limit: 40).count <= 40)
        #expect(NotePreview.summary(of: "").isEmpty)
    }
}
