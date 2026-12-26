import Foundation
import Testing
@testable import QuantumNotesCore

@Suite struct NoteTasksTests {
    private let body = """
    # Plan

    - [ ] Send the budget
    - [x] Book the trip
    * [X] Capital X counts as done
    + [ ] Plus bullet
      - [ ] Indented subtask
    - [] not a task
    - [ ]no space after the box
    - [ ]
    Text - [ ] in the middle
    ```
    - [ ] inside a code block
    ```
    1. [ ] numbered lists are not tasks
    - [ ] Last one
    """

    @Test func findsOpenAndDoneTasksWithTheirLines() {
        let note = Note(title: "t", body: body)
        let tasks = NoteTasks.tasks(in: note)
        #expect(tasks.map(\.text) == ["Send the budget", "Book the trip", "Capital X counts as done", "Plus bullet", "Indented subtask", "", "Last one"])
        #expect(tasks.map(\.isDone) == [false, true, true, false, false, false, false])
        #expect(tasks.map(\.line) == [2, 3, 4, 5, 6, 9, 15])
        #expect(NoteTasks.openCount(in: note) == 5)
        #expect(tasks[0].id == "\(note.id.uuidString)#2")
    }

    @Test func aggregatesAcrossNotesAndFiltersDone() {
        let a = Note(title: "a", body: "- [ ] one\n- [x] two")
        let b = Note(title: "b", body: "- [ ] three")
        #expect(NoteTasks.tasks(in: [a, b]).map(\.text) == ["one", "three"])
        #expect(NoteTasks.tasks(in: [a, b], includeDone: true).map(\.text) == ["one", "two", "three"])
        #expect(NoteTasks.tasks(in: [Note(title: "c", body: "no tasks here")]).isEmpty)
    }

    @Test func togglingChangesOnlyTheBox() {
        let original = "intro\n- [ ] first\n  * [x] second  \nend"
        #expect(NoteTasks.setDone(true, atLine: 1, in: original) == "intro\n- [x] first\n  * [x] second  \nend")
        #expect(NoteTasks.setDone(false, atLine: 2, in: original) == "intro\n- [ ] first\n  * [ ] second  \nend")
        #expect(NoteTasks.setDone(false, atLine: 1, in: original) == nil, "already open")
        #expect(NoteTasks.setDone(true, atLine: 0, in: original) == nil, "not a task")
        #expect(NoteTasks.setDone(true, atLine: 9, in: original) == nil, "out of range")
    }

    @Test func toggleRoundTripKeepsTheBodyIdenticalExceptCapitalX() {
        let note = Note(title: "t", body: body)
        let normalized = body.replacingOccurrences(of: "[X]", with: "[x]")
        for task in NoteTasks.tasks(in: note) {
            let flipped = NoteTasks.setDone(!task.isDone, atLine: task.line, in: note.body)
            #expect(flipped != nil && flipped != note.body)
            let restored = NoteTasks.setDone(task.isDone, atLine: task.line, in: flipped ?? "")
            let before = note.body.components(separatedBy: "\n")
            let after = (restored ?? "").components(separatedBy: "\n")
            #expect(before.count == after.count)
            for (index, line) in before.enumerated() {
                let expected = index == task.line ? line.replacingOccurrences(of: "[X]", with: "[x]") : line
                #expect(after[index] == expected)
            }
            #expect(normalized.components(separatedBy: "\n").count == (restored ?? "").components(separatedBy: "\n").count)
        }
    }
}
