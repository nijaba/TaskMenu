import Adwaita
import Foundation

/// The row under a task that adds subtasks, as on the Mac: Return adds one
/// and stays for the next, Return without text and Escape close it. Escape
/// asks first when something is typed.
@MainActor
final class SubtaskField {
    let row = SlidingRow()
    private let content = Box(orientation: .horizontal, spacing: 6)
    private let entry = Entry(placeholder: "Add subtask")

    /// `add` returns whether Google, or the queue, took it.
    init(add: @escaping @MainActor (String) async -> Bool, close: @escaping @MainActor () -> Void) {
        content.appendAll([Image(icon: .custom("list-add-symbolic")).cssClass(.dimLabel), entry.hexpand()])
        content.marginEnd = 10
        content.marginTop = 2
        content.marginBottom = 2
        entry.addCSSClass("subtask-field")
        entry.setAccessibleLabel("Add subtask")
        entry.onActivate { [weak entry] in
            guard let entry else { return }
            let title = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return close() }
            entry.text = ""
            Task {
                // Refused: it is still there to try again.
                if await !add(title), entry.text.isEmpty { entry.text = title }
            }
        }
        entry.addKeyboardShortcut(key: .escape) { [weak self] in
            guard let self, !typed.isEmpty else {
                close()
                return true
            }
            Task {
                let isDiscarded = await Questions.discard(
                    "Discard this new subtask?", detail: "It hasn't been added yet.", over: self.entry
                )
                if isDiscarded { close() } else { self.focus() }
            }
            return true
        }
        row.child = content
        row.widget.selectable = false
        row.widget.activatable = false
    }

    private var typed: String { entry.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What is typed, for whoever adds it now; the field is empty after.
    func takeTyped() -> String {
        defer { entry.text = "" }
        return typed
    }

    func update(isPastIcon: Bool) { content.marginStart = 46 + (isPastIcon ? TaskRowWidget.iconWidth : 0) }

    func focus() { _ = entry.grabFocus() }
}
