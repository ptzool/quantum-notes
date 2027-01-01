import Foundation

public enum CodeTokenKind: Sendable {
    case keyword, string, comment, number, type, literal
}

/// A highlighted span; `range` is in UTF-16 units of the tokenized text.
public struct CodeToken: Equatable, Sendable {
    public let kind: CodeTokenKind
    public let range: NSRange
}

/// A small lexical highlighter for fenced code blocks (keywords, strings, comments, numbers).
/// It is not a parser: it gives a readable approximation for common languages and never throws.
public enum CodeHighlighter {
    private struct Language {
        var keywords: Set<String> = []
        var literals: Set<String> = ["true", "false", "null", "nil", "none", "undefined"]
        var lineComments: [[UInt16]] = [Array("//".utf16)]
        var blockComment: (open: [UInt16], close: [UInt16])? = (Array("/*".utf16), Array("*/".utf16))
        var quotes: Set<UInt16> = [34, 39]          // " '
        var multilineQuotes: Set<UInt16> = []
        var tripleQuotes = false
        var caseInsensitive = false
        var highlightsTypes = true
    }

    private static func words(_ list: String) -> Set<String> {
        Set(list.split(whereSeparator: \.isWhitespace).map(String.init))
    }

    private static let cLike = words("""
        if else for while do switch case default break continue return goto sizeof typedef struct union enum static \
        const volatile extern register inline void int long short char float double signed unsigned auto
        """)

    private static let languages: [String: Language] = [
        "swift": Language(keywords: words("""
            import class struct enum protocol extension func var let init deinit subscript typealias associatedtype \
            if else guard switch case default for while repeat in return break continue fallthrough where do try catch \
            throw throws rethrows defer as is self Self super public private fileprivate internal open static final \
            override mutating nonmutating lazy weak unowned async await actor nonisolated some any inout operator \
            indirect convenience required
            """), literals: ["true", "false", "nil"], quotes: [34], multilineQuotes: [], tripleQuotes: true),
        "javascript": Language(keywords: words("""
            var let const function class extends new return if else for while do switch case default break continue \
            try catch finally throw typeof instanceof in of delete void this super import export from as async await \
            yield static get set interface type enum implements public private protected readonly abstract declare \
            namespace keyof
            """), literals: ["true", "false", "null", "undefined", "NaN", "Infinity"], quotes: [34, 39, 96], multilineQuotes: [96]),
        "python": Language(keywords: words("""
            def class return if elif else for while break continue pass import from as with try except finally raise \
            lambda yield global nonlocal assert del in is not and or async await match case self cls
            """), literals: ["True", "False", "None"], lineComments: [[35]], blockComment: nil, tripleQuotes: true),
        "rust": Language(keywords: words("""
            fn let mut const static struct enum impl trait type pub use mod crate self Self super if else match loop \
            while for in break continue return where as ref move async await dyn unsafe extern box
            """), literals: ["true", "false"], quotes: [34]),
        "go": Language(keywords: words("""
            package import func var const type struct interface map chan if else for range switch case default break \
            continue return go defer select fallthrough goto
            """), literals: ["true", "false", "nil", "iota"], quotes: [34, 39, 96], multilineQuotes: [96]),
        "java": Language(keywords: words("""
            class interface enum extends implements new return if else for while do switch case default break continue \
            try catch finally throw throws import package public private protected static final abstract void this super \
            instanceof synchronized volatile transient native var record sealed permits int long short byte char float \
            double boolean
            """), literals: ["true", "false", "null"]),
        "kotlin": Language(keywords: words("""
            fun val var class object interface enum data sealed open override abstract final companion init constructor \
            if else when for while do return break continue try catch finally throw import package is as in by this super \
            suspend inline private public protected internal lateinit typealias
            """), literals: ["true", "false", "null"]),
        "c": Language(keywords: cLike, literals: ["true", "false", "NULL"], highlightsTypes: false),
        "cpp": Language(keywords: cLike.union(words("""
            class namespace template typename using new delete public private protected virtual override final try catch \
            throw constexpr nullptr this operator explicit friend bool auto
            """)), literals: ["true", "false", "nullptr", "NULL"], highlightsTypes: false),
        "csharp": Language(keywords: words("""
            class struct interface enum namespace using new return if else for foreach while do switch case default break \
            continue try catch finally throw public private protected internal static readonly const virtual override \
            abstract sealed async await var void int long string bool double float char object this base in out ref is as \
            get set
            """), literals: ["true", "false", "null"]),
        "bash": Language(keywords: words("""
            if then else elif fi for while until do done case esac in function select return exit break continue local \
            export readonly declare unset source alias echo cd set shift trap
            """), lineComments: [[35]], blockComment: nil, multilineQuotes: [34, 39], highlightsTypes: false),
        "sql": Language(keywords: words("""
            select from where insert into values update set delete create table alter drop index view join inner left \
            right outer full cross on group by order having limit offset distinct as and or not in is like between union \
            all exists case when then else end primary key foreign references default unique constraint begin commit \
            rollback with asc desc
            """), literals: ["true", "false", "null"], lineComments: [Array("--".utf16)],
            caseInsensitive: true, highlightsTypes: false),
        "json": Language(literals: ["true", "false", "null"], lineComments: [], blockComment: nil,
            quotes: [34], highlightsTypes: false),
        "yaml": Language(literals: ["true", "false", "null", "yes", "no", "on", "off"], lineComments: [[35]],
            blockComment: nil, highlightsTypes: false),
        "ruby": Language(keywords: words("""
            def class module end if elsif else unless case when while until for in do begin rescue ensure raise return \
            yield break next redo retry self super require include extend attr_accessor attr_reader attr_writer then and \
            or not lambda proc
            """), literals: ["true", "false", "nil"], lineComments: [[35]], blockComment: nil),
        "html": Language(literals: [], lineComments: [], blockComment: (Array("<!--".utf16), Array("-->".utf16)),
            highlightsTypes: false),
        "css": Language(keywords: words("important"), literals: [], lineComments: [], highlightsTypes: false),
    ]

    private static let aliases: [String: String] = [
        "js": "javascript", "jsx": "javascript", "ts": "javascript", "tsx": "javascript", "typescript": "javascript",
        "mjs": "javascript", "node": "javascript", "py": "python", "python3": "python", "rs": "rust", "golang": "go",
        "kt": "kotlin", "kts": "kotlin", "h": "c", "cc": "cpp", "cxx": "cpp", "hpp": "cpp", "c++": "cpp",
        "cs": "csharp", "c#": "csharp", "sh": "bash", "zsh": "bash", "shell": "bash", "console": "bash",
        "yml": "yaml", "rb": "ruby", "xml": "html", "svg": "html", "scss": "css", "mysql": "sql", "postgresql": "sql",
    ]

    /// The canonical language for a fence info string such as `swift` or `js title="x"`, if known.
    public static func language(forInfo info: String) -> String? {
        let name = info.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == " " || $0 == "{" }).first
            .map { $0.lowercased() } ?? ""
        let canonical = aliases[name] ?? name
        return languages[canonical] != nil ? canonical : nil
    }

    /// Tokens of `text`. An unknown or empty `language` gets a generic scan (strings, numbers, comments).
    public static func tokens(in text: String, language: String) -> [CodeToken] {
        let spec = languages[language] ?? Language(literals: [], highlightsTypes: false)
        let units = Array(text.utf16)
        var tokens: [CodeToken] = []
        var i = 0
        func add(_ kind: CodeTokenKind, _ from: Int, _ to: Int) {
            tokens.append(CodeToken(kind: kind, range: NSRange(location: from, length: to - from)))
        }
        while i < units.count {
            let unit = units[i]
            if spec.lineComments.contains(where: { starts(units, i, $0) }) {
                let end = lineEnd(units, i)
                add(.comment, i, end)
                i = end
            } else if let block = spec.blockComment, starts(units, i, block.open) {
                var end = i + block.open.count
                while end < units.count, !starts(units, end, block.close) { end += 1 }
                end = min(units.count, end + block.close.count)
                add(.comment, i, end)
                i = end
            } else if spec.quotes.contains(unit) {
                let end = stringEnd(units, i, spec)
                add(.string, i, end)
                i = end
            } else if isDigit(unit), i == 0 || !isIdentifier(units[i - 1]) {
                var end = i + 1
                while end < units.count, isIdentifier(units[end]) || (units[end] == 46 && end + 1 < units.count && isDigit(units[end + 1])) {
                    end += 1
                }
                add(.number, i, end)
                i = end
            } else if isIdentifier(unit), !isDigit(unit) {
                var end = i + 1
                while end < units.count, isIdentifier(units[end]) { end += 1 }
                if let kind = classify(units, i, end, spec) { add(kind, i, end) }
                i = end
            } else {
                i += 1
            }
        }
        return tokens
    }

    private static func classify(_ units: [UInt16], _ from: Int, _ to: Int, _ spec: Language) -> CodeTokenKind? {
        let word = String(utf16CodeUnits: Array(units[from..<to]), count: to - from)
        let key = spec.caseInsensitive ? word.lowercased() : word
        if spec.keywords.contains(key) { return .keyword }
        if spec.literals.contains(key) { return .literal }
        if spec.highlightsTypes, units[from] >= 65, units[from] <= 90, to - from > 1 { return .type }
        return nil
    }

    private static func stringEnd(_ units: [UInt16], _ start: Int, _ spec: Language) -> Int {
        let quote = units[start]
        if spec.tripleQuotes, starts(units, start, [quote, quote, quote]) {
            var end = start + 3
            while end < units.count, !starts(units, end, [quote, quote, quote]) { end += end < units.count && units[end] == 92 ? 2 : 1 }
            return min(units.count, end + 3)
        }
        var end = start + 1
        while end < units.count {
            if units[end] == 92 { end += 2; continue }
            if units[end] == quote { return end + 1 }
            if units[end] == 10, !spec.multilineQuotes.contains(quote) { return end }
            end += 1
        }
        return units.count
    }

    private static func starts(_ units: [UInt16], _ index: Int, _ prefix: [UInt16]) -> Bool {
        guard index + prefix.count <= units.count else { return false }
        for offset in 0..<prefix.count where units[index + offset] != prefix[offset] { return false }
        return !prefix.isEmpty
    }

    private static func lineEnd(_ units: [UInt16], _ index: Int) -> Int {
        var end = index
        while end < units.count, units[end] != 10 { end += 1 }
        return end
    }

    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 48 && unit <= 57 }

    private static func isIdentifier(_ unit: UInt16) -> Bool {
        (unit >= 48 && unit <= 57) || (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122) || unit == 95 || unit == 36 || unit > 127
    }
}
