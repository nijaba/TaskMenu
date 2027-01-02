import Adwaita
import CAdwaita

/// A menu built when it opens, so it always shows the present lists. A submenu
/// slides in over it, as in the desktop's own menus.
@MainActor
final class MenuPopover {
    private let popover: Popover
    private let pages: Stack
    private let box = Box(orientation: .vertical)
    private var submenus: [MenuPopover] = []

    init() {
        popover = Popover()
        pages = Stack()
        pages.transitionType = GTK_STACK_TRANSITION_TYPE_SLIDE_LEFT_RIGHT
        // Each page has its own size.
        gtk_stack_set_hhomogeneous(pages.opaquePointer, 0)
        gtk_stack_set_vhomogeneous(pages.opaquePointer, 0)
        gtk_stack_set_interpolate_size(pages.opaquePointer, 1)
        pages.addNamed(page(), name: "menu")
        popover.child = pages
        popover.addCSSClass("menu")
        popover.onClosed { [weak popover] in
            // Later: the item clicked still has to run.
            Task { @MainActor in
                popover?.unparent()
                OpenPopovers.shared.remove(popover)
            }
        }
    }

    /// A submenu of `menu`.
    private init(in menu: MenuPopover, title: String) {
        (popover, pages) = (menu.popover, menu.pages)
        add(title, before: Image(icon: .custom("go-previous-symbolic")), closes: false) { [weak pages] in
            pages?.visibleChildName = "menu"
        }
        separator()
    }

    private func page() -> Widget {
        let scroll = ScrolledWindow(child: box)
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        scroll.propagateNaturalHeight = true
        scroll.propagateNaturalWidth = true
        return scroll
    }

    func submenu(_ title: String, isEnabled: Bool = true, _ fill: (MenuPopover) -> Void) {
        let submenu = MenuPopover(in: self, title: title)
        fill(submenu)
        submenus.append(submenu)
        let name = "submenu-\(submenus.count)"
        pages.addNamed(submenu.page(), name: name)
        add(title, after: [Image(icon: .custom("go-next-symbolic")).cssClass(.dimLabel)], isEnabled: isEnabled, closes: false) {
            [weak pages] in pages?.visibleChildName = name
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
    /// after the mark of a list Google does not have yet; `keys` are written as
    /// GTK does, and `note` says why an item is off.
    func item(
        _ title: String,
        isChecked: Bool? = nil,
        isEnabled: Bool = true,
        count: Int? = nil,
        isPending: Bool = false,
        keys: String? = nil,
        note: String? = nil,
        badge: AccountBadge? = nil,
        iconName: String? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        var end: [Widget] = []
        if isPending {
            let mark = Image(icon: .custom("emblem-synchronizing-symbolic")).cssClass(.dimLabel)
            mark.tooltipText = PendingEditPresentation.pendingMarkerLabel
            mark.setAccessibleLabel(PendingEditPresentation.pendingMarkerLabel)
            end.append(mark)
        }
        if let count { end.append(Label("\(count)").cssClass(.dimLabel).cssClass(.numeric)) }
        if let keys { end.append(Label(ShortcutsDialog.name(keys)).cssClass(.dimLabel).cssClass(.caption)) }
        let check = isChecked.map { Image(icon: .custom("object-select-symbolic")).opacity($0 ? 1 : 0) }
        add(title, before: check, badge: badge, iconName: iconName, after: end, isEnabled: isEnabled, note: note, action: action)
    }

    private func add(
        _ title: String, before: Widget? = nil, badge: AccountBadge? = nil, iconName: String? = nil,
        after: [Widget] = [], isEnabled: Bool = true, note: String? = nil,
        closes: Bool = true, action: @escaping @MainActor () -> Void
    ) {
        let label = Label(title).halign(.start)
        label.ellipsize = .end
        label.maxWidthChars = 40
        let texts = Box(orientation: .vertical).hexpand().valign(.center)
        texts.append(label)
        if let note { texts.append(Label(note).halign(.start).cssClass(.caption)) }
        let content = Box(orientation: .horizontal, spacing: 8)
        if let before { content.append(before) }
        if let badge { content.append(badge.widget) }
        if let iconName { content.append(Image(icon: .custom(iconName))) }
        content.append(texts)
        content.appendAll(after)
        let button = Button().cssClass(.flat).sensitive(isEnabled)
        button.child = content
        button.addCSSClass("menu-item")
        button.onClicked { [weak popover] in
            if closes { popover?.popdown() }
            action()
        }
        box.append(button)
    }

    func open(from parent: Widget, x: Int? = nil, y: Int? = nil) {
        _ = popover.present(from: parent, x: x, y: y)
        OpenPopovers.shared.add(popover)
    }
}
