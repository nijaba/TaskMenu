import Adwaita
import Foundation

/// The notes' View mode: Markdown drawn without its markers, with checklist
/// boxes to tick and links to open.
@MainActor
final class FormattedNotes {
    let widget: ScrolledWindow
    /// The height before it scrolls.
    static let most: CInt = 240
    private let box = Box(orientation: .vertical, spacing: 4).margins(10)
    /// Flips the box in the notes, and gives back the new notes.
    private let onToggle: @MainActor (_ boxLocation: Int) -> String?
    private var rows: [Widget] = []
    private var shown: String?

    init(onToggle: @escaping @MainActor (_ boxLocation: Int) -> String?) {
        self.onToggle = onToggle
        let scroll = ScrolledWindow(child: box).vexpand()
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        scroll.propagateNaturalHeight = true
        scroll.setContentHeight(60...Self.most)
        widget = scroll
    }

    func show(_ notes: String) {
        guard notes != shown else { return }
        shown = notes
        for row in rows { box.remove(row) }
        rows = NotesMarkup.blocks(in: notes).map(row)
        box.appendAll(rows)
    }

    /// Not a link, a checklist box or the end of a selection.
    func isText(atX x: Double, y: Double) -> Bool {
        var target = gtk_widget_pick(widget.widgetPointer, x, y, GTK_PICK_DEFAULT)
        while let current = target, current != widget.widgetPointer {
            if g_type_check_instance_is_a(current.withMemoryRebound(to: GTypeInstance.self, capacity: 1) { $0 }, gtk_check_button_get_type()) != 0 { return false }
            if g_type_check_instance_is_a(current.withMemoryRebound(to: GTypeInstance.self, capacity: 1) { $0 }, gtk_label_get_type()) != 0 {
                let label = OpaquePointer(current)
                if gtk_label_get_current_uri(label) != nil || gtk_label_get_selection_bounds(label, nil, nil) != 0 { return false }
            }
            target = gtk_widget_get_parent(current)
        }
        return true
    }

    private func row(_ block: NotesMarkup.Block) -> Widget {
        let label = Label("").halign(.start).hexpand()
        label.wrap = true
        label.pangoWrapMode = PANGO_WRAP_WORD_CHAR
        label.xalign = 0
        label.selectable = true
        label.markup = block.markup

        var row: Widget = label
        switch block.kind {
        case .paragraph, .fence:
            break
        case .blank:
            label.selectable = false
        case .heading(let level):
            label.addCSSClass(level == 1 ? .title3 : level == 2 ? .title4 : .heading)
        case .bullet:
            row = marked("•", label)
        case .ordered(let marker):
            row = marked(marker, label)
        case .task(let isChecked, let range):
            let check = CheckButton().valign(.start)
            check.active = isChecked
            check.setAccessibleLabel(label.text)
            // A tick moves nothing in the notes, so the rows stay, and with
            // them the keyboard's place.
            check.onToggled { [weak self, weak check, weak label] in
                guard let self, let check, let label, let ticked = onToggle(range.location) else { return }
                shown = ticked
                if check.active { label.addCSSClass(.dimLabel) } else { label.removeCSSClass(.dimLabel) }
            }
            if isChecked { label.addCSSClass(.dimLabel) }
            row = line(check, label)
        case .quote:
            label.addCSSClass(.dimLabel)
            row = line(Separator(orientation: .vertical), label)
        case .rule:
            row = Separator(orientation: .horizontal)
        case .code:
            label.addCSSClass(.monospace)
        }
        row.marginStart = block.indentLevel * 18
        return row
    }

    private func marked(_ marker: String, _ label: Label) -> Widget {
        line(Label(marker).valign(.start).cssClass(.dimLabel), label)
    }

    private func line(_ marker: Widget, _ label: Label) -> Widget {
        let line = Box(orientation: .horizontal, spacing: 8)
        line.appendAll([marker, label])
        return line
    }
}
