import Adwaita
import CAdwaita
import Foundation

/// The notes of the open task: View shows them formatted, Edit as typed, with
/// buttons and keys that write the Markdown.
@MainActor
final class NotesEditor {
    /// As low as the Mac's small switch and buttons: GNOME's own are 34 high.
    static let styles = """
        .notes-modes > button { font-size: 85%; font-weight: normal; min-height: 0; padding: 2px 10px; }
        .notes-modes > button:first-child { border-radius: 6px 0 0 6px; }
        .notes-modes > button:last-child { border-radius: 0 6px 6px 0; }
        .format-button { min-width: 16px; min-height: 22px; padding: 0 5px; border-radius: 6px; }
        """

    let widget = Box(orientation: .vertical, spacing: 6)
    private let box = TextBox(name: "Notes", lines: 3...12)
    private var typed: TextView { box.typed }
    private let stack = Stack()
    private let bar = Box(orientation: .horizontal, spacing: 4)
    private lazy var format = NotesFormatBar { [weak self] in self?.apply($0) }
    private let view = ToggleButton(label: "View")
    private let edit = ToggleButton(label: "Edit")
    private lazy var formatted = FormattedNotes { [weak self] in self?.tick($0) }
    private let isFormatting: Bool

    /// `isFormatting` off: only the text as typed.
    init(isFormatting: Bool) {
        self.isFormatting = isFormatting
        stack.addNamed(box.widget.vexpand(), name: "edit")
        stack.addNamed(formatted.widget, name: "view")

        edit.setGroup(view)
        let modes = Box(orientation: .horizontal).cssClass(.linked).valign(.center)
        modes.addCSSClass("notes-modes")
        modes.appendAll([view, edit])
        bar.appendAll([modes, format.widget])
        bar.visible = isFormatting
        widget.appendAll([bar, stack])
        view.onToggled { [weak self] in self?.showMode() }
        if isFormatting { addKeys() }
        edit.active = true
        showMode()
    }

    var text: String {
        get { typed.text }
        set {
            // Writing the same text again would move the cursor.
            if typed.text != newValue { typed.text = newValue }
            if view.active { formatted.show(newValue) }
        }
    }

    /// Notes that are there open formatted, an empty field ready for typing.
    func openFormatted() {
        if isFormatting, !text.isEmpty { view.active = true }
    }

    func fitLines() { box.fitLines() }

    private func showMode() {
        if view.active { formatted.show(typed.text) }
        stack.visibleChildName = view.active ? "view" : "edit"
        format.widget.visible = !view.active
    }

    private func tick(_ boxLocation: Int) -> String? {
        guard let ticked = MarkdownEditing.toggleCheckbox(in: typed.text, boxLocation: boxLocation) else { return nil }
        typed.text = ticked
        return ticked
    }

    private func addKeys() {
        let keys = EventControllerKey()
        // Before the text field takes Return.
        keys.propagationPhase = .capture
        keys.onKeyPressed { [weak self] (event: KeyEvent) in
            guard let self else { return false }
            let isControl = event.modifiers.rawValue & GDK_CONTROL_MASK.rawValue != 0
            let isPlain = event.modifiers.rawValue
                & (GDK_CONTROL_MASK.rawValue | GDK_ALT_MASK.rawValue | GDK_SHIFT_MASK.rawValue) == 0
            if isPlain, event.isReturn {
                guard let next = MarkdownEditing.continueList(in: typed.text, selection: selection) else { return false }
                write(next)
                return true
            }
            guard isControl else { return false }
            if event.modifiers.rawValue & GDK_SHIFT_MASK.rawValue != 0 {
                guard event.isKey(.x) else { return false }
                apply(.strikethrough)
            } else if event.isKey(.b) { apply(.bold) } else if event.isKey(.i) { apply(.italic) }
            else if event.isKey(.k) { apply(.link) } else { return false }
            return true
        }
        typed.addController(keys)
    }

    private func apply(_ format: TaskDetailNotesFormat) {
        write(MarkdownEditing.edit(for: format, in: typed.text, selection: selection))
        // Taking the focus again would drop the selection.
        if !typed.hasFocus { _ = typed.grabFocus() }
    }

    // The field counts characters (Unicode scalars), Markdown editing UTF-16.

    private var selection: NSRange {
        let range = typed.buffer.selectedRange
        let text = typed.text
        let start = Self.utf16Offset(range.lowerBound, in: text)
        return NSRange(location: start, length: Self.utf16Offset(range.upperBound, in: text) - start)
    }

    private func write(_ edit: MarkdownTextEdit) {
        let old = typed.text
        let buffer = typed.buffer
        let start = Self.scalarOffset(edit.range.location, in: old)
        let end = Self.scalarOffset(NSMaxRange(edit.range), in: old)
        let replaced = (old as NSString).substring(with: edit.range)
        buffer.beginUserAction()
        // Text that stays is left in place: with the selected text gone for a
        // moment, X11 drops the new selection too.
        if !replaced.isEmpty, let kept = edit.replacement.range(of: replaced) {
            buffer.insert(String(edit.replacement[kept.upperBound...]), at: end)
            buffer.insert(String(edit.replacement[..<kept.lowerBound]), at: start)
        } else if !edit.replacement.isEmpty, let kept = replaced.range(of: edit.replacement) {
            let head = replaced[..<kept.lowerBound].unicodeScalars.count
            let tail = replaced[kept.upperBound...].unicodeScalars.count
            buffer.delete(range: end - tail..<end)
            buffer.delete(range: start..<start + head)
        } else {
            buffer.delete(range: start..<end)
            buffer.insert(edit.replacement, at: start)
        }
        buffer.endUserAction()
        let new = typed.text
        buffer.select(range: Self.scalarOffset(edit.selection.location, in: new)
            ..< Self.scalarOffset(NSMaxRange(edit.selection), in: new))
    }

    static func utf16Offset(_ scalars: Int, in text: String) -> Int {
        text.unicodeScalars.prefix(scalars).reduce(0) { $0 + UTF16.width($1) }
    }

    static func scalarOffset(_ units: Int, in text: String) -> Int {
        var left = units
        var count = 0
        for scalar in text.unicodeScalars {
            guard left > 0 else { break }
            left -= UTF16.width(scalar)
            count += 1
        }
        return count
    }
}
