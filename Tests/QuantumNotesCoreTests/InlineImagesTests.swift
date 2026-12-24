import Foundation
import Testing
@testable import QuantumNotesCore

@Suite struct InlineImagesTests {
    @Test func markdownRoundTrips() {
        let ref = AttachmentRef(fileName: "Képernyő [1].png", size: 10)
        let markdown = InlineImages.markdown(for: ref)
        #expect(markdown == "![Képernyő (1)](attachment:\(ref.id.uuidString))")
        let parsed = InlineImages.parse("előtte \(markdown) utána")
        #expect(parsed.count == 1)
        #expect(parsed[0].attachmentID == ref.id)
        #expect(parsed[0].alt == "Képernyő (1)")
        #expect(parsed[0].range.location == ("előtte " as NSString).length)
    }

    @Test func ignoresOtherLinksAndBadIDs() {
        #expect(InlineImages.parse("![x](https://example.com/a.png) ![y](attachment:nem-uuid) [z](attachment:\(UUID()))").isEmpty)
    }

    @Test func splitsLinesIntoTextAndImages() {
        let a = UUID(), b = UUID()
        let line = "Kezdet ![első](attachment:\(a)) közép ![](attachment:\(b))"
        #expect(InlineImages.segments(of: line) == [
            .text("Kezdet "), .image(alt: "első", attachmentID: a), .text(" közép "), .image(alt: "", attachmentID: b),
        ])
        #expect(InlineImages.segments(of: "csak szöveg") == [.text("csak szöveg")])
        #expect(InlineImages.segments(of: "  ![k](attachment:\(a))  ") == [.image(alt: "k", attachmentID: a)])
    }

    @Test func recognizesImageFileNames() {
        #expect(InlineImages.isImage(fileName: "a.PNG"))
        #expect(InlineImages.isImage(fileName: "foto.heic"))
        #expect(!InlineImages.isImage(fileName: "dokumentum.pdf"))
        #expect(!InlineImages.isImage(fileName: "png"))
    }

    @Test func imageAttachmentRoundTripsThroughVault() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qn-img-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (vault, _) = try Vault.create(at: dir, password: "correct horse 7 battery", kdf: .testing)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 9, 9])
        let ref = try vault.addAttachment(data: png, fileName: "kep.png")
        let note = try vault.save(Note(title: "Képes", body: "Lásd:\n\n" + InlineImages.markdown(for: ref), attachments: [ref]))
        let reference = try #require(InlineImages.parse(note.body).first)
        let stored = try #require(note.attachments.first { $0.id == reference.attachmentID })
        #expect(try vault.attachmentData(stored) == png)
    }
}
