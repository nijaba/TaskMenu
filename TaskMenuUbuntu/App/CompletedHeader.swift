import Adwaita
import CAdwaita

/// "Completed · 3" over the finished tasks, with an arrow that shows and
/// hides them.
@MainActor
final class CompletedHeader {
    let widget = Box(orientation: .vertical, spacing: 2)
    private let button = Button().cssClass(.flat).halign(.start)
    private let arrow = Image(icon: .custom("pan-end-symbolic"))
    private let title = Label("").cssClass(.caption)

    init(onToggle: @escaping @MainActor () -> Void) {
        let line = Box(orientation: .horizontal, spacing: 8)
        line.appendAll([arrow, title])
        button.child = line
        button.addCSSClass("completed-header")
        button.addCSSClass(.dimLabel)
        button.onClicked(onToggle)
        widget.appendAll([Separator(orientation: .horizontal), button])
        widget.marginStart = 4
        widget.marginEnd = 10
        widget.marginTop = 6
    }

    /// A search shows them in any case, so there is nothing to toggle.
    func show(count: Int, isExpanded: Bool, isSearching: Bool) {
        title.text = "Completed · \(count)"
        arrow.iconName = isExpanded ? "pan-down-symbolic" : "pan-end-symbolic"
        button.canTarget = !isSearching
        gtk_widget_set_focusable(button.widgetPointer, isSearching ? 0 : 1)
        button.setAccessibleLabel(
            "\(count) completed \(count == 1 ? "task" : "tasks"), \(isExpanded ? "shown" : "hidden")"
        )
    }
}
