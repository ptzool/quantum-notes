import QuantumNotesCore
import SwiftUI

/// Caches revision deltas so typing in the editor does not recompute every diff on each keystroke.
@MainActor
final class DeltaCache: ObservableObject {
    func clear() { store.removeAll() }

    private var store: [String: RevisionDelta] = [:]

    func delta(of revision: NoteRevision, after previous: NoteRevision?) -> RevisionDelta {
        let key = "\(revision.id)-\(revision.updatedAt.timeIntervalSince1970)-\(previous?.updatedAt.timeIntervalSince1970 ?? 0)"
        if let cached = store[key] { return cached }
        let computed = NoteHistory.delta(of: revision, after: previous)
        if store.count > 400 { store.removeAll() }
        store[key] = computed
        return computed
    }
}

/// Right-hand panel listing when and how a note changed.
struct HistoryPanel: View {
    @EnvironmentObject private var app: AppState
    private var cache: DeltaCache { app.deltaCache }
    @LocalState private var expanded: UUID?
    let noteID: UUID

    private var revisions: [NoteRevision] { app.notes[noteID]?.revisions ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Előzmények", systemImage: "clock.arrow.circlepath").font(.headline)
                Spacer()
                Text(L10n.tr("%lld verzió", revisions.count)).font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            if !app.recordHistory {
                Label("Az előzmények rögzítése ki van kapcsolva (Beállítások › Általános).", systemImage: "pause.circle")
                    .font(.caption).foregroundStyle(.orange).padding(.horizontal, 12).padding(.bottom, 8)
            }
            Divider()
            if revisions.isEmpty {
                ContentUnavailableView(
                    "Még nincs előzmény", systemImage: "clock",
                    description: Text("A módosítások mentéskor jelennek meg itt.")
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(revisions.enumerated().reversed()), id: \.element.id) { index, revision in
                            RevisionRow(
                                noteID: noteID, revision: revision,
                                previous: index > 0 ? revisions[index - 1] : nil,
                                isCurrent: index == revisions.count - 1,
                                isExpanded: expanded == revision.id,
                                toggle: { expanded = expanded == revision.id ? nil : revision.id }
                            )
                        }
                    }
                    .padding(12)
                }
            }
        }
        .environmentObject(cache)
    }
}

private enum DiffRow: Identifiable {
    case line(Int, DiffLine)
    case skipped(Int, Int)

    var id: Int {
        switch self {
        case .line(let index, _): index
        // Negative, so it can never equal the id of a line row (duplicate ids make SwiftUI draw the wrong rows).
        case .skipped(let index, _): -index - 1
        }
    }
}

private struct RevisionRow: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var cache: DeltaCache
    let noteID: UUID
    let revision: NoteRevision
    let previous: NoteRevision?
    let isCurrent: Bool
    let isExpanded: Bool
    let toggle: () -> Void
    @LocalState private var confirmingRestore = false

    var body: some View {
        let delta = cache.delta(of: revision, after: previous)
        VStack(alignment: .leading, spacing: 6) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(revision.date, format: .dateTime.month().day().hour().minute()).font(.subheadline.bold())
                        if revision.updatedAt.timeIntervalSince(revision.date) > 60 {
                            Text("– \(revision.updatedAt, format: .dateTime.hour().minute())")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if isCurrent { badge(L10n.tr("aktuális"), .green) }
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(.tertiary)
                    }
                    summary(delta)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isExpanded { details(delta) }
        }
        .padding(10)
        .background(.quaternary.opacity(isExpanded ? 0.6 : 0.35), in: .rect(cornerRadius: 8))
        .confirmationDialog(
            "Visszaállítod a jegyzetet erre a verzióra?", isPresented: $confirmingRestore, titleVisibility: .visible
        ) {
            Button("Visszaállítás", role: .destructive) { app.restoreRevision(revision, in: noteID) }
            Button("Mégse", role: .cancel) {}
        } message: {
            Text(L10n.tr("A jegyzet címe, szövege és címkéi a(z) %@ állapotra cserélődnek. A mostani tartalom külön verzióként megmarad az előzményekben, a mellékletek nem változnak.", revision.date.formatted(.dateTime.month().day().hour().minute())))
        }
    }

    @ViewBuilder private func summary(_ delta: RevisionDelta) -> some View {
        if delta.isInitial {
            Text(L10n.tr("Létrehozva · %lld sor", delta.addedLines)).font(.caption).foregroundStyle(.secondary)
        } else {
            HStack(spacing: 8) {
                if delta.addedLines > 0 { Text("+\(delta.addedLines)").foregroundStyle(.green) }
                if delta.removedLines > 0 { Text("−\(delta.removedLines)").foregroundStyle(.red) }
                if delta.titleChange != nil { Image(systemName: "textformat") }
                if !delta.tagsAdded.isEmpty || !delta.tagsRemoved.isEmpty { Image(systemName: "tag") }
                if !delta.attachmentsAdded.isEmpty || !delta.attachmentsRemoved.isEmpty { Image(systemName: "paperclip") }
                Text(revision.body.prefix(40).replacingOccurrences(of: "\n", with: " "))
                    .foregroundStyle(.secondary).lineLimit(1)
            }
            .font(.caption.monospaced())
        }
    }

    @ViewBuilder private func details(_ delta: RevisionDelta) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let change = delta.titleChange {
                Text(L10n.tr("Cím: „%@” → „%@”", change.from, change.to)).font(.caption)
            }
            if !delta.tagsAdded.isEmpty { Text(L10n.tr("Új címke: %@", delta.tagsAdded.map { "#\($0)" }.joined(separator: " "))).font(.caption) }
            if !delta.tagsRemoved.isEmpty { Text(L10n.tr("Törölt címke: %@", delta.tagsRemoved.map { "#\($0)" }.joined(separator: " "))).font(.caption) }
            if !delta.attachmentsAdded.isEmpty { Text(L10n.tr("Új melléklet: %@", delta.attachmentsAdded.joined(separator: ", "))).font(.caption) }
            if !delta.attachmentsRemoved.isEmpty { Text(L10n.tr("Törölt melléklet: %@", delta.attachmentsRemoved.joined(separator: ", "))).font(.caption) }
            DiffView(rows: Self.compact(delta.lines))
            if !isCurrent {
                HStack {
                    Button("Új jegyzetként") { app.createNote(from: revision, basedOn: noteID) }
                        .help("Biztonságos: új jegyzet készül ebből a verzióból, ez a jegyzet nem változik.")
                    Button("Visszaállítás…", role: .destructive) { confirmingRestore = true }
                        .help("Ennek a jegyzetnek a tartalma erre a verzióra cserélődik.")
                }
                .controlSize(.small)
            }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 1)
            .background(color.opacity(0.2), in: .capsule).foregroundStyle(color)
    }

    /// Keeps changed lines with two lines of context and folds long unchanged stretches.
    static func compact(_ lines: [DiffLine]) -> [DiffRow] {
        let context = 2
        var keep = [Bool](repeating: false, count: lines.count)
        for (index, line) in lines.enumerated() where line.kind != .same {
            for neighbor in max(0, index - context)...min(lines.count - 1, index + context) { keep[neighbor] = true }
        }
        var rows: [DiffRow] = []
        var skipped = 0
        for (index, line) in lines.enumerated() {
            if keep[index] {
                if skipped > 0 { rows.append(.skipped(index, skipped)); skipped = 0 }
                rows.append(.line(index, line))
            } else {
                skipped += 1
            }
        }
        if skipped > 0 { rows.append(.skipped(lines.count, skipped)) }
        return rows.count > 200 ? Array(rows.prefix(200)) : rows
    }
}

private struct DiffView: View {
    let rows: [DiffRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                Text("Nincs szöveges változás.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                switch row {
                case .line(_, let line): lineView(line)
                case .skipped(_, let count):
                    Text(L10n.tr("… %lld változatlan sor", count)).font(.caption2).foregroundStyle(.tertiary).padding(.vertical, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 6))
    }

    private func lineView(_ line: DiffLine) -> some View {
        let (marker, color): (String, Color) = switch line.kind {
        case .same: (" ", .clear)
        case .added: ("+", .green)
        case .removed: ("−", .red)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(marker).foregroundStyle(color == .clear ? .secondary : color)
            Text(line.text.isEmpty ? " " : line.text)
                .strikethrough(line.kind == .removed, color: .red.opacity(0.6))
                .foregroundStyle(line.kind == .same ? .secondary : .primary)
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.horizontal, 6).padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.14))
    }
}
