import Adwaita
import CAdwaita
import Foundation

/// The field that adds tasks. Once something is typed it offers a date and
/// notes, as on the Mac, and in a saved view always the list.
@MainActor
final class NewTaskField {
    /// Narrower than this, a chosen date goes under the title.
    private static let roomForDate = 300
    /// Narrower than this, its button too.
    private static let roomForButtons = 180

    let widget = Box(orientation: .vertical, spacing: 6).margins(12)
    private let state: AppState
    private let pane: TaskListPane
    /// The tasks selected in the list, by their current IDs.
    private let selectedTaskIDs: @MainActor () -> [String]
    private let title = Entry()
    private let list = NewTaskField.button("view-list-bullet-symbolic", "Add the next task to another list of this view")
    private lazy var date = DateButton(name: "Scheduled", style: .icon) { [weak self] in
        self?.showDetails()
        self?.focus()
    }
    private let removeDate = NewTaskField.button("window-close-symbolic", "Remove the scheduled date")
    private let dateBox = Box(orientation: .horizontal)
    private let notesButton = NewTaskField.button("format-justify-left-symbolic", "Notes")
    private let line = Box(orientation: .horizontal, spacing: 2)
    /// Of the account the placeholder names.
    private let badge = AccountBadge(iconName: nil, colorHex: nil)
    private let notes = TextBox(name: "Notes", lines: 2...6)
    /// What was typed for a task.
    private struct Draft {
        var title: String
        var notes: String
        var day: Date?
        var pickedListID: String?
    }

    /// The list or saved view shown, which a new task goes to.
    private enum Place: Hashable {
        case list(String?)
        case view(UUID)
    }

    /// Tasks Google refused that wait for their own place: under another list,
    /// Return would add them there.
    private var refused: [Place: Draft] = [:]
    private var shownPlace: Place?
    private var pickedListID: String?
    private var width = 0
    /// Nothing left to type or a click elsewhere: called to put it away.
    var onDone: @MainActor () -> Void = {}
    /// Google, or the queue, has the new task.
    var onAdded: @MainActor (TaskItem) -> Void = { _ in }

    init(state: AppState, pane: TaskListPane, selectedTaskIDs: @escaping @MainActor () -> [String]) {
        self.state = state
        self.pane = pane
        self.selectedTaskIDs = selectedTaskIDs
        title.setAccessibleLabel("Add a task")
        title.setIcon(position: GTK_ENTRY_ICON_PRIMARY, iconName: "list-add-symbolic")
        title.setIconActivatable(position: GTK_ENTRY_ICON_PRIMARY, activatable: false)
        _ = title.hexpand()
        gtk_editable_set_width_chars(OpaquePointer(title.widgetPointer), 4)
        dateBox.appendAll([date.widget, removeDate])
        badge.widget.marginEnd = 4
        line.appendAll([badge.widget, title, list, dateBox, notesButton])
        notes.typed.setAccessibleLabel("Notes for the new task")
        notes.widget.tooltipText = "Ctrl+Return adds the task"
        notes.widget.visible = false
        widget.appendAll([line, notes.widget])

        title.onActivate { [weak self] in self?.add() }
        title.onChanged { [weak self] in self?.showDetails() }
        notes.typed.buffer.onChanged { [weak self] in self?.showDetails() }
        list.onClicked { [weak self] in self?.openLists() }
        removeDate.onClicked { [weak self] in
            self?.date.date = nil
            self?.showDetails()
            self?.focus()
        }
        notesButton.onClicked { [weak self] in self?.toggleNotes() }
        addNotesKeys()
        widget.addKeyboardShortcut(key: .escape) { [weak self] in self?.clear() ?? false }
        widget.onSizeAllocate { [weak self] width, _ in
            // Not inside GTK's layout pass.
            Task { @MainActor in self?.placeDate(width: width) }
        }
        showDetails()
    }

    private static func button(_ icon: String, _ name: String) -> Button {
        let button = Button(iconName: icon).cssClass(.flat).valign(.center)
        button.addCSSClass("format-button")
        button.tooltipText = name
        button.setAccessibleLabel(name)
        return button
    }

    /// Return starts a new line in the notes, so Ctrl+Return adds the task.
    private func addNotesKeys() {
        let keys = EventControllerKey()
        keys.propagationPhase = .capture
        keys.onKeyPressed { [weak self] (event: KeyEvent) in
            guard let self else { return false }
            if event.isKey(.escape) {
                focus()
            } else if event.isReturn, event.modifiers.rawValue & GDK_CONTROL_MASK.rawValue != 0 {
                add()
            } else {
                return false
            }
            return true
        }
        notes.typed.addController(keys)
    }

    /// Where the next task goes.
    func show() {
        if shownPlace != place {
            shownPlace = place
            putBack()
        }
        let target = state.addTargetTitle(in: pane, selectedTaskIDs: selectedTaskIDs(), pickedListID: pickedListID)
        let text = target.map { "Add a task to \($0)" } ?? "Add a task"
        title.placeholderText = text
        title.tooltipText = text
        badge.show(state.addTargetAccount(in: pane, selectedTaskIDs: selectedTaskIDs(), pickedListID: pickedListID))
        list.visible = pane.selectedViewID != nil && (state.viewResolution(in: pane)?.lists.count ?? 0) > 1
        notes.fitLines()
    }

    /// The cursor goes after what is typed, so the next key does not replace it.
    func focus() {
        guard !title.containsFocus else { return }
        gtk_entry_grab_focus_without_selecting(
            UnsafeMutableRawPointer(title.widgetPointer).assumingMemoryBound(to: GtkEntry.self)
        )
        title.cursorPosition = title.text.count
    }

    var isEmpty: Bool { title.text.isEmpty && notes.text.isEmpty && date.date == nil }

    private func showDetails() {
        let isOffered = !isEmpty || notes.widget.visible
        dateBox.visible = isOffered
        removeDate.visible = date.date != nil
        notesButton.visible = isOffered
        placeDate()
    }

    private func toggleNotes() {
        if notes.widget.visible, notes.text.isEmpty {
            notes.widget.visible = false
            focus()
            showDetails()
        } else {
            notes.widget.visible = true
            notes.focus()
        }
    }

    private func placeDate(width: Int? = nil) {
        if let width { self.width = width }
        let room = date.date == nil ? Self.roomForButtons : Self.roomForDate
        let place = self.width > 0 && self.width < room ? widget : line
        guard dateBox.parent?.widgetPointer != place.widgetPointer else { return }
        (place === widget ? line : widget).remove(dateBox)
        place.insertChildAfter(dateBox, sibling: place === widget ? line : list)
    }

    private func empty() {
        title.text = ""
        notes.text = ""
        notes.widget.visible = false
        date.date = nil
        pickedListID = nil
        showDetails()
        show()
    }

    /// Escape. False when there was nothing to clear.
    private func clear() -> Bool {
        guard isEmpty else {
            Task {
                guard await Questions.discard(.discardNewTask, over: widget) else { return focus() }
                empty()
                onDone()
            }
            return true
        }
        let hadNotes = notes.widget.visible
        empty()
        onDone()
        return hadNotes
    }

    private func add() {
        let typed = title.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else {
            if isEmpty { onDone() } else { focus() }
            return
        }
        let draft = Draft(
            title: typed, notes: notes.text.trimmingCharacters(in: .whitespacesAndNewlines),
            day: date.date, pickedListID: pickedListID
        )
        let place = place
        let selected = selectedTaskIDs()
        // First: a field that is hidden with the focus in it loses it.
        focus()
        empty()
        Task {
            let task = await state.addTask(
                title: draft.title,
                notes: draft.notes.isEmpty ? nil : draft.notes,
                due: draft.day.map { DateFormatting.formatGoogleTaskDueDate($0) },
                in: pane, toList: draft.pickedListID, selectedTaskIDs: selected
            )
            if let task { return onAdded(task) }
            // Google refused it: everything is still there to try again.
            refused[place] = draft
            if place == self.place { putBack() }
            show()
        }
    }

    private var place: Place { pane.selectedViewID.map(Place.view) ?? .list(pane.selectedListId) }

    /// Fills the field with the task refused here, unless something else is
    /// typed: then it waits for the next time.
    private func putBack() {
        guard isEmpty, let draft = refused.removeValue(forKey: place) else { return }
        title.text = draft.title
        notes.text = draft.notes
        notes.widget.visible = !draft.notes.isEmpty
        date.date = draft.day
        pickedListID = draft.pickedListID
        showDetails()
    }

    private func openLists() {
        guard let lists = state.viewResolution(in: pane)?.lists else { return }
        let target = state.addTarget(in: pane, selectedTaskIDs: selectedTaskIDs(), pickedListID: pickedListID)?.id
        let menu = MenuPopover()
        menu.lists(lists, accounts: state.accounts, checkedID: target) { [weak self] list in
            guard let self else { return }
            pickedListID = list.id
            show()
            focus()
        }
        menu.open(from: list)
    }
}

extension MenuPopover {
    /// The lists, under their accounts when there are several.
    func lists(
        _ lists: [TaskList], accounts: [AccountSummary], checkedID: String? = nil,
        action: @escaping @MainActor (TaskList) -> Void
    ) {
        for entry in TaskListPicker.entries(taskLists: lists, accounts: accounts) {
            switch entry {
            case let .header(title, toolTip, colorHex, iconName):
                header(title, badge: colorHex.map { AccountBadge(iconName: iconName, colorHex: $0) }, tooltip: toolTip)
            case let .list(id, title):
                guard let list = lists.first(where: { $0.id == id }) else { continue }
                item(title, isChecked: checkedID.map { $0 == id }) { action(list) }
            case .separator, .newList, .fixedView, .view, .newView:
                break
            }
        }
    }
}
