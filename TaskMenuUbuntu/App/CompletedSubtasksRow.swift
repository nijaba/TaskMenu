import Adwaita

/// "Completed · 3" under a task's open subtasks: shows and hides the
/// completed ones.
@MainActor
final class CompletedSubtasksRow {
    let row = SlidingRow()
    private let arrow = Image(icon: .custom("pan-end-symbolic"))
    private let title = Label("").cssClass(.caption)
    private let button = Button().cssClass(.flat).cssClass(.dimLabel).halign(.start)

    init(onToggle: @escaping @MainActor () -> Void) {
        let content = Box(orientation: .horizontal, spacing: 4)
        content.appendAll([arrow, title])
        button.child = content
        button.addCSSClass("completed-subtasks")
        button.onClicked(onToggle)
        row.child = button
        row.widget.selectable = false
        row.widget.activatable = false
    }

    func update(count: Int, isOpen: Bool, isPastIcon: Bool) {
        button.marginStart = 28 + (isPastIcon ? TaskRowWidget.iconWidth : 0)
        title.text = "Completed · \(count)"
        arrow.iconName = isOpen ? "pan-down-symbolic" : "pan-end-symbolic"
        button.setAccessibleLabel(isOpen ? "Hide completed subtasks" : "Show \(count) completed subtasks")
    }
}
