import Foundation

/// Fills the `{{placeholders}}` of a template when a note is created from it.
public enum TemplateEngine {
    public static let placeholders = ["{{date}}", "{{time}}", "{{datetime}}", "{{weekday}}", "{{title}}"]

    public static func expand(
        _ text: String, title: String = "", now: Date = Date(),
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let values: [String: String] = [
            "{{date}}": format("yyyy-MM-dd", now, calendar, locale),
            "{{time}}": format("HH:mm", now, calendar, locale),
            "{{datetime}}": format("yyyy-MM-dd HH:mm", now, calendar, locale),
            "{{weekday}}": format("EEEE", now, calendar, locale),
            "{{title}}": title,
        ]
        return values.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    }

    private static func format(_ pattern: String, _ date: Date, _ calendar: Calendar, _ locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

/// A starting point for a new note: a built-in one or a note from the templates folder.
public struct NoteTemplate: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let body: String
    public let tags: [String]

    public init(id: String, name: String, body: String, tags: [String] = []) {
        self.id = id
        self.name = name
        self.body = body
        self.tags = tags
    }

    /// Templates that ship with the app, in the current language.
    public static var builtIn: [NoteTemplate] {
        [
            NoteTemplate(id: "builtin.meeting", name: L10n.tr("Megbeszélés"), body: [
                "# {{title}}", "", L10n.tr("Időpont: {{datetime}}"), L10n.tr("Résztvevők:"), "",
                "## " + L10n.tr("Napirend"), "- ", "", "## " + L10n.tr("Döntések"), "- ", "",
                "## " + L10n.tr("Teendők"), "- [ ] ",
            ].joined(separator: "\n")),
            NoteTemplate(id: "builtin.todo", name: L10n.tr("Teendőlista"), body: [
                "# {{title}}", "", "- [ ] ", "- [ ] ", "- [ ] ",
            ].joined(separator: "\n")),
            NoteTemplate(id: "builtin.project", name: L10n.tr("Projekt"), body: [
                "# {{title}}", "", "## " + L10n.tr("Cél"), "", "## " + L10n.tr("Lépések"), "- [ ] ", "",
                "## " + L10n.tr("Jegyzetek"), "",
            ].joined(separator: "\n")),
        ]
    }

    /// The template for daily notes.
    public static var daily: NoteTemplate {
        NoteTemplate(id: "builtin.daily", name: L10n.tr("Napi jegyzet"), body: [
            "# {{date}} {{weekday}}", "", "## " + L10n.tr("Teendők"), "- [ ] ", "", "## " + L10n.tr("Jegyzetek"), "",
        ].joined(separator: "\n"))
    }
}

/// Daily notes live in a folder with the role `Folder.dailyRole` and are titled by their date.
public enum DailyNote {
    public static func title(for date: Date, calendar: Calendar = .current) -> String {
        TemplateEngine.expand("{{date}}", now: date, calendar: calendar, locale: Locale(identifier: "en_US_POSIX"))
    }
}
