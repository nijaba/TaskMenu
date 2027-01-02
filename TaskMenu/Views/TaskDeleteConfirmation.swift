import Foundation

/// The question before tasks are deleted: the same words from a row's menu,
/// the Delete key, the selection bar and the editor's trash button.
@MainActor
enum TaskDeleteConfirmation {
    typealias Ask = (_ tasks: [TaskItem], _ completion: @escaping @MainActor (Bool) -> Void) -> Void

    /// `subtaskCount` counts the subtasks that go with the tasks, without
    /// those that are among them.
    static func alert(for tasks: [TaskItem], subtaskCount: Int) -> InAppAlert {
        if tasks.count == 1, let task = tasks.first {
            return TaskDetailEditing.deleteAlert(
                title: task.title.trimmingCharacters(in: .whitespacesAndNewlines),
                subtaskCount: subtaskCount
            )
        }
        let subtasks = switch subtaskCount {
        case 0: ""
        case 1: "Their subtask will be deleted too. "
        default: "Their \(subtaskCount) subtasks will be deleted too. "
        }
        return InAppAlert(
            icon: .warning,
            title: "Delete \(tasks.count) tasks?",
            message: subtasks + "This can't be undone.",
            buttons: [.cancel, InAppAlert.Button(title: "Delete", role: .destructive)]
        )
    }

    /// Asks on the card of the popover or window that draws `alerts`.
    /// Anything but Delete, such as the popover closing, keeps the tasks.
    static func ask(
        about tasks: [TaskItem],
        subtaskCount: Int,
        alerts: AlertService,
        completion: @escaping @MainActor (Bool) -> Void
    ) {
        alerts.present(alert(for: tasks, subtaskCount: subtaskCount)) { button in
            completion(button.role == .destructive)
        }
    }
}
