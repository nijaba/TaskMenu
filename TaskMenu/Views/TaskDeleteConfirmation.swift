import AppKit

/// The question before tasks are deleted: the same words from a row's menu,
/// the Delete key, the selection bar and the editor.
@MainActor
enum TaskDeleteConfirmation {
    typealias Ask = (_ tasks: [TaskItem], _ completion: @escaping @MainActor (Bool) -> Void) -> Void

    static func message(for tasks: [TaskItem]) -> String {
        guard tasks.count == 1, let task = tasks.first else { return "Delete \(tasks.count) tasks?" }
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Delete this task?" : "Delete “\(title)”?"
    }

    static func details(for tasks: [TaskItem]) -> String {
        tasks.count == 1
            ? "The task and its subtasks will be deleted."
            : "These tasks and their subtasks will be deleted."
    }

    static func alert(for tasks: [TaskItem]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = message(for: tasks)
        alert.informativeText = details(for: tasks)
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    /// A sheet on `window`, which can be the popover's. Anything but Delete,
    /// such as the popover closing under it, keeps the tasks.
    static func ask(
        about tasks: [TaskItem],
        in window: NSWindow?,
        completion: @escaping @MainActor (Bool) -> Void
    ) {
        let alert = alert(for: tasks)
        guard let window else {
            completion(alert.runModal() == .alertFirstButtonReturn)
            return
        }
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                completion(response == .alertFirstButtonReturn)
            }
        }
    }
}
