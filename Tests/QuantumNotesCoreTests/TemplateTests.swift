import Foundation
import Testing
@testable import QuantumNotesCore

@Suite struct TemplateTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private let moment = Date(timeIntervalSince1970: 1_798_000_000) // 2026-12-23 04:26:40 UTC (Wednesday)

    @Test func expandsEveryPlaceholder() {
        let text = TemplateEngine.expand(
            "{{title}}|{{date}}|{{time}}|{{datetime}}|{{weekday}}", title: "T", now: moment,
            calendar: calendar, locale: Locale(identifier: "en_US_POSIX"))
        #expect(text == "T|2026-12-23|04:26|2026-12-23 04:26|Wednesday")
    }

    @Test func unknownPlaceholdersStayAsTheyAre() {
        #expect(TemplateEngine.expand("{{nope}} {{date}}", now: moment, calendar: calendar) .hasPrefix("{{nope}} 2026"))
    }

    @Test func dailyTitleIsTheIsoDate() {
        #expect(DailyNote.title(for: moment, calendar: calendar) == "2026-12-23")
    }

    @Test func builtInTemplatesHaveUniqueIDsAndBodies() {
        let all = NoteTemplate.builtIn + [NoteTemplate.daily]
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(all.allSatisfy { !$0.body.isEmpty && !$0.name.isEmpty })
    }

    @Test func folderRoleSurvivesCodingAndOldFoldersHaveNone() throws {
        let folder = Folder(name: "x", role: Folder.dailyRole)
        let decoded = try JSONDecoder().decode(Folder.self, from: JSONEncoder().encode(folder))
        #expect(decoded.role == Folder.dailyRole)
        let legacy = #"{"id":"\#(UUID().uuidString)","name":"a","modifiedAt":0}"#
        #expect(try JSONDecoder().decode(Folder.self, from: Data(legacy.utf8)).role == nil)
    }
}
