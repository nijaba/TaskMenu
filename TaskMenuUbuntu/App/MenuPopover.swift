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

    func header(_ title: String) {
        let label = Label(title).halign(.start).cssClass(.captionHeading).cssClass(.dimLabel)
        label.setMargins(6)
        label.ellipsize = .end
        box.append(label)
    }

    func separator() { box.append(Separator(orientation: .horizontal)) }

    /// `isChecked` nil: an item without a check mark.
    func item(_ title: String, isChecked: Bool? = nil, isEnabled: Bool = true, action: @escaping @MainActor () -> Void) {
        let label = Label(title).halign(.start).hexpand()
        label.ellipsize = .end
        label.maxWidthChars = 40
        let content = Box(orientation: .horizontal, spacing: 8)
        if let isChecked {
            content.append(Image(icon: .custom("object-select-symbolic")).opacity(isChecked ? 1 : 0))
        }
        content.append(label)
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
