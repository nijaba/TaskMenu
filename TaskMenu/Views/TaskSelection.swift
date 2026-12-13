import AppKit

/// Rules for the task list's multi-selection in the resizable window.
enum TaskSelectionRules {
    /// A plain click opens the task; ⌘- and ⇧-clicks, and clicks while
    /// several tasks are selected, only change the selection.
    static func opensOnClick(modifiers: NSEvent.ModifierFlags, selectedCount: Int) -> Bool {
        modifiers.intersection([.command, .shift]).isEmpty && selectedCount <= 1
    }

    /// Space and the bulk toggle: mark everything done unless all of it
    /// already is.
    static func completionTarget(for tasks: [TaskItem]) -> Bool {
        !tasks.allSatisfy(\.isCompleted)
    }
}
