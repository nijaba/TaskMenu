import Adwaita

/// A menu built when it opens, so it always shows the present lists.
@MainActor
final class MenuPopover {
    private let popover = Popover()
    private let box = Box(orientation: .vertical)

    init() {
        let scroll = ScrolledWindow(child: box)
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        scroll.propagateNaturalHeight = true
        scroll.propagateNaturalWidth = true
        popover.child = scroll
        popover.addCSSClass("menu")
        popover.onClosed { [weak popover] in
            // Later: the item clicked still has to run.
            Task { @MainActor in popover?.unparent() }
        }
    }

    func header(_ title: String, badge: AccountBadge? = nil, tooltip: String? = nil) {
        let label = Label(title).halign(.start).cssClass(.captionHeading).cssClass(.dimLabel)
        label.ellipsize = .end
        let line = Box(orientation: .horizontal, spacing: 6)
        line.setMargins(6)
        if let badge { line.append(badge.widget) }
        line.append(label)
        line.tooltipText = tooltip
        box.append(line)
    }

    func separator() { box.append(Separator(orientation: .horizontal)) }

    /// `isChecked` nil: an item without a check mark. `count` shows at its end,
    /// after the mark of a list Google does not have yet.
    func item(
        _ title: String,
        isChecked: Bool? = nil,
        isEnabled: Bool = true,
        count: Int? = nil,
        isPending: Bool = false,
        action: @escaping @MainActor () -> Void
    ) {
        let label = Label(title).halign(.start).hexpand()
        label.ellipsize = .end
        label.maxWidthChars = 40
        let content = Box(orientation: .horizontal, spacing: 8)
        if let isChecked {
            content.append(Image(icon: .custom("object-select-symbolic")).opacity(isChecked ? 1 : 0))
        }
        content.append(label)
        if isPending {
            let mark = Image(icon: .custom("emblem-synchronizing-symbolic")).cssClass(.dimLabel)
            mark.tooltipText = PendingEditPresentation.pendingMarkerLabel
            mark.setAccessibleLabel(PendingEditPresentation.pendingMarkerLabel)
            content.append(mark)
        }
        if let count { content.append(Label("\(count)").cssClass(.dimLabel).cssClass(.numeric)) }
        let button = Button().cssClass(.flat).sensitive(isEnabled)
        button.child = content
        button.addCSSClass("menu-item")
        button.onClicked { [weak popover] in
            popover?.popdown()
            action()
        }
        box.append(button)
    }

    func open(from parent: Widget, x: Int? = nil, y: Int? = nil) {
        _ = popover.present(from: parent, x: x, y: y)
    }
}
