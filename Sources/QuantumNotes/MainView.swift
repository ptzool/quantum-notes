import QuantumNotesCore
import SwiftUI

private enum NamePrompt: Identifiable {
    case newFolder(parent: UUID?)
    case rename(UUID, current: String)
    case style(UUID)

    var id: String {
        switch self {
        case .newFolder(let parent): "new-\(parent?.uuidString ?? "root")"
        case .rename(let id, _): "rename-\(id.uuidString)"
        case .style(let id): "style-\(id.uuidString)"
        }
    }
}

struct MainView: View {
    @EnvironmentObject private var app: AppState
    @LocalState private var prompt: NamePrompt?
    @LocalState private var confirmingAccept = false

    var body: some View {
        NavigationSplitView {
            SidebarView(prompt: $prompt)
                .navigationSplitViewColumnWidth(min: 190, ideal: 220)
        } content: {
            Group {
                if app.selection == .tasks { TaskListView() } else { NoteListView() }
            }
                .navigationSplitViewColumnWidth(min: 260, ideal: 300)
        } detail: {
            if let id = app.selectedNoteID, app.notes[id] != nil {
                NoteEditorView(noteID: id).id(id)
            } else {
                ContentUnavailableView("Nincs kiválasztott jegyzet", systemImage: "note.text", description: Text("Válassz egy jegyzetet, vagy hozz létre újat (⌘N)."))
            }
        }
        .searchable(text: $app.searchText, placement: .toolbar, prompt: "Keresés a jegyzetekben")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { app.goBack() } label: { Label("Vissza", systemImage: "chevron.backward") }
                    .disabled(app.backStack.isEmpty)
                    .help("Vissza az előző jegyzethez")
            }
            ToolbarItem {
                Menu {
                    ForEach(app.templates) { template in
                        Button(template.name) { app.createNote(from: template) }
                    }
                    Divider()
                    Button("Mai napi jegyzet") { app.openDailyNote() }
                } label: {
                    Label("Új jegyzet", systemImage: "square.and.pencil")
                } primaryAction: {
                    app.createNote()
                }
                .help("Új jegyzet (⌘N) – a nyíl a sablonokat és a napi jegyzetet mutatja")
            }
            ToolbarItem {
                Menu {
                    Picker("Rendezés", selection: $app.sortKey) {
                        ForEach(NoteSortKey.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                    if app.sortKey == .manual {
                        Text("Húzd a jegyzeteket a kívánt helyre a listában.")
                    } else {
                        Divider()
                        Picker("Irány", selection: $app.sortAscending) {
                            Text(app.sortKey == .title ? L10n.tr("A → Z") : L10n.tr("Régebbi elöl")).tag(true)
                            Text(app.sortKey == .title ? L10n.tr("Z → A") : L10n.tr("Újabb elöl")).tag(false)
                        }
                        .pickerStyle(.inline)
                    }
                    if !app.searchText.isEmpty {
                        Text("Keresés közben a találati sorrend érvényes.")
                    }
                } label: {
                    Label("Rendezés", systemImage: "arrow.up.arrow.down")
                }
                .help("Jegyzetek rendezése")
            }
            ToolbarItem {
                Button { prompt = .newFolder(parent: selectedFolderID) } label: {
                    Label("Új mappa", systemImage: "folder.badge.plus")
                }
                .help(selectedFolderID == nil ? L10n.tr("Új mappa") : L10n.tr("Új almappa a kijelölt mappában"))
            }
            ToolbarItem {
                Button { app.showGraph = true } label: { Label("Kapcsolati gráf", systemImage: "point.3.connected.trianglepath.dotted") }
                    .help("Kapcsolati gráf (⇧⌘G)")
            }
            ToolbarItem {
                Toggle(isOn: $app.showHistory) { Label("Előzmények", systemImage: "clock.arrow.circlepath") }
                    .help("A jegyzet előzményeinek megjelenítése oldalt")
            }
            ToolbarItem { Button { app.lock() } label: { Label("Zárolás", systemImage: "lock") } }
        }
        .sheet(isPresented: $app.showGraph) { GraphView() }
        .sheet(item: $prompt) { prompt in
            if case .style(let id) = prompt {
                FolderStyleSheet(folderID: id)
            } else {
                NamePromptSheet(prompt: prompt)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                integrityBanner
                unreadableBanner
            }
        }
    }

    private var selectedFolderID: UUID? {
        if case .folder(let id) = app.selection { id } else { nil }
    }

    @ViewBuilder private var integrityBanner: some View {
        if !app.integrityIssues.isEmpty {
            HStack {
                Label(L10n.tr("Integritási figyelmeztetés: %lld eltérés a széf aláírt jegyzékétől (visszacserélt vagy törölt fájl lehetséges).", app.integrityIssues.count), systemImage: "exclamationmark.shield")
                Spacer()
                Button("Részletek…") { confirmingAccept = true }
            }
            .font(.caption).padding(6).background(.red.opacity(0.2))
            .confirmationDialog("Integritási eltérések", isPresented: $confirmingAccept) {
                Button("Elfogadom az aktuális állapotot", role: .destructive) { app.acceptIntegrityState() }
                Button("Mégse", role: .cancel) {}
            } message: {
                Text(app.integrityIssues.prefix(6).map(\.description).joined(separator: "\n")
                    + (app.integrityIssues.count > 6 ? "\n…" : ""))
            }
        }
    }

    @ViewBuilder private var unreadableBanner: some View {
        if app.unreadableCount > 0 {
            Label(L10n.tr("%lld fájl nem olvasható (sérült vagy más kulccsal titkosított).", app.unreadableCount), systemImage: "exclamationmark.triangle")
                .font(.caption).padding(6).frame(maxWidth: .infinity).background(.yellow.opacity(0.25))
        }
    }
}

private struct SidebarView: View {
    @EnvironmentObject private var app: AppState
    @Binding var prompt: NamePrompt?
    @LocalState private var tagToDelete: (tag: String, count: Int)?

    var body: some View {
        List(selection: $app.selection) {
            Section("Jegyzetek") {
                Label("Összes", systemImage: "tray.full")
                    .badge(app.liveNotes.count)
                    .tag(SidebarSelection.all)
                Label("Teendők", systemImage: "checklist")
                    .badge(app.openTaskCount)
                    .tag(SidebarSelection.tasks)
                Label("Mappa nélkül", systemImage: "tray")
                    .badge(app.unfiledNoteCount)
                    .tag(SidebarSelection.unfiled)
                TrashRow()
                    .tag(SidebarSelection.trash)
            }
            Section {
                let counts = app.folderNoteCounts
                ForEach(app.visibleFolderRows, id: \.folder.id) { row in
                    FolderRow(row: row, noteCount: counts[row.folder.id] ?? 0, prompt: $prompt)
                        .tag(SidebarSelection.folder(row.folder.id))
                }
            } header: {
                HStack {
                    Text("Mappák")
                    Spacer()
                    Button { prompt = .newFolder(parent: nil) } label: { Image(systemName: "plus") }
                        .buttonStyle(.plain)
                        .help("Új mappa")
                }
            }
            Section("Címkék") {
                ForEach(app.tagCounts, id: \.tag) { item in
                    Label("\(item.tag)  \(item.count)", systemImage: "tag")
                        .tag(SidebarSelection.tag(item.tag))
                        .contextMenu {
                            Button("Címke törlése…", role: .destructive) { tagToDelete = item }
                        }
                }
            }
        }
        .confirmationDialog(
            L10n.tr("Törlöd a(z) #%@ címkét?", tagToDelete?.tag ?? ""),
            isPresented: Binding(get: { tagToDelete != nil }, set: { if !$0 { tagToDelete = nil } }),
            presenting: tagToDelete
        ) { item in
            Button("Törlés mindenhonnan", role: .destructive) { app.deleteTag(item.tag) }
        } message: { item in
            Text(L10n.tr("A címke %lld jegyzetről lekerül. A jegyzetek megmaradnak.", item.count))
        }
    }
}

private struct FolderRow: View {
    @EnvironmentObject private var app: AppState
    let row: (folder: Folder, depth: Int, hasChildren: Bool)
    /// Notes in this folder and its subfolders.
    let noteCount: Int
    @Binding var prompt: NamePrompt?
    @LocalState private var hovering = false
    @LocalState private var dropTargeted = false
    @LocalState private var confirmingDelete = false

    var body: some View {
        HStack(spacing: 4) {
            if row.hasChildren {
                Button { app.toggleFolder(row.folder.id) } label: {
                    Image(systemName: app.collapsedFolders.contains(row.folder.id) ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9, weight: .bold)).frame(width: 12)
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 12, height: 1)
            }
            Label {
                Text(row.folder.name)
            } icon: {
                Image(systemName: row.folder.icon ?? "folder").foregroundStyle(folderColor(row.folder.color))
            }
            Spacer()
            if row.folder.level > 0 { LevelBadge(level: row.folder.level) }
            if noteCount > 0 {
                Text(noteCount, format: .number)
                    .font(.callout).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help(L10n.tr("%lld jegyzet ebben a mappában és az almappáiban", noteCount))
            }
            if hovering {
                Button { prompt = .newFolder(parent: row.folder.id) } label: { Image(systemName: "plus") }
                    .buttonStyle(.plain)
                    .help("Új almappa")
            }
        }
        .padding(.leading, CGFloat(row.depth) * 14)
        .background(dropTargeted ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 4))
        .onHover { hovering = $0 }
        .dropDestination(for: String.self) { items, _ in
            for item in items {
                guard let id = UUID(uuidString: item) else { continue }
                if app.notes[id] != nil { app.moveNote(id, to: row.folder.id) }
                if app.folders[id] != nil { app.moveFolder(id, to: row.folder.id) }
            }
            return true
        } isTargeted: { dropTargeted = $0 }
        .draggable(row.folder.id.uuidString)
        .contextMenu {
            Button("Új almappa…") { prompt = .newFolder(parent: row.folder.id) }
            Button("Átnevezés…") { prompt = .rename(row.folder.id, current: row.folder.name) }
            Button("Ikon és szint…") { prompt = .style(row.folder.id) }
            Menu("Áthelyezés") {
                Button("Legfelső szintre") { app.moveFolder(row.folder.id, to: nil) }
                    .disabled(row.folder.parentID == nil)
                ForEach(app.folderRows.filter { !app.folderSubtree(row.folder.id).contains($0.folder.id) }, id: \.folder.id) { target in
                    Button(String(repeating: "  ", count: target.depth) + target.folder.name) {
                        app.moveFolder(row.folder.id, to: target.folder.id)
                    }
                    .disabled(row.folder.parentID == target.folder.id)
                }
            }
            Divider()
            Button("Áthelyezés a kukába…", role: .destructive) { confirmingDelete = true }
        }
        .confirmationDialog(
            L10n.tr("Áthelyezed a kukába a(z) „%@” mappát?", row.folder.name), isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Áthelyezés a kukába", role: .destructive) { app.deleteFolder(row.folder.id) }
            Button("Mégse", role: .cancel) {}
        } message: {
            Text(L10n.tr("%lld jegyzet és %lld almappa kerül a kukába. Egy jegyzet visszaállításakor a mappái is visszaállnak.",
                         noteCount, max(app.folderSubtree(row.folder.id).count - 1, 0)))
        }
    }
}

/// Sidebar entry for the trash. Notes dropped on it are moved to the trash.
private struct TrashRow: View {
    @EnvironmentObject private var app: AppState
    @LocalState private var dropTargeted = false
    @LocalState private var confirmingEmpty = false

    var body: some View {
        Label("Kuka", systemImage: app.trashCount > 0 ? "trash.fill" : "trash")
            .badge(app.trashCount)
            .background(dropTargeted ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 4))
            .dropDestination(for: String.self) { items, _ in
                let ids = items.compactMap(UUID.init(uuidString:)).filter { app.notes[$0]?.isTrashed == false }
                ids.forEach(app.moveToTrash)
                return !ids.isEmpty
            } isTargeted: { dropTargeted = $0 }
            .contextMenu {
                Button("Kuka ürítése…", role: .destructive) { confirmingEmpty = true }
                    .disabled(app.trashCount == 0)
            }
            .confirmationDialog("Kiüríted a kukát?", isPresented: $confirmingEmpty) {
                Button("Kuka ürítése", role: .destructive) { app.emptyTrash() }
            } message: {
                Text(L10n.tr("%lld jegyzet és a mellékleteik véglegesen törlődnek.", app.trashCount))
            }
    }
}

private struct NoteRowView: View {
    @EnvironmentObject private var app: AppState
    let note: Note
    let requestDelete: () -> Void
    @LocalState private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(note.displayTitle).font(.headline).lineLimit(1)
            Text(note.body.isEmpty ? L10n.tr("Üres jegyzet") : NotePreview.summary(of: note.body))
                .font(.callout).foregroundStyle(.secondary).lineLimit(2)
            HStack(spacing: 6) {
                if let deletedAt = note.deletedAt {
                    Label(L10n.tr("Törölve: %@", deletedAt.formatted(.dateTime.year().month().day().hour().minute())), systemImage: "trash")
                    if let folder = app.folderName(of: note) { Label(folder, systemImage: "folder") }
                } else {
                    Text(note.modifiedAt, format: .dateTime.year().month().day().hour().minute())
                }
                if !note.attachments.isEmpty { Image(systemName: "paperclip") }
                ForEach(note.tags.prefix(3), id: \.self) { Text("#\($0)") }
            }
            .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            if dropTargeted { Rectangle().fill(Color.accentColor).frame(height: 2).offset(y: -3) }
        }
        .draggable(note.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard !note.isTrashed,
                  let id = items.compactMap(UUID.init(uuidString:)).first(where: { app.notes[$0] != nil }) else { return false }
            app.reorderNote(id, to: note.id)
            return true
        } isTargeted: { dropTargeted = $0 }
        .contextMenu {
            if note.isTrashed {
                Button("Visszaállítás") { app.restoreFromTrash(note.id) }
                Divider()
                Button("Végleges törlés…", role: .destructive) { requestDelete() }
            } else {
                Button("Mentés sablonként") { app.saveAsTemplate(note.id) }
                Menu("Áthelyezés") {
                    Button("Mappa nélkül") { app.moveNote(note.id, to: nil) }
                    ForEach(app.folderRows, id: \.folder.id) { row in
                        Button(row.folder.name) { app.moveNote(note.id, to: row.folder.id) }
                    }
                }
                Button("Áthelyezés a kukába", role: .destructive) { app.moveToTrash(note.id) }
            }
        }
    }
}

private struct NoteListView: View {
    @EnvironmentObject private var app: AppState
    @LocalState private var noteToDelete: Note?
    @LocalState private var confirmingEmpty = false

    var body: some View {
        List(selection: $app.selectedNoteID) {
            if app.selection == .trash, !app.visibleNotes.isEmpty {
                HStack {
                    Text(app.trashRetentionDays > 0
                         ? L10n.tr("A kukában lévő jegyzetek %lld nap után véglegesen törlődnek.", app.trashRetentionDays)
                         : L10n.tr("A kukában lévő jegyzetek az ürítésig megmaradnak."))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Kuka ürítése…", role: .destructive) { confirmingEmpty = true }
                        .controlSize(.small)
                }
                .selectionDisabled()
            }
            ForEach(app.visibleNotes) { note in
                NoteRowView(note: note) { noteToDelete = note }
                    .tag(note.id)
            }
        }
        .overlay {
            if app.visibleNotes.isEmpty {
                if app.selection == .trash, app.searchText.isEmpty {
                    ContentUnavailableView(L10n.tr("A kuka üres"), systemImage: "trash")
                } else {
                    ContentUnavailableView(app.searchText.isEmpty ? L10n.tr("Nincs jegyzet") : L10n.tr("Nincs találat"), systemImage: app.searchText.isEmpty ? "note.text" : "magnifyingglass")
                }
            }
        }
        .confirmationDialog("Biztosan véglegesen törlöd a jegyzetet?", isPresented: Binding(get: { noteToDelete != nil }, set: { if !$0 { noteToDelete = nil } }), presenting: noteToDelete) { note in
            Button("Végleges törlés", role: .destructive) { app.deleteNotePermanently(note.id) }
        } message: { note in
            Text(L10n.tr("„%@” és a mellékletei véglegesen törlődnek.", note.displayTitle))
        }
        .confirmationDialog("Kiüríted a kukát?", isPresented: $confirmingEmpty) {
            Button("Kuka ürítése", role: .destructive) { app.emptyTrash() }
        } message: {
            Text(L10n.tr("%lld jegyzet és a mellékleteik véglegesen törlődnek.", app.trashCount))
        }
        .onDeleteCommand {
            guard let id = app.selectedNoteID, let note = app.notes[id] else { return }
            if note.isTrashed { noteToDelete = note } else { app.moveToTrash(id) }
        }
    }
}

private struct NamePromptSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    let prompt: NamePrompt
    @LocalState private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            TextField("Név", text: $name).textFieldStyle(.roundedBorder).onSubmit(commit)
            HStack {
                Spacer()
                Button("Mégse") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("OK", action: commit).keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 320)
        .onAppear {
            if case .rename(_, let current) = prompt { name = current }
        }
    }

    private var title: String {
        switch prompt {
        case .newFolder: L10n.tr("Új mappa")
        case .rename: L10n.tr("Mappa átnevezése")
        case .style: L10n.tr("Mappa")
        }
    }

    private func commit() {
        switch prompt {
        case .newFolder(let parent): app.createFolder(name: name, parentID: parent)
        case .rename(let id, _): app.renameFolder(id, to: name)
        case .style: break
        }
        dismiss()
    }
}

/// Small badge showing a folder's level as dots (1 to 5).
private struct LevelBadge: View {
    let level: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<level, id: \.self) { _ in Circle().frame(width: 4, height: 4) }
        }
        .foregroundStyle(.tint)
        .help(L10n.tr("Szint: %lld", level))
    }
}

private struct FolderStyleSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    let folderID: UUID
    @LocalState private var icon: String?
    @LocalState private var level = 0
    @LocalState private var color: String?
    @LocalState private var loaded = false

    private static let icons = [
        "folder", "folder.fill", "briefcase", "house", "building.2", "cart", "creditcard", "banknote",
        "book", "books.vertical", "graduationcap", "pencil", "doc.text", "newspaper", "list.bullet.clipboard", "checklist",
        "calendar", "clock", "bell", "flag", "star", "heart", "bookmark", "tag",
        "lightbulb", "flame", "bolt", "leaf", "pawprint", "globe", "airplane", "car",
        "camera", "music.note", "film", "gamecontroller", "paintbrush", "hammer", "wrench.and.screwdriver", "gearshape",
        "lock", "key", "shield", "person", "person.2", "envelope", "phone", "cloud",
        "desktopcomputer", "chevron.left.forwardslash.chevron.right", "cpu", "externaldrive", "archivebox", "trash", "tray.full", "sparkles",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Mappa ikonja, színe és szintje").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 6), count: 8), spacing: 6) {
                ForEach(Self.icons, id: \.self) { symbol in
                    Button { icon = symbol == "folder" ? nil : symbol } label: {
                        Image(systemName: symbol).frame(width: 34, height: 30)
                            .background(isSelected(symbol) ? Color.accentColor.opacity(0.3) : .clear, in: .rect(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help(symbol)
                }
            }
            HStack(spacing: 8) {
                ForEach(FolderColor.names, id: \.self) { name in
                    Button { color = name } label: {
                        Circle().fill(folderColor(name)).frame(width: 20, height: 20)
                            .overlay { if color == name { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                    }
                    .buttonStyle(.plain)
                    .help(name)
                }
                Button { color = nil } label: { Image(systemName: "nosign") }
                    .buttonStyle(.plain)
                    .help("Alapértelmezett szín")
            }
            Picker("Szint", selection: $level) {
                Text("Nincs").tag(0)
                ForEach(1...Folder.maxLevel, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            Text("A magasabb szintű mappák előrébb kerülnek az azonos szinten lévő mappák között.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Mégse") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Mentés") {
                    app.setFolderStyle(folderID, icon: icon, color: color, level: level)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            guard !loaded, let folder = app.folders[folderID] else { return }
            icon = folder.icon
            color = folder.color
            level = folder.level
            loaded = true
        }
    }

    private func isSelected(_ symbol: String) -> Bool { (icon ?? "folder") == symbol }
}

/// Maps a stored palette name to a color; unknown or missing names use the accent color.
func folderColor(_ name: String?) -> Color {
    switch name {
    case "red": .red
    case "orange": .orange
    case "yellow": .yellow
    case "green": .green
    case "mint": .mint
    case "teal": .teal
    case "blue": .blue
    case "indigo": .indigo
    case "purple": .purple
    case "pink": .pink
    case "brown": .brown
    case "gray": .gray
    default: .accentColor
    }
}
