import Foundation

/// One saved state of a note.
public struct NoteRevision: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// When the first change of this revision was saved.
    public var date: Date
    /// When the latest change folded into this revision was saved.
    public var updatedAt: Date
    public var title: String
    public var body: String
    public var tags: [String]
    public var attachmentNames: [String]
    /// True while further saves within the coalescing window are folded into this revision.
    public var isOpen: Bool

    init(of note: Note, date: Date, updatedAt: Date, isOpen: Bool, id: UUID = UUID()) {
        self.id = id
        self.date = date
        self.updatedAt = updatedAt
        title = note.title
        body = note.body
        tags = note.tags
        attachmentNames = note.attachments.map(\.fileName)
        self.isOpen = isOpen
    }

    func hasSameContent(as note: Note) -> Bool {
        title == note.title && body == note.body && tags == note.tags
            && attachmentNames == note.attachments.map(\.fileName)
    }
}

public struct DiffLine: Equatable, Sendable {
    public enum Kind: Sendable { case same, added, removed }
    public let kind: Kind
    public let text: String
}

/// What changed between two consecutive revisions.
public struct RevisionDelta: Equatable, Sendable {
    public var isInitial = false
    public var titleChange: (from: String, to: String)?
    public var tagsAdded: [String] = []
    public var tagsRemoved: [String] = []
    public var attachmentsAdded: [String] = []
    public var attachmentsRemoved: [String] = []
    public var addedLines = 0
    public var removedLines = 0
    public var lines: [DiffLine] = []

    public static func == (lhs: RevisionDelta, rhs: RevisionDelta) -> Bool {
        lhs.isInitial == rhs.isInitial && lhs.titleChange?.from == rhs.titleChange?.from
            && lhs.titleChange?.to == rhs.titleChange?.to && lhs.tagsAdded == rhs.tagsAdded
            && lhs.tagsRemoved == rhs.tagsRemoved && lhs.attachmentsAdded == rhs.attachmentsAdded
            && lhs.attachmentsRemoved == rhs.attachmentsRemoved && lhs.lines == rhs.lines
    }
}

public enum NoteHistory {
    /// Saves within this many seconds of the revision's first change are folded into it.
    public static let coalescingWindow: TimeInterval = 300
    public static let maxRevisions = 60
    /// Rough cap on the text kept in history, so a big note cannot grow without bound.
    public static let maxHistoryBytes = 1_000_000

    /// The revision list after saving `note`, given the previously stored version (if any).
    public static func revisions(after note: Note, previous: Note?) -> [NoteRevision] {
        var revisions = previous?.revisions ?? note.revisions
        let now = note.modifiedAt
        if revisions.isEmpty, let previous {
            // Saving without a content change (for example only a new position) needs no history.
            let baseline = NoteRevision(of: previous, date: previous.modifiedAt, updatedAt: previous.modifiedAt, isOpen: false)
            if baseline.hasSameContent(as: note) { return [] }
            revisions = [NoteRevision(of: previous, date: previous.modifiedAt, updatedAt: previous.modifiedAt, isOpen: false)]
        }
        if let last = revisions.last, last.hasSameContent(as: note) { return revisions }
        if revisions.isEmpty, note.title.isEmpty, note.body.isEmpty, note.tags.isEmpty, note.attachments.isEmpty {
            return revisions
        }
        if let last = revisions.last, last.isOpen, now.timeIntervalSince(last.date) < coalescingWindow {
            revisions[revisions.count - 1] = NoteRevision(of: note, date: last.date, updatedAt: now, isOpen: true, id: last.id)
        } else {
            if !revisions.isEmpty { revisions[revisions.count - 1].isOpen = false }
            revisions.append(NoteRevision(of: note, date: now, updatedAt: now, isOpen: true))
        }
        return trimmed(revisions)
    }

    private static func trimmed(_ revisions: [NoteRevision]) -> [NoteRevision] {
        var result = revisions
        func bytes() -> Int { result.reduce(0) { $0 + $1.body.utf8.count + $1.title.utf8.count } }
        while result.count > maxRevisions || (result.count > 2 && bytes() > maxHistoryBytes) {
            result.removeFirst()
        }
        return result
    }

    /// Describes `revision` relative to the one before it (nil for the first one).
    public static func delta(of revision: NoteRevision, after previous: NoteRevision?) -> RevisionDelta {
        guard let previous else {
            var initial = RevisionDelta(isInitial: true)
            initial.lines = TextDiff.lines(from: "", to: revision.body)
            initial.addedLines = initial.lines.count { $0.kind == .added }
            return initial
        }
        var delta = RevisionDelta()
        if previous.title != revision.title { delta.titleChange = (previous.title, revision.title) }
        delta.tagsAdded = revision.tags.filter { !previous.tags.contains($0) }
        delta.tagsRemoved = previous.tags.filter { !revision.tags.contains($0) }
        delta.attachmentsAdded = revision.attachmentNames.filter { !previous.attachmentNames.contains($0) }
        delta.attachmentsRemoved = previous.attachmentNames.filter { !revision.attachmentNames.contains($0) }
        delta.lines = TextDiff.lines(from: previous.body, to: revision.body)
        delta.addedLines = delta.lines.count { $0.kind == .added }
        delta.removedLines = delta.lines.count { $0.kind == .removed }
        return delta
    }
}

/// Line-based diff (longest common subsequence after trimming the common prefix and suffix).
public enum TextDiff {
    private static let maxTableCells = 4_000_000

    public static func lines(from old: String, to new: String) -> [DiffLine] {
        let a = old.isEmpty ? [] : old.components(separatedBy: "\n")
        let b = new.isEmpty ? [] : new.components(separatedBy: "\n")
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let middleA = Array(a[prefix..<(a.count - suffix)])
        let middleB = Array(b[prefix..<(b.count - suffix)])
        return a[..<prefix].map { DiffLine(kind: .same, text: $0) }
            + diffMiddle(middleA, middleB)
            + a[(a.count - suffix)...].map { DiffLine(kind: .same, text: $0) }
    }

    private static func diffMiddle(_ a: [String], _ b: [String]) -> [DiffLine] {
        guard !a.isEmpty || !b.isEmpty else { return [] }
        guard (a.count + 1) * (b.count + 1) <= maxTableCells, !a.isEmpty, !b.isEmpty else {
            return a.map { DiffLine(kind: .removed, text: $0) } + b.map { DiffLine(kind: .added, text: $0) }
        }
        let width = b.count + 1
        var table = [Int32](repeating: 0, count: (a.count + 1) * width)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i * width + j] = a[i] == b[j]
                    ? table[(i + 1) * width + j + 1] + 1
                    : max(table[(i + 1) * width + j], table[i * width + j + 1])
            }
        }
        var result: [DiffLine] = []
        var (i, j) = (0, 0)
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                result.append(DiffLine(kind: .same, text: a[i])); i += 1; j += 1
            } else if table[(i + 1) * width + j] >= table[i * width + j + 1] {
                result.append(DiffLine(kind: .removed, text: a[i])); i += 1
            } else {
                result.append(DiffLine(kind: .added, text: b[j])); j += 1
            }
        }
        result += a[i...].map { DiffLine(kind: .removed, text: $0) }
        result += b[j...].map { DiffLine(kind: .added, text: $0) }
        return result
    }
}
