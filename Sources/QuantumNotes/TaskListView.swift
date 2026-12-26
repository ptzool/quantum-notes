import QuantumNotesCore
import SwiftUI

/// Every `- [ ]` item of all live notes in one list, grouped by note.
struct TaskListView: View {
    @EnvironmentObject private var app: AppState
    @LocalState private var showDone = false

    var body: some View {
        let groups = app.taskGroups(includeDone: showDone)
        List {
            Toggle("Kész feladatok mutatása", isOn: $showDone)
                .toggleStyle(.checkbox)
                .selectionDisabled()
            ForEach(groups, id: \.note.id) { group in
                Section {
                    ForEach(group.tasks) { task in
                        TaskRow(task: task)
                    }
                } header: {
                    Button { app.openNote(group.note.id) } label: {
                        Text(group.note.displayTitle).font(.headline)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .overlay {
            if groups.isEmpty {
                ContentUnavailableView(
                    L10n.tr("Nincs nyitott feladat"), systemImage: "checkmark.circle",
                    description: Text("A „- [ ] teendő” sorok itt gyűlnek össze az összes jegyzetből."))
            }
        }
    }
}

private struct TaskRow: View {
    @EnvironmentObject private var app: AppState
    let task: NoteTask

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Button { app.setTask(task, done: !task.isDone) } label: {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
            }
            .buttonStyle(.plain)
            .help(task.isDone ? L10n.tr("Újranyitás") : L10n.tr("Kész"))
            Text(task.text.isEmpty ? L10n.tr("(üres feladat)") : task.text)
                .strikethrough(task.isDone)
                .foregroundStyle(task.isDone ? .secondary : .primary)
            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture { app.openTask(task) }
    }
}
