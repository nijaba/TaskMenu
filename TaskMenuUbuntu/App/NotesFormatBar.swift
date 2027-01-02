import Adwaita
import CAdwaita

/// The buttons that write Markdown. As on the Mac a wide editor has one for
/// each common format and a narrow one Bold, Italic and Checklist; the "Aa"
/// menu has the others, and all of them in a tiny window.
@MainActor
final class NotesFormatBar {
    private struct Format {
        enum Room { case always, whenWide, never }

        let name: String
        var keys: String?
        let icon: Icon
        let kind: TaskDetailNotesFormat
        let room: Room

        enum Icon { case icon(String), text(String), none }
    }

    /// In the Mac's order.
    private static let formats = [
        Format(name: "Bold", keys: "Ctrl+B", icon: .text("<b>B</b>"), kind: .bold, room: .always),
        Format(name: "Italic", keys: "Ctrl+I", icon: .text("<i>I</i>"), kind: .italic, room: .always),
        Format(name: "Heading", icon: .text("<b>H</b>"), kind: .line(.heading), room: .whenWide),
        Format(name: "Bullet List", icon: .icon("view-list-bullet-symbolic"), kind: .line(.bullet), room: .whenWide),
        Format(name: "Checklist", icon: .icon("checkbox-checked-symbolic"), kind: .line(.checklist), room: .always),
        Format(name: "Link", keys: "Ctrl+K", icon: .icon("insert-link-symbolic"), kind: .link, room: .whenWide),
        Format(name: "Code", icon: .text("<tt>&lt;/&gt;</tt>"), kind: .code, room: .whenWide),
        Format(name: "Numbered List", icon: .none, kind: .line(.numbered), room: .never),
        Format(name: "Quote", icon: .none, kind: .line(.quote), room: .never),
        Format(name: "Strikethrough", keys: "Ctrl+Shift+X", icon: .none, kind: .strikethrough, room: .never),
    ]
    private static let spacing = 2

    /// Never needs more width than "Aa": what has no room is hidden.
    let widget = ScrolledWindow().hexpand()
    private let line = Box(orientation: .horizontal, spacing: NotesFormatBar.spacing).halign(.end)
    private let more = Button(label: "Aa").cssClass(.flat)
    private var buttons: [(button: Button, format: Format)] = []
    private var width = 0
    private let apply: @MainActor (TaskDetailNotesFormat) -> Void

    init(apply: @escaping @MainActor (TaskDetailNotesFormat) -> Void) {
        self.apply = apply
        for format in Self.formats {
            guard let button = makeButton(format) else { continue }
            buttons.append((button, format))
            line.append(button)
        }
        more.addCSSClass("format-button")
        more.tooltipText = "More formatting"
        // The text keeps the focus, and with it the selection.
        gtk_widget_set_focus_on_click(more.widgetPointer, 0)
        more.onClicked { [weak self] in self?.openMenu() }
        line.append(more)
        widget.child = line
        widget.setPolicy(horizontal: .external, vertical: .never)
        widget.onSizeAllocate { [weak self] width, _ in
            // Not inside GTK's layout pass.
            Task { @MainActor in self?.fit(width) }
        }
    }

    private func makeButton(_ format: Format) -> Button? {
        let button = Button().cssClass(.flat)
        switch format.icon {
        case .icon(let name):
            button.child = Image(icon: .custom(name))
        case .text(let markup):
            let label = Label("")
            label.markup = markup
            button.child = label
        case .none:
            return nil
        }
        button.tooltipText = format.keys.map { "\(format.name) (\($0))" } ?? format.name
        button.setAccessibleLabel(format.name)
        button.addCSSClass("format-button")
        gtk_widget_set_focus_on_click(button.widgetPointer, 0)
        button.onClicked { [weak self] in self?.apply(format.kind) }
        return button
    }

    private func fit(_ width: Int) {
        guard width != self.width, width > 0 else { return }
        self.width = width
        let sets: [[Format.Room]] = [[.always, .whenWide], [.always], []]
        let shown = sets.first { set in
            let all = buttons.filter { set.contains($0.format.room) }.map(\.button) + [more]
            return all.reduce(-Self.spacing) { $0 + Self.width(of: $1) + Self.spacing } <= width
        } ?? []
        for (button, format) in buttons { button.visible = shown.contains(format.room) }
    }

    /// Also of a hidden button, which GTK itself measures as nothing.
    private static func width(of button: Button) -> Int {
        let isVisible = button.visible
        button.visible = true
        defer { button.visible = isVisible }
        var width: CInt = 0
        gtk_widget_measure(button.widgetPointer, GTK_ORIENTATION_HORIZONTAL, -1, nil, &width, nil, nil)
        return Int(width)
    }

    /// What has no button now.
    private func openMenu() {
        let menu = MenuPopover()
        let shown = buttons.filter(\.button.visible).map(\.format.name)
        for format in Self.formats where !shown.contains(format.name) {
            menu.item(format.keys.map { "\(format.name) (\($0))" } ?? format.name) { [weak self] in
                self?.apply(format.kind)
            }
        }
        menu.open(from: more)
    }
}
