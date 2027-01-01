import Adwaita

/// The day or the list over the tasks that follow it in a fixed view.
@MainActor
final class HeadingRow {
    let row = SlidingRow()
    private let badge = AccountBadge(iconName: nil, colorHex: nil, size: 14)
    private let title = Label("").cssClass(.captionHeading).cssClass(.dimLabel)

    init() {
        let line = Box(orientation: .horizontal, spacing: 6)
        line.appendAll([badge.widget, title])
        line.marginStart = 8
        line.marginEnd = 10
        line.marginTop = 10
        line.marginBottom = 2
        title.ellipsize = .end
        title.xalign = 0
        row.child = line
        row.widget.selectable = false
        row.widget.activatable = false
        gtk_widget_set_focusable(row.widget.widgetPointer, 0)
    }

    func update(_ text: String, accountIcon: String?, accountColor: String?) {
        title.text = text
        title.tooltipText = text
        badge.widget.visible = accountColor != nil
        badge.show(iconName: accountIcon, colorHex: accountColor)
    }
}
