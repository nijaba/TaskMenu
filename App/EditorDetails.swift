import Adwaita

/// The open task's dates and list, one under the other in a frame as on the
/// Mac. Another list moves the task there.
@MainActor
final class EditorDetails {
    let widget = Box(orientation: .vertical).cssClass(.card)
    let dueDate: DateButton
    let deadline: DateButton
    private let list = Button().cssClass(.flat)
    private let listTitle = Label("")
    private let listRow: Widget
    private var lists: [TaskList] = []
    private var listID: String?
    private let onMove: @MainActor (_ listID: String) -> Void

    init(onDate: @escaping @MainActor () -> Void, onMove: @escaping @MainActor (_ listID: String) -> Void) {
        self.onMove = onMove
        dueDate = DateButton(name: "Scheduled", style: .value, onChange: onDate)
        deadline = DateButton(name: "Deadline", style: .value, onChange: onDate)
        listTitle.ellipsize = .end
        let value = Box(orientation: .horizontal, spacing: 4)
        value.appendAll([listTitle, Image(icon: .custom("pan-down-symbolic"))])
        list.child = value
        listRow = Self.row("List", list)
        deadline.firstDate = { [weak dueDate] in TaskDetailDeadline.defaultDate(dueDate: dueDate?.date) }
        widget.appendAll([
            Self.row("Scheduled", dueDate.widget), Separator(orientation: .horizontal),
            Self.row("Deadline", deadline.widget), Separator(orientation: .horizontal), listRow,
        ])
        list.onClicked { [weak self] in self?.openLists() }
    }

    /// `task` in `listID`: it can go to the lists of the same account, and a
    /// subtask only with its parent.
    func showList(of task: TaskItem, listID: String, in state: AppState) {
        self.listID = listID
        let own = state.taskLists.first { $0.id == listID }
        lists = state.taskLists.filter {
            $0.accountID == own?.accountID && ($0.id == listID || !state.settingsSync.isSettingsList($0.id))
        }
        listTitle.text = own?.title ?? ""
        let isTopLevel = task.parent == nil
        list.sensitive = isTopLevel && lists.count > 1
        list.setAccessibleLabel("List: \(own?.title ?? "")")
        listRow.tooltipText = isTopLevel ? "Move to another list" : "Subtasks move with their parent task"
    }

    private func openLists() {
        let menu = MenuPopover()
        for list in lists {
            menu.item(list.title, isChecked: list.id == listID) { [weak self] in
                guard let self, list.id != listID else { return }
                onMove(list.id)
            }
        }
        menu.open(from: list)
    }

    private static func row(_ name: String, _ control: Widget) -> Widget {
        let row = Box(orientation: .horizontal, spacing: 8)
        row.marginStart = 10
        row.marginEnd = 4
        let label = Label(name).halign(.start).hexpand()
        row.appendAll([label, control])
        return row
    }
}
