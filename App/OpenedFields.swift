import Foundation

/// The open task's fields as Escape puts them back: as they were when it was
/// opened, with what came from elsewhere since.
struct OpenedFields: Equatable {
    private(set) var title: String
    private(set) var notes: String
    private(set) var dueDate: Date?
    private(set) var deadline: Date?

    init(_ task: TaskItem) {
        title = task.title
        notes = task.notes ?? ""
        dueDate = task.dueDate
        deadline = task.deadlineDate
    }

    /// `old`, with what was saved here, became `new` by a refresh.
    mutating func follow(from old: TaskItem, to new: TaskItem) {
        let (old, new) = (Self(old), Self(new))
        // Google can trim what was saved here, which is no change from elsewhere.
        if !Self.isSame(new.title, old.title) { title = new.title }
        if !Self.isSame(new.notes, old.notes) { notes = new.notes }
        if !Self.isSame(new.dueDate, old.dueDate) { dueDate = new.dueDate }
        if !Self.isSame(new.deadline, old.deadline) { deadline = new.deadline }
    }

    @MainActor
    func differs(from editor: TaskEditor) -> Bool {
        !Self.isSame(editor.title, title) || editor.notes != notes
            || !Self.isSame(editor.dueDate, dueDate) || !Self.isSame(editor.deadline, deadline)
    }

    /// Also undoes what was saved already, as when a field was left.
    @MainActor
    func restore(_ editor: TaskEditor, in state: AppState) {
        editor.title = title
        editor.notes = notes
        editor.dueDate = dueDate
        editor.deadline = deadline
        editor.save(in: state)
    }

    private static func isSame(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines) == b.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Dates are days.
    private static func isSame(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return Calendar.current.isDate(a, inSameDayAs: b)
    }
}
