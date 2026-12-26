import Adwaita
import CAdwaita
import Foundation

/// Takes the place of the list's name in the header while a new list gets its
/// name, or the list a new one. Return saves, Escape does not.
@MainActor
final class ListNameField {
    let widget = Entry(placeholder: "List name")
    private(set) var isOpen = false
    private var original = ""
    private var save: @MainActor (String) -> Void = { _ in }
    /// After it opened or closed.
    var onChanged: @MainActor () -> Void = {}

    init() {
        gtk_editable_set_width_chars(widget.opaquePointer, 8)
        gtk_editable_set_max_width_chars(widget.opaquePointer, 28)
        widget.visible = false
        widget.onActivate { [weak self] in self?.commit() }
        widget.addKeyboardShortcut(key: .escape) { [weak self] in
            self?.close()
            return true
        }
    }

    /// `original` nil is for a new list.
    func open(renaming original: String?, save: @escaping @MainActor (String) -> Void) {
        self.original = original ?? ""
        self.save = save
        widget.setAccessibleLabel(original == nil ? "New list name" : "List name")
        widget.text = self.original
        isOpen = true
        onChanged()
        // Once the menu it was chosen in has given the focus back.
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            // Selects the text, so typing replaces the old name.
            if isOpen { _ = widget.grabFocus() }
        }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        onChanged()
    }

    private func commit() {
        guard isOpen else { return }
        let title = widget.text.trimmingCharacters(in: .whitespacesAndNewlines)
        close()
        if !title.isEmpty, title != original { save(title) }
    }
}
