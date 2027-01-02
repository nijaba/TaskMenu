import Adwaita

/// The keys the app knows.
@MainActor
enum ShortcutsDialog {
    /// Keys on a task in a list, as `TaskSectionView.RowKey` has them.
    private static let taskKeys: [(keys: String, title: String)] = [
        ("Return", "Open"), ("space", "Done or not done"), ("Delete", "Delete"),
        ("<Alt>Up", "Move up"), ("<Alt>Down", "Move down"),
        ("<Alt>Home", "Move to the top"), ("<Alt>End", "Move to the bottom"),
        ("<Alt>Right", "Make a subtask"), ("<Alt>Left", "Move out of its parent"),
        ("<Shift>Up", "Select several"), ("<Control>a", "Select all"), ("Escape", "Clear the selection"),
    ]

    static func present(windowKeys: [(keys: String, title: String)], over parent: Widget) {
        let box = Box(orientation: .vertical, spacing: 12).margins(12)
        box.append(section("Selected task", taskKeys))
        box.append(section("Window", windowKeys))
        let scroll = ScrolledWindow(child: box)
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        let dialog = Adwaita.Dialog()
        dialog.title = "Keyboard Shortcuts"
        dialog.contentWidth = 420
        dialog.contentHeight = 560
        dialog.child = ToolbarView(content: scroll, topBar: HeaderBar(title: "Keyboard Shortcuts"))
        dialog.present(parent)
    }

    private static func section(_ title: String, _ keys: [(keys: String, title: String)]) -> Widget {
        let list = ListBox().cssClass(.boxedList)
        list.selectionMode = .none
        for key in keys {
            let line = Box(orientation: .horizontal, spacing: 12).margins(8)
            line.append(Label(key.title).halign(.start).hexpand())
            line.append(Label(name(key.keys)).cssClass(.dimLabel))
            let row = ListBoxRow()
            row.activatable = false
            row.child = line
            list.append(row)
        }
        let section = Box(orientation: .vertical, spacing: 6)
        section.appendAll([Label(title).halign(.start).cssClass(.heading), list])
        return section
    }

    /// "Ctrl+Shift+N" for "<Control><Shift>n".
    static func name(_ keys: String) -> String {
        var key = keys
        var names: [String] = []
        for (tag, name) in [("<Control>", "Ctrl"), ("<Alt>", "Alt"), ("<Shift>", "Shift")] where key.contains(tag) {
            key = key.replacing(tag, with: "")
            names.append(name)
        }
        let symbols = [
            "plus": "+", "minus": "−", "comma": ",", "question": "?", "space": "Space", "Escape": "Esc",
            "Up": "↑", "Down": "↓", "Left": "←", "Right": "→",
        ]
        names.append(symbols[key] ?? (key.count == 1 ? key.uppercased() : key))
        return names.joined(separator: "+")
    }
}
