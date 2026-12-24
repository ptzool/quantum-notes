import Foundation

public enum NoteSortKey: String, CaseIterable, Sendable {
    case modified, created, title, manual

    public var label: String {
        switch self {
        case .modified: L10n.tr("Módosítás ideje")
        case .created: L10n.tr("Létrehozás ideje")
        case .title: L10n.tr("Cím")
        case .manual: L10n.tr("Kézi (húzással)")
        }
    }

    /// Direction that feels natural for the key: newest first for dates, A to Z for titles.
    public var defaultAscending: Bool { self == .title || self == .manual }
}

public enum NoteSort {
    public static func sorted(_ notes: [Note], by key: NoteSortKey, ascending: Bool) -> [Note] {
        let ascending = key == .manual ? true : ascending
        return notes.sorted { lhs, rhs in
            let order = compare(lhs, rhs, key)
            if order != .orderedSame { return ascending ? order == .orderedAscending : order == .orderedDescending }
            // Stable, direction-independent tie break.
            return lhs.modifiedAt != rhs.modifiedAt ? lhs.modifiedAt > rhs.modifiedAt : lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private static func compare(_ lhs: Note, _ rhs: Note, _ key: NoteSortKey) -> ComparisonResult {
        switch key {
        case .manual:
            // Notes never arranged by hand (new ones) come first, newest first.
            switch (lhs.manualOrder, rhs.manualOrder) {
            case (nil, nil): rhs.modifiedAt.compare(lhs.modifiedAt)
            case (nil, _): .orderedAscending
            case (_, nil): .orderedDescending
            case (let left?, let right?): left < right ? .orderedAscending : (left > right ? .orderedDescending : .orderedSame)
            }
        case .modified: lhs.modifiedAt.compare(rhs.modifiedAt)
        case .created: lhs.createdAt.compare(rhs.createdAt)
        case .title:
            // Untitled notes sort last when ascending.
            switch (lhs.title.isEmpty, rhs.title.isEmpty) {
            case (true, true): .orderedSame
            case (true, false): .orderedDescending
            case (false, true): .orderedAscending
            case (false, false): lhs.title.localizedStandardCompare(rhs.title)
            }
        }
    }
}

/// Position bookkeeping for drag-and-drop ordering. Positions are spaced apart so a move
/// normally changes a single note; a full renumbering happens only when needed.
public enum ManualOrder {
    static let spacing = 1000.0
    static let minimumGap = 1e-6

    /// New positions to store after `moved` was placed into `ordered` (the list in its final
    /// order, with the positions the notes had before the move).
    public static func updates(ordered: [(id: UUID, order: Double?)], moved: UUID, trustExisting: Bool) -> [UUID: Double] {
        guard let index = ordered.firstIndex(where: { $0.id == moved }) else { return [:] }
        if trustExisting, let single = singleUpdate(ordered, at: index) { return [moved: single] }
        return Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($1.id, Double($0 + 1) * spacing) })
    }

    private static func singleUpdate(_ ordered: [(id: UUID, order: Double?)], at index: Int) -> Double? {
        let previous = index > 0 ? ordered[index - 1].order : nil
        let next = index + 1 < ordered.count ? ordered[index + 1].order : nil
        if index > 0, previous == nil { return nil }
        if index + 1 < ordered.count, next == nil { return nil }
        switch (previous, next) {
        case (nil, nil): return spacing
        case (let before?, nil): return before + spacing
        case (nil, let after?): return after - spacing
        case (let before?, let after?):
            return after - before > minimumGap * 2 ? (before + after) / 2 : nil
        }
    }
}
