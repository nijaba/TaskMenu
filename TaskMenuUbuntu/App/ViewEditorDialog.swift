import Adwaita
import CAdwaita
import Foundation

/// Makes a saved view, or changes one.
@MainActor
final class ViewEditorDialog {
    private let state: AppState
    private let viewID: UUID?
    private let onSave: @MainActor (SavedView) -> Void
    private var draft: SavedViewDraft
    /// As the dialog opened.
    private var original: SavedViewDraft
    private let dialog = Adwaita.Dialog()
    private let name = Entry(placeholder: "View name")
    private let filter = Entry(placeholder: "Only tasks containing…")
    private let sort = DropDown(strings: SavedViewSort.allCases.map(\.displayName))
    private let isReversed = Switch()
    private let showsCompleted = Switch()
    private let target = Button()
    private let targetTitle = Label("").halign(.start).hexpand()
    private let targetBadge = AccountBadge(iconName: nil, colorHex: nil)
    private let targetRow = Box(orientation: .horizontal, spacing: 12)
    private let save = Button(label: "Save").cssClass(.suggestedAction)
    private var checks: [(check: CheckButton, state: @MainActor (SavedViewDraft) -> SavedViewDraft.Check)] = []
    private var isShowing = false

    /// `view` nil makes a new one. `onSave` gets the view once it is saved.
    init(state: AppState, view: SavedView?, onSave: @escaping @MainActor (SavedView) -> Void) {
        self.state = state
        self.onSave = onSave
        viewID = view?.id
        draft = SavedViewDraft(
            view: view, taskLists: state.ordinaryLists, knownAccountIDs: Set(state.accounts.map(\.id)),
            isShared: state.settingsSync.isOn
        )
        original = draft
    }

    func present(over parent: Widget) {
        let title = viewID == nil ? "New View" : "Edit View"
        dialog.title = title
        dialog.contentWidth = 420
        dialog.contentHeight = 620
        let header = HeaderBar(title: title)
        let cancel = Button(label: "Cancel")
        cancel.onClicked { [dialog] in _ = dialog.close() }
        header.packStart(cancel)
        header.packEnd(save)
        adw_header_bar_set_show_end_title_buttons(header.opaquePointer, 0)
        adw_header_bar_set_show_start_title_buttons(header.opaquePointer, 0)
        let scroll = ScrolledWindow(child: makeContent())
        scroll.setPolicy(horizontal: .never, vertical: .automatic)
        dialog.child = ToolbarView(content: scroll, topBar: header)
        save.onClicked { [self] in saveView() }
        // Cancel, Escape and the dialog's other ways out.
        dialog.canClose = false
        dialog.onCloseAttempt { [weak self] in self?.leave() }
        // Keeps this object as long as the dialog is open.
        dialog.onClosed { [self] in checks = [] }
        show()
        dialog.present(parent)
        if viewID == nil { _ = name.grabFocus() }
    }

    private func makeContent() -> Widget {
        name.text = draft.name
        name.setAccessibleLabel("View name")
        name.onChanged { [weak self] in
            guard let self else { return }
            draft.name = name.text
            show()
        }
        name.onActivate { [weak self] in self?.saveView() }
        filter.text = draft.searchText
        filter.setAccessibleLabel("Only tasks containing")
        filter.onChanged { [weak self] in
            guard let self else { return }
            draft.searchText = filter.text
        }
        sort.selected = SavedViewSort.allCases.firstIndex(of: draft.sort) ?? 0
        isReversed.active = draft.isSortReversed
        showsCompleted.active = draft.showsCompleted

        let targetContent = Box(orientation: .horizontal, spacing: 6)
        targetContent.appendAll([targetBadge.widget, targetTitle])
        target.child = targetContent
        targetTitle.ellipsize = .end
        target.onClicked { [weak self] in self?.openTargets() }
        targetRow.appendAll([Label("Add new tasks to"), target])
        target.hexpand().halign(.end)

        let box = Box(orientation: .vertical, spacing: 12).margins(12)
        box.appendAll([name, Label("Lists").halign(.start).cssClass(.heading), makeLists()])
        let note = Label(draft.accountIDs.count > 1
            ? "A fully ticked account also brings in lists you create later."
            : "With every list ticked, lists you create later join too.")
        note.wrap = true
        note.xalign = 0
        box.append(note.cssClass(.caption).cssClass(.dimLabel))
        box.append(targetRow)
        box.append(row("Sort by", sort))
        box.append(row("Reverse order", isReversed))
        box.append(row("Show completed tasks", showsCompleted))
        box.append(filter)
        return box
    }

    private func row(_ title: String, _ control: Widget) -> Widget {
        let row = Box(orientation: .horizontal, spacing: 12)
        row.append(Label(title).halign(.start).hexpand())
        row.append(control.valign(.center))
        control.setAccessibleLabel(title)
        return row
    }

    private func makeLists() -> Widget {
        let box = Box(orientation: .vertical, spacing: 2)
        // One account needs no row of its own.
        let showsAccounts = draft.accountIDs.count > 1
        for accountID in draft.accountIDs {
            if showsAccounts {
                let account = state.accounts.first { $0.id == accountID }
                let line = Box(orientation: .horizontal, spacing: 6)
                if let account { line.append(AccountBadge(account).widget) }
                line.append(Label(account?.displayName ?? "Google Account").cssClass(.heading))
                addCheck(to: box, title: account?.displayName ?? "Google Account", child: line, indent: 0) {
                    $0.check(of: accountID)
                } toggle: { draft in
                    // A partly ticked account becomes fully ticked.
                    draft.setAccount(accountID, included: draft.check(of: accountID) != .on)
                }
            }
            for list in draft.lists(of: accountID) {
                let title = Label(list.title)
                title.ellipsize = .end
                addCheck(to: box, title: list.title, child: title, indent: showsAccounts ? 24 : 0) {
                    $0.includes(list.id) ? .on : .off
                } toggle: { draft in
                    draft.setList(list.id, included: !draft.includes(list.id))
                }
            }
        }
        return box
    }

    private func addCheck(
        to box: Box, title: String, child: Widget, indent: Int,
        state: @escaping @MainActor (SavedViewDraft) -> SavedViewDraft.Check,
        toggle: @escaping @MainActor (inout SavedViewDraft) -> Void
    ) {
        let check = CheckButton()
        check.child = child
        check.marginStart = indent
        check.setAccessibleLabel(title)
        check.onToggled { [weak self] in
            guard let self, !isShowing else { return }
            toggle(&draft)
            show()
        }
        checks.append((check, state))
        box.append(check)
    }

    /// Everything that follows from the draft.
    private func show() {
        isShowing = true
        defer { isShowing = false }
        for (check, state) in checks {
            let value = state(draft)
            check.active = value == .on
            check.inconsistent = value == .mixed
        }
        let chosen = draft.chosenLists
        targetRow.visible = chosen.count > 1
        let list = chosen.first { $0.id == draft.resolvedDefaultListID }
        targetTitle.text = list.map(self.title) ?? ""
        targetBadge.show(list.flatMap(account(named:)))
        save.sensitive = draft.canSave
    }

    private func title(of list: TaskList) -> String {
        account(named: list).map { "\(list.title) · \($0.displayName)" } ?? list.title
    }

    /// The account `title(of:)` names: only where the view has several.
    private func account(named list: TaskList) -> AccountSummary? {
        guard Set(draft.chosenLists.map(\.accountID)).count > 1 else { return nil }
        return state.accounts.first { $0.id == list.accountID }
    }

    private func openTargets() {
        let menu = MenuPopover()
        menu.lists(draft.chosenLists, accounts: state.accounts, checkedID: draft.resolvedDefaultListID) { [weak self] list in
            self?.draft.defaultListID = list.id
            self?.show()
        }
        menu.open(from: target)
    }

    private func takeOptions() {
        draft.sort = SavedViewSort.allCases[sort.selected]
        draft.isSortReversed = isReversed.active
        draft.showsCompleted = showsCompleted.active
    }

    /// Without saving, which it asks about when something changed.
    private func leave() {
        takeOptions()
        guard draft != original else { return dialog.forceClose() }
        Task {
            if await Questions.discard(.discardView, over: dialog) { dialog.forceClose() }
        }
    }

    private func saveView() {
        guard draft.canSave else { return }
        takeOptions()
        draft.searchText = draft.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let view = draft.makeView(id: viewID ?? UUID())
        state.saveView(view)
        dialog.forceClose()
        onSave(view)
    }
}
