import Adwaita
import Foundation

/// The field that adds tasks. While it is in use, a date, notes and, in a
/// saved view, the list can go with the task.
@MainActor
final class NewTaskField {
    let widget = Box(orientation: .vertical, spacing: 6).margins(12)
    private let state: AppState
    private let pane: TaskListPane
    /// The tasks selected in the list, by their current IDs.
    private let selectedTaskIDs: @MainActor () -> [String]
    private let title = Entry(placeholder: "Add a task")
    private let details = Box(orientation: .vertical, spacing: 6)
    private let notes = Entry(placeholder: "Notes")
    private let list = Button().cssClass(.flat)
    private let listTitle = Label("").halign(.start)
    private lazy var date = DateButton(name: "Scheduled") { [weak self] in _ = self?.title.grabFocus() }
    private var pickedListID: String?
    /// Nothing left to type or a click elsewhere: called to put it away.
    var onDone: @MainActor () -> Void = {}
    /// Google, or the queue, has the new task.
    var onAdded: @MainActor (TaskItem) -> Void = { _ in }

    init(state: AppState, pane: TaskListPane, selectedTaskIDs: @escaping @MainActor () -> [String]) {
        self.state = state
        self.pane = pane
        self.selectedTaskIDs = selectedTaskIDs
        listTitle.ellipsize = .end
        list.child = listTitle
        list.tooltipText = "Add to another list"
        list.onClicked { [weak self] in self?.openLists() }
        let choices = Box(orientation: .horizontal, spacing: 6)
        choices.appendAll([date.widget, list])
        details.appendAll([notes, choices])
        details.visible = false
        widget.appendAll([title, details])
        title.onActivate { [weak self] in self?.add() }
        notes.onActivate { [weak self] in self?.add() }
        title.onChanged { [weak self] in self?.showDetails() }
        widget.addKeyboardShortcut(key: .escape) { [weak self] in self?.clear() ?? false }
    }

    /// Where the next task goes.
    func show() {
        let isView = pane.selectedViewID != nil
        let target = state.addTargetTitle(in: pane, selectedTaskIDs: selectedTaskIDs(), pickedListID: pickedListID)
        title.placeholderText = isView ? target.map { "Add a task to \($0)" } ?? "Add a task" : "Add a task"
        listTitle.text = target.map { "List: \($0)" } ?? ""
        list.visible = isView && (state.viewResolution(in: pane)?.lists.count ?? 0) > 1
    }

    func focus() { _ = title.grabFocus() }

    private func showDetails() {
        details.visible = !title.text.isEmpty || !notes.text.isEmpty
    }

    /// False when there was nothing to clear.
    private func clear() -> Bool {
        let hadText = details.visible
        title.text = ""
        notes.text = ""
        date.date = nil
        pickedListID = nil
        showDetails()
        show()
        onDone()
        return hadText
    }

    private func add() {
        let typed = title.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else {
            if notes.text.isEmpty { onDone() } else { focus() }
            return
        }
        let typedNotes = notes.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let day = date.date
        let picked = pickedListID
        let selected = selectedTaskIDs()
        title.text = ""
        notes.text = ""
        date.date = nil
        pickedListID = nil
        showDetails()
        focus()
        Task {
            let task = await state.addTask(
                title: typed,
                notes: typedNotes.isEmpty ? nil : typedNotes,
                due: day.map { DateFormatting.formatGoogleTaskDueDate($0) },
                in: pane, toList: picked, selectedTaskIDs: selected
            )
            if let task { onAdded(task) }
            // Google refused it: everything is still there to try again.
            guard task == nil, title.text.isEmpty, notes.text.isEmpty else { return }
            title.text = typed
            notes.text = typedNotes
            date.date = day
            pickedListID = picked
        }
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
        _ lists: [TaskList], accounts: [GoogleAccount], checkedID: String? = nil,
        action: @escaping @MainActor (TaskList) -> Void
    ) {
        for entry in TaskListPicker.entries(taskLists: lists, accounts: accounts) {
            switch entry {
            case let .header(title, toolTip, colorHex, iconName):
                header(title, badge: colorHex.map { AccountBadge(iconName: iconName, colorHex: $0) }, tooltip: toolTip)
            case let .list(id, title):
                guard let list = lists.first(where: { $0.id == id }) else { continue }
                item(title, isChecked: checkedID.map { $0 == id }) { action(list) }
            case .separator, .newList, .view, .newView:
                break
            }
        }
    }
}
