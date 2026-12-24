import Foundation
import Testing
@testable import QuantumNotesCore

private let repositoryRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let localizationDirectory = repositoryRoot.appendingPathComponent("Resources/Localization")

private func table(_ language: String) throws -> [String: String] {
    let url = localizationDirectory.appendingPathComponent("\(language).lproj/Localizable.strings")
    let dictionary = try #require(NSDictionary(contentsOf: url) as? [String: String], "\(language) table does not parse")
    return dictionary
}

private func placeholders(_ text: String) -> [String] {
    let regex = try! NSRegularExpression(pattern: #"%(?:\d+\$)?(?:lld|ld|d|@)"#)
    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
        Range($0.range, in: text).map { String(text[$0]) }
    }
}

/// First string literal passed to every `L10n.tr(` call in the sources.
private func keysUsedInCode() throws -> Set<String> {
    let sources = repositoryRoot.appendingPathComponent("Sources")
    let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
    let single = try NSRegularExpression(pattern: #"L10n\.tr\(\s*"((?:[^"\\\n]|\\.)*)""#)
    let multi = try NSRegularExpression(pattern: #"L10n\.tr\(\s*"""\n(.*?)\n""""#, options: [.dotMatchesLineSeparators])
    var keys = Set<String>()
    for file in files {
        let text = try String(contentsOf: file, encoding: .utf8)
        let range = NSRange(text.startIndex..., in: text)
        for match in single.matches(in: text, range: range) {
            guard let r = Range(match.range(at: 1), in: text), !text[r].isEmpty else { continue }
            keys.insert(String(text[r]).replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\"", with: "\""))
        }
        for match in multi.matches(in: text, range: range) {
            if let r = Range(match.range(at: 1), in: text) { keys.insert(String(text[r])) }
        }
    }
    return keys
}

@Suite struct LocalizationTests {
    @Test func allLanguagesHaveTheSameKeys() throws {
        let hungarian = try table("hu")
        #expect(hungarian.count > 200)
        for language in ["en", "de"] {
            let other = try table(language)
            #expect(Set(other.keys) == Set(hungarian.keys), "\(language) keys differ from hu")
        }
    }

    @Test func placeholdersMatchAcrossLanguages() throws {
        let hungarian = try table("hu")
        for language in ["en", "de"] {
            let other = try table(language)
            for (key, value) in other {
                #expect(placeholders(value) == placeholders(key), "\(language): \(key)")
            }
        }
        for (key, value) in hungarian { #expect(key == value) }
    }

    @Test func everyKeyUsedInCodeIsTranslated() throws {
        let english = try table("en")
        let missing = try keysUsedInCode().subtracting(english.keys)
        #expect(missing.isEmpty, "missing translations: \(missing.sorted())")
    }

    @Test func lookupAndFormattingWork() {
        let english = L10n.tr("A jelszó legalább %lld karakter legyen.", language: "en", in: localizationDirectory, 12)
        #expect(english == "The password must be at least 12 characters long.")
        let german = L10n.tr("Nincs ilyen jegyzet: %@", language: "de", in: localizationDirectory, "abc")
        #expect(german == "Keine solche Notiz: abc")
        #expect(L10n.tr("nincs ilyen kulcs", language: "en", in: localizationDirectory) == "nincs ilyen kulcs")
    }

    @Test func languageSelectionFallsBackToEnglish() {
        #expect(L10n.bestLanguage(for: ["de-AT", "en-US"]) == "de")
        #expect(L10n.bestLanguage(for: ["hu_HU.UTF-8"]) == "hu")
        #expect(L10n.bestLanguage(for: ["fr-FR", "es"]) == "en")
        #expect(L10n.bestLanguage(for: []) == "en")
    }
}
