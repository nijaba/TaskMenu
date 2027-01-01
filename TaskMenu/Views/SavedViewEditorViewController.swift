import AppKit

/// The page that creates or edits a saved view, pushed over the list like
/// the task editor (never a sheet or window, which would close the
/// transient popover). It edits a `SavedViewDraft`; Save hands the view
/// back and the pane controller stores and shows it.
@MainActor
final class SavedViewEditorViewController: NSViewController {
    private let editingID: UUID?
    private var draft: SavedViewDraft
    /// The form as it opened, for `hasChanges`.
    private var openedDraft: SavedViewDraft?
    private let accountEmails: [String?: String]
    private let accounts: [AccountSummary]
    private var defaultListLabel: NSView?
    private let onSave: (SavedView) -> Void
    private let onCancel: () -> Void

    private let nameField = TaskMenuTextField(placeholder: "View name")
    private let filterField = TaskMenuTextField(placeholder: "Only tasks containing…")
    private let checklistStack = NSStackView()
    private let defaultListPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let sortPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let completedCheckbox = NSButton(checkboxWithTitle: "Show completed tasks", target: nil, action: nil)
    private var accountByCheckbox: [ObjectIdentifier: String?] = [:]
    private var listByCheckbox: [ObjectIdentifier: String] = [:]

    /// `view` nil creates a new view.
    init(
        view: SavedView?,
        taskLists: [TaskList],
        accounts: [AccountSummary],
        isShared: Bool = false,
        onSave: @escaping (SavedView) -> Void,
        onCancel: @escaping () -> Void
    ) {
        editingID = view?.id
        draft = SavedViewDraft(
            view: view, taskLists: taskLists, knownAccountIDs: Set(accounts.map(\.id)), isShared: isShared
        )
        var emails: [String?: String] = [:]
        for account in accounts {
            emails[account.id] = account.email
        }
        accountEmails = emails
        self.accounts = accounts
        self.onSave = onSave
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        view = root

        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.bezelStyle = .inline
        cancel.keyEquivalent = "\u{1b}"
        let title = TaskMenuAppKit.label(
            editingID == nil ? "New View" : "Edit View",
            font: .systemFont(ofSize: 13, weight: .semibold),
            color: .labelColor
        )
        let save = NSButton(title: "Save", target: self, action: #selector(save(_:)))
        save.bezelStyle = .inline
        save.keyEquivalent = "\r"
        header.addArrangedSubview(cancel)
        header.addArrangedSubview(TaskMenuAppKit.spacer())
        header.addArrangedSubview(title)
        header.addArrangedSubview(TaskMenuAppKit.spacer())
        header.addArrangedSubview(save)
        header.translatesAutoresizingMaskIntoConstraints = false

        let form = NSStackView()
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 8
        form.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 12, right: 12)
        form.translatesAutoresizingMaskIntoConstraints = false

        nameField.stringValue = draft.name
        nameField.setAccessibilityLabel("View name")
        let nameBox = fieldBox(nameField)
        form.addArrangedSubview(nameBox)

        form.addArrangedSubview(sectionLabel("Lists"))
        checklistStack.orientation = .vertical
        checklistStack.alignment = .leading
        checklistStack.spacing = 4
        form.addArrangedSubview(checklistStack)

        let defaultLabel = sectionLabel("Add new tasks to")
        defaultListLabel = defaultLabel
        form.addArrangedSubview(defaultLabel)
        defaultListPopup.controlSize = .small
        defaultListPopup.target = self
        defaultListPopup.action = #selector(defaultListChanged(_:))
        defaultListPopup.setAccessibilityLabel("Add new tasks to")
        form.addArrangedSubview(defaultListPopup)
        // A long list or account name is cut short instead of passing the edge.
        defaultListPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        defaultListPopup.trailingAnchor.constraint(lessThanOrEqualTo: form.trailingAnchor, constant: -12).isActive = true

        form.addArrangedSubview(sectionLabel("Sort by"))
        sortPopup.controlSize = .small
        for sort in SavedViewSort.allCases {
            sortPopup.addItem(withTitle: sort.displayName)
            sortPopup.lastItem?.representedObject = sort.rawValue
        }
        sortPopup.selectItem(at: SavedViewSort.allCases.firstIndex(of: draft.sort) ?? 0)
        sortPopup.setAccessibilityLabel("Sort by")
        form.addArrangedSubview(sortPopup)

        completedCheckbox.state = draft.showsCompleted ? .on : .off
        form.addArrangedSubview(completedCheckbox)

        form.addArrangedSubview(sectionLabel("Filter"))
        filterField.stringValue = draft.searchText
        filterField.setAccessibilityLabel("Filter")
        let filterBox = fieldBox(filterField)
        form.addArrangedSubview(filterBox)

        let documentView = FlippedView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(form)
        TaskMenuAppKit.pin(form, to: documentView)
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = documentView
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // Laid out like the task editor: a vertical stack of header,
        // separator and the scrolling form.
        let headerRow = NSView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addSubview(header)
        TaskMenuAppKit.pin(header, to: headerRow, insets: NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
        root.orientation = .vertical
        root.alignment = .width
        root.spacing = 0
        root.addArrangedSubview(headerRow)
        root.addArrangedSubview(TaskMenuAppKit.separator())
        root.addArrangedSubview(scrollView)
        NSLayoutConstraint.activate([
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            scrollView.widthAnchor.constraint(equalTo: root.widthAnchor),
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            // Fields span the page at any window width.
            nameBox.widthAnchor.constraint(equalTo: form.widthAnchor, constant: -24),
            filterBox.widthAnchor.constraint(equalTo: form.widthAnchor, constant: -24),
        ])
        renderChecklist()
        readFields()
        openedDraft = draft
    }

    /// Whether Cancel would drop something.
    var hasChanges: Bool {
        readFields()
        return openedDraft != nil && draft != openedDraft
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if editingID == nil {
            view.window?.makeFirstResponder(nameField)
        }
    }

    // MARK: Checklist

    private func renderChecklist() {
        checklistStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        accountByCheckbox = [:]
        listByCheckbox = [:]
        let accountIDs = draft.accountIDs
        for accountID in accountIDs {
            // One account needs no account row: its lists are the choice.
            if accountIDs.count > 1 {
                let title = accountID.flatMap { accountEmails[$0] } ?? "Google Account"
                let box = NSButton(checkboxWithTitle: title, target: self, action: #selector(accountToggled(_:)))
                box.allowsMixedState = true
                switch draft.check(of: accountID) {
                case .on: box.state = .on
                case .off: box.state = .off
                case .mixed: box.state = .mixed
                }
                let font = NSFont.systemFont(ofSize: 12, weight: .medium)
                box.font = font
                if let account = accounts.first(where: { $0.id == accountID }) {
                    box.attributedTitle = AccountBadge.title(title, of: account, font: font)
                    box.setAccessibilityLabel(title)
                }
                accountByCheckbox[ObjectIdentifier(box)] = accountID
                checklistStack.addArrangedSubview(box)
            }
            for list in draft.lists(of: accountID) {
                let box = NSButton(checkboxWithTitle: list.title, target: self, action: #selector(listToggled(_:)))
                box.state = draft.includes(list.id) ? .on : .off
                box.font = .systemFont(ofSize: 12)
                listByCheckbox[ObjectIdentifier(box)] = list.id
                let row = NSStackView(views: [box])
                row.edgeInsets = NSEdgeInsets(top: 0, left: accountIDs.count > 1 ? 18 : 0, bottom: 0, right: 0)
                checklistStack.addArrangedSubview(row)
            }
        }
        renderDefaultList()
    }

    /// The lists grouped under their accounts' headers when they span
    /// accounts (lists are often all called "My Tasks"); the closed popup
    /// then names the account too. A view of one list has nothing to
    /// choose, so the setting hides.
    private func renderDefaultList() {
        let chosen = draft.chosenLists
        // Built item by item: `addItem(withTitle:)` drops an item whose
        // title is already there, and lists of several accounts share names.
        let menu = NSMenu()
        menu.autoenablesItems = false
        var selected: NSMenuItem?
        for group in AccountListGroups.groups(chosen, accounts: accounts) {
            if let header = group.header {
                menu.addItem(header.menuItem())
            }
            for list in group.lists {
                let item = NSMenuItem(title: list.title, action: #selector(defaultListChanged(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = list.id
                item.indentationLevel = group.header == nil ? 0 : 1
                menu.addItem(item)
                if list.id == draft.resolvedDefaultListID { selected = item }
            }
        }
        defaultListPopup.menu = menu
        if let selected { defaultListPopup.select(selected) }
        updateDefaultListTitle()
        defaultListPopup.isEnabled = !chosen.isEmpty
        let shows = chosen.count > 1
        defaultListPopup.isHidden = !shows
        defaultListLabel?.isHidden = !shows
    }

    /// The closed popup's text: the chosen list, with its account when the
    /// view spans accounts.
    private func updateDefaultListTitle() {
        guard let cell = defaultListPopup.cell as? NSPopUpButtonCell else { return }
        let chosen = draft.chosenLists
        guard let list = chosen.first(where: { $0.id == draft.resolvedDefaultListID }),
              Set(chosen.map(\.accountID)).count > 1
        else {
            cell.usesItemFromMenu = true
            return
        }
        cell.usesItemFromMenu = false
        let shown = NSMenuItem(title: AccountListGroups.title(of: list, among: chosen, accounts: accounts), action: nil, keyEquivalent: "")
        shown.image = accounts.first { $0.id == list.accountID }
            .flatMap { AccountBadge.icon(of: $0) }
        shown.alwaysShowsImage()
        cell.menuItem = shown
    }

    @objc private func accountToggled(_ sender: NSButton) {
        guard let accountID = accountByCheckbox[ObjectIdentifier(sender)] else { return }
        // Clicking a mixed or empty account ticks all of it.
        draft.setAccount(accountID, included: draft.check(of: accountID) != .on)
        renderChecklist()
    }

    @objc private func listToggled(_ sender: NSButton) {
        guard let listID = listByCheckbox[ObjectIdentifier(sender)] else { return }
        draft.setList(listID, included: sender.state == .on)
        renderChecklist()
    }

    @objc private func defaultListChanged(_ sender: Any?) {
        let item = (sender as? NSMenuItem) ?? defaultListPopup.selectedItem
        guard let listID = item?.representedObject as? String else { return }
        draft.defaultListID = listID
        if let item { defaultListPopup.select(item) }
        updateDefaultListTitle()
    }

    // MARK: Save / Cancel

    private func readFields() {
        draft.name = nameField.stringValue
        draft.searchText = filterField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.showsCompleted = completedCheckbox.state == .on
        if let raw = sortPopup.selectedItem?.representedObject as? String, let sort = SavedViewSort(rawValue: raw) {
            draft.sort = sort
        }
    }

    @objc private func save(_ sender: Any?) {
        readFields()
        guard draft.canSave else {
            NSSound.beep()
            view.window?.makeFirstResponder(nameField)
            return
        }
        onSave(draft.makeView(id: editingID ?? UUID()))
    }

    @objc private func cancel(_ sender: Any?) {
        onCancel()
    }

    /// Internal so tests can drive the form.
    var currentDraft: SavedViewDraft { draft }

    /// Whether "Add new tasks to" shows (a view of two or more lists).
    var showsDefaultListSetting: Bool { !defaultListPopup.isHidden }

    /// The "Add new tasks to" menu's items, for tests.
    var defaultListMenuItems: [NSMenuItem] { defaultListPopup.itemArray }

    /// What the closed "Add new tasks to" popup reads.
    var defaultListDisplayTitle: String {
        guard let cell = defaultListPopup.cell as? NSPopUpButtonCell, !cell.usesItemFromMenu else {
            return defaultListPopup.titleOfSelectedItem ?? ""
        }
        return cell.menuItem?.title ?? ""
    }

    /// Ticks or unticks a list, as clicking its checkbox does; for tests.
    func setList(_ listID: String, included: Bool) {
        draft.setList(listID, included: included)
        renderChecklist()
    }

    // MARK: Layout helpers

    private func sectionLabel(_ text: String) -> NSView {
        TaskMenuAppKit.label(text, font: .systemFont(ofSize: 11, weight: .semibold), color: .secondaryLabelColor)
    }

    private func fieldBox(_ field: NSTextField) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 6
        box.layer?.borderWidth = 1
        box.layer?.borderColor = NSColor.separatorColor.cgColor
        box.translatesAutoresizingMaskIntoConstraints = false
        field.font = .systemFont(ofSize: 13)
        box.addSubview(field)
        TaskMenuAppKit.pin(field, to: box, insets: NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8))
        return box
    }
}

/// Lays the form out from the top inside the scroll view.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
