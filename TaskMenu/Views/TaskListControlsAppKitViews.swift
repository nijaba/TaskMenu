import AppKit

@MainActor
final class TaskListHeaderView: NSView {
    var onSelectList: ((String) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onSignOut: (() -> Void)?
    var onSelectSortOrder: ((TaskSortOrder) -> Void)?
    /// A saved view was chosen from the picker.
    var onSelectView: ((UUID) -> Void)?
    /// "New View…" was chosen from the picker.
    var onBeginNewView: (() -> Void)?
    /// "Edit View…" / "Delete View…" in the "…" menu while showing a view.
    var onEditView: (() -> Void)?
    var onDeleteView: (() -> Void)?
    /// The sort menu while showing a view.
    var onSelectViewSort: ((SavedViewSort) -> Void)?
    var onToggleViewShowsCompleted: (() -> Void)?
    var onToggleViewSortReversed: (() -> Void)?
    /// "Reverse order" was chosen; the receiver flips the pane's reverse flag.
    var onToggleSortReversed: (() -> Void)?
    /// "New List…" was chosen from the list picker.
    var onBeginNewList: (() -> Void)?
    /// The account of the "New List…" item last chosen; nil with one
    /// account.
    private(set) var newListAccountID: String?
    /// Enter in the inline new-list field with a trimmed, non-empty title.
    var onCommitNewList: ((String) -> Void)?
    /// Escape or an empty Enter in the inline new-list field.
    var onCancelNewList: (() -> Void)?
    /// "Rename List …" was chosen from the "…" menu.
    var onBeginRenameList: (() -> Void)?
    /// Enter in the rename field with a trimmed title that differs from the
    /// list's current one.
    var onCommitRenameList: ((String) -> Void)?
    /// Escape, or Enter with a blank or unchanged title, in the rename field.
    var onCancelRenameList: (() -> Void)?
    /// "Delete List …" was chosen from the "…" menu.
    var onRequestDeleteList: (() -> Void)?
    /// "Delete" in the header's confirmation.
    var onConfirmDeleteList: (() -> Void)?
    /// "Cancel", Return or Escape in the header's confirmation.
    var onCancelDeleteList: (() -> Void)?
    /// Retitles the sign-out item, which leaves the demo instead.
    var isDemoMode = false
    /// Selected state of the two-column layout button.
    var isSideBySideEnabled = false {
        didSet { updateLayoutButton() }
    }
    /// The two-column layout button was pressed.
    var onToggleSideBySide: (() -> Void)?
    #if DEBUG
    /// Checkmark of the debug-only "Force Offline" item.
    var isForcingOffline = false
    /// "Force Offline" was chosen from the "…" menu.
    var onToggleForceOffline: (() -> Void)?
    #endif
    /// Current sort, reflected as the checkmark in the sort button's menu.
    private var sortOrder: TaskSortOrder = .myOrder
    /// The shown view's sort and completed switch; nil while showing a list.
    private var viewSort: SavedViewSort?
    private var viewShowsCompleted = true
    private var viewSortReversed = false
    /// Each saved view's menu item, matched by identity.
    private var viewIDsByItem: [ObjectIdentifier: UUID] = [:]
    private var lastSelectedViewID: UUID?
    /// Current reverse flag, reflected as the "Reverse order" checkmark.
    private var isSortReversed = false

    private let listPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    /// Hosts both the list picker and the inline new-list field so hiding one
    /// never detaches it from the layout (an `NSStackView` drops hidden
    /// arranged subviews, which would change the header height).
    private let listSwitcherContainer = NSView()
    private let newListContainer = NSView()
    private let newListField = TaskMenuTextField(placeholder: "List name")
    private weak var newListMenuItem: NSMenuItem?
    /// Active while composing: asks for more width than the header has at a
    /// priority just above the picker's hugging, so the field grows to fill
    /// what the buttons leave instead of hugging the hidden picker's title.
    private var newListExpandConstraint: NSLayoutConstraint?
    /// What the inline field is for: naming a new list, or renaming the one
    /// shown.
    private enum ComposerMode: Equatable {
        case none
        case newList
        case rename(originalTitle: String)
    }

    /// Last rendered composer state; visibility and the field's text only
    /// change on transitions so background re-renders never clear typing.
    private var composerMode = ComposerMode.none
    /// The list the "…" menu's Rename and Delete items name, nil without one.
    private var menuListTitle: String?
    private var canRenameList = true
    /// Off while lists can't be created (read-only); `newListNote` says why.
    private var canCreateList = true
    private var newListNote: String?
    private var canDeleteList = false
    private var isDefaultList = false
    /// Replaces the header row while a delete waits for confirmation.
    private let deleteConfirmationView = TaskListDeleteConfirmationView()
    private let mainRow = NSView()
    /// Selected list from the last render, restored after "New List…" moves
    /// the popup's selection onto itself.
    private var lastSelectedListID: String?
    private let refreshButton = TaskMenuActionButton(
        symbolName: "arrow.clockwise",
        pointSize: 14,
        weight: .medium,
        accessibilityDescription: "Refresh tasks"
    )
    private let sortButton = TaskMenuActionButton(
        symbolName: "arrow.up.arrow.down",
        pointSize: 13,
        weight: .medium,
        accessibilityDescription: "Sort tasks"
    )
    private let layoutButton = TaskMenuActionButton(
        symbolName: "rectangle.split.2x1",
        pointSize: 14,
        weight: .medium,
        accessibilityDescription: "Two lists side by side"
    )
    private let overflowButton = TaskMenuActionButton(
        symbolName: "ellipsis",
        pointSize: 15,
        weight: .semibold,
        accessibilityDescription: "More actions"
    )
    private let refreshSpinner = NSProgressIndicator()
    private var refreshSpinnerStopTask: Task<Void, Never>?
    private var representedListIDs: [Int: String] = [:]
    /// Each "New List…" item's account ("" for the single-account item).
    private var newListAccountIDs: [ObjectIdentifier: String] = [:]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func render(
        listTitle: String,
        taskLists: [TaskList],
        selectedListID: String?,
        sortOrder: TaskSortOrder,
        isSortReversed: Bool = false,
        isLoading: Bool,
        isComposingNewList: Bool = false,
        accounts: [GoogleAccount] = [],
        pendingListIDs: Set<String> = [],
        viewSort: SavedViewSort? = nil,
        viewShowsCompleted: Bool = true,
        viewSortReversed: Bool = false,
        savedViews: [SavedView] = [],
        selectedViewID: UUID? = nil,
        offersSavedViews: Bool = false,
        paneAccount: GoogleAccount? = nil,
        isRenamingList: Bool = false,
        canCreateList: Bool = true,
        newListNote: String? = nil,
        canRenameList: Bool = true,
        canDeleteList: Bool = false,
        isDefaultList: Bool = false,
        deleteConfirmation: TaskListDeletionSummary? = nil
    ) {
        self.sortOrder = sortOrder
        self.viewSort = viewSort
        self.viewShowsCompleted = viewShowsCompleted
        self.viewSortReversed = viewSortReversed
        self.isSortReversed = isSortReversed
        updateSortButton()
        lastSelectedListID = selectedListID
        lastSelectedViewID = selectedViewID
        rebuildListMenu(
            taskLists: taskLists, accounts: accounts, selectedListID: selectedListID, pendingListIDs: pendingListIDs,
            savedViews: offersSavedViews ? savedViews : nil, selectedViewID: selectedViewID
        )
        self.paneAccount = paneAccount
        lastListTitle = listTitle
        menuListTitle = taskLists.first { $0.id == selectedListID }?.title
        self.canRenameList = canRenameList
        self.canCreateList = canCreateList
        self.newListNote = newListNote
        self.canDeleteList = canDeleteList
        self.isDefaultList = isDefaultList
        listPopup.attributedTitle = headerTitle(listTitle: listTitle)
        renderAccountBadge()
        // The menu always ends with "New List…", so the picker stays usable
        // with one list, or none.
        listPopup.isEnabled = true
        let mode: ComposerMode = if isRenamingList, let menuListTitle {
            .rename(originalTitle: menuListTitle)
        } else if isComposingNewList {
            .newList
        } else {
            .none
        }
        if mode != composerMode {
            composerMode = mode
            let isComposing = mode != .none
            listPopup.isHidden = isComposing
            newListContainer.isHidden = !isComposing
            newListExpandConstraint?.isActive = isComposing
            if case let .rename(originalTitle) = mode {
                newListField.stringValue = originalTitle
                newListField.setAccessibilityLabel("List name")
            } else {
                newListField.stringValue = ""
                newListField.setAccessibilityLabel("New list name")
            }
            if isComposing {
                focusNewListField(selectingAll: mode != .newList)
            }
        }
        renderDeleteConfirmation(deleteConfirmation)
        refreshButton.isEnabled = !isLoading
        if isLoading {
            showRefreshSpinner()
        } else {
            hideRefreshSpinnerAfterMinimumDelay()
        }
    }

    var isRefreshEnabled: Bool { refreshButton.isEnabled }
    /// For tests: the list picker's "New List…" item.
    var newListMenuItemForTesting: NSMenuItem? { newListMenuItem }
    /// For tests: what a click on the Refresh button does.
    func pressRefresh() { refreshButton.onPress?() }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false

        // The header row and the delete confirmation stack vertically; the
        // stack view drops whichever is hidden, so the header takes the
        // height of the one showing.
        let outerStack = NSStackView()
        outerStack.orientation = .vertical
        outerStack.alignment = .width
        outerStack.spacing = 0
        addSubview(outerStack)
        TaskMenuAppKit.pin(outerStack, to: self)

        mainRow.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        mainRow.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let top = stack.topAnchor.constraint(equalTo: mainRow.topAnchor, constant: Self.fullInsets.top)
        let bottom = mainRow.bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: Self.fullInsets.bottom)
        stackTopConstraint = top
        stackBottomConstraint = bottom
        outerStack.addArrangedSubview(mainRow)
        deleteConfirmationView.isHidden = true
        deleteConfirmationView.onCancel = { [weak self] in
            self?.onCancelDeleteList?()
        }
        deleteConfirmationView.onConfirm = { [weak self] in
            self?.onConfirmDeleteList?()
        }
        outerStack.addArrangedSubview(deleteConfirmationView)
        // `.width` alignment alone lets the question hug its text and sit
        // flush right, so both rows are pinned to the header's full width.
        NSLayoutConstraint.activate([
            top,
            bottom,
            stack.leadingAnchor.constraint(equalTo: mainRow.leadingAnchor, constant: 10),
            mainRow.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: 10),
            mainRow.widthAnchor.constraint(equalTo: outerStack.widthAnchor),
            deleteConfirmationView.widthAnchor.constraint(equalTo: outerStack.widthAnchor)
        ])

        listPopup.isBordered = false
        listPopup.font = .systemFont(ofSize: 14)
        listPopup.controlSize = .regular
        listPopup.target = self
        listPopup.action = #selector(listSelectionChanged(_:))
        listPopup.translatesAutoresizingMaskIntoConstraints = false
        listPopup.setContentHuggingPriority(.defaultLow, for: .horizontal)
        listPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        listPopup.toolTip = "Switch task list"
        listPopup.setAccessibilityLabel("Task list")

        listSwitcherContainer.translatesAutoresizingMaskIntoConstraints = false
        listSwitcherContainer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        listSwitcherContainer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        listSwitcherContainer.addSubview(listPopup)
        TaskMenuAppKit.pin(listPopup, to: listSwitcherContainer)
        let expand = listSwitcherContainer.widthAnchor.constraint(equalToConstant: 10_000)
        expand.priority = .defaultLow + 10
        newListExpandConstraint = expand
        setupNewListComposer()
        accountBadgeView.translatesAutoresizingMaskIntoConstraints = false
        accountBadgeView.identifier = Self.accountBadgeIdentifier
        accountBadgeView.isHidden = true
        accountBadgeView.setContentHuggingPriority(.required, for: .horizontal)
        stack.addArrangedSubview(accountBadgeView)
        stack.addArrangedSubview(listSwitcherContainer)

        openTaskCountLabel.identifier = NSUserInterfaceItemIdentifier("openTaskCount")
        openTaskCountLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        openTaskCountLabel.textColor = .secondaryLabelColor
        openTaskCountLabel.setAccessibilityLabel("Open tasks")
        openTaskCountLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        openTaskCountLabel.setContentHuggingPriority(.required, for: .horizontal)
        openTaskCountLabel.isHidden = true
        stack.addArrangedSubview(openTaskCountLabel)

        stack.addArrangedSubview(TaskMenuAppKit.spacer())
        let layoutButtonContainer = headerIconContainer(layoutButton)
        layoutButtonContainer.identifier = NSUserInterfaceItemIdentifier("layoutButtonContainer")
        self.layoutButtonContainer = layoutButtonContainer
        fullLayoutOnlyViews = [
            refreshControlContainer(),
            layoutButtonContainer,
            headerIconContainer(sortButton)
        ]
        fullLayoutOnlyViews.forEach(stack.addArrangedSubview)
        stack.addArrangedSubview(headerIconContainer(overflowButton))

        refreshButton.onPress = { [weak self] in
            self?.showRefreshSpinner()
            self?.onRefresh?()
        }
        layoutButton.setButtonType(.pushOnPushOff)
        layoutButton.setAccessibilityLabel("Two lists side by side")
        updateLayoutButton()
        layoutButton.onPress = { [weak self] in
            self?.onToggleSideBySide?()
        }
        sortButton.setAccessibilityLabel("Sort tasks")
        sortButton.onPress = { [weak self] in
            self?.showSortMenu()
        }
        overflowButton.onPress = { [weak self] in
            self?.showOverflowMenu()
        }
    }

    private func updateLayoutButton() {
        layoutButton.state = isSideBySideEnabled ? .on : .off
        layoutButton.image = TaskMenuAppKit.symbol(
            isSideBySideEnabled ? "rectangle.split.2x1.fill" : "rectangle.split.2x1",
            pointSize: 14,
            weight: .medium,
            accessibilityDescription: "Two lists side by side"
        )
        layoutButton.contentTintColor = isSideBySideEnabled ? .controlAccentColor : .secondaryLabelColor
        layoutButton.toolTip = isSideBySideEnabled ? "Show one list" : "Show two lists side by side"
    }

    /// Tints the sort button whenever the list is not in plain My order, so a
    /// reordered list is recognizable without opening the menu, and names the
    /// current sort in its tooltip.
    private func updateSortButton() {
        let isDefault = sortOrder == .myOrder && !isSortReversed
        // nil keeps the same tint as the neighbouring header buttons.
        sortButton.contentTintColor = isDefault ? nil : .controlAccentColor
        sortButton.toolTip = isSortReversed
            ? "Sorted by \(sortOrder.displayName), reversed"
            : "Sorted by \(sortOrder.displayName)"
    }

    /// The inline field that replaces the picker while a list is being named.
    /// It sits inside `listSwitcherContainer` at a fixed height so the header
    /// keeps the picker's height whichever of the two is showing.
    private func setupNewListComposer() {
        newListContainer.wantsLayer = true
        newListContainer.layer?.cornerRadius = 7
        newListContainer.layer?.borderWidth = 1
        newListContainer.translatesAutoresizingMaskIntoConstraints = false
        newListContainer.isHidden = true
        applyBackgroundColors()

        newListField.font = .systemFont(ofSize: 13)
        newListField.setAccessibilityLabel("New list name")
        newListField.onCommit = { [weak self] _ in
            self?.commitNewList()
        }
        newListField.onEscape = { [weak self] in
            self?.cancelComposer()
        }
        newListContainer.addSubview(newListField)
        TaskMenuAppKit.pin(
            newListField,
            to: newListContainer,
            insets: NSEdgeInsets(top: 2, left: 8, bottom: 2, right: 8)
        )

        listSwitcherContainer.addSubview(newListContainer)
        NSLayoutConstraint.activate([
            newListContainer.leadingAnchor.constraint(equalTo: listSwitcherContainer.leadingAnchor),
            newListContainer.trailingAnchor.constraint(equalTo: listSwitcherContainer.trailingAnchor),
            newListContainer.centerYAnchor.constraint(equalTo: listSwitcherContainer.centerYAnchor),
            newListContainer.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyBackgroundColors()
    }

    /// Layer colors are resolved CGColors; reapply them when the effective
    /// appearance changes so light/dark switches don't leave stale colors.
    private func applyBackgroundColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            newListContainer.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.7).cgColor
            newListContainer.layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.62).cgColor
        }
    }

    /// Deferred so the field is in the window before it claims first responder.
    /// Re-entering an active editing session would select the existing text,
    /// and a composer closed again before this runs must not take focus while
    /// hidden. A rename starts with the whole title selected, so typing
    /// replaces it.
    private func focusNewListField(selectingAll: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.composerMode != .none, let window = self.window else { return }
            if let editor = self.newListField.currentEditor(), window.firstResponder === editor {
                return
            }
            window.makeFirstResponder(self.newListField)
            if selectingAll {
                self.newListField.currentEditor()?.selectAll(nil)
            } else {
                // Typing goes after anything already there.
                let end = self.newListField.stringValue.utf16.count
                self.newListField.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
            }
        }
    }

    /// Enter in the inline field. A blank title, or a rename that keeps the
    /// current one, cancels instead.
    private func commitNewList() {
        let title = newListField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        switch composerMode {
        case .none:
            return
        case .newList:
            guard !title.isEmpty else {
                onCancelNewList?()
                return
            }
            onCommitNewList?(title)
        case let .rename(originalTitle):
            guard !title.isEmpty, title != originalTitle else {
                onCancelRenameList?()
                return
            }
            onCommitRenameList?(title)
        }
    }

    private func cancelComposer() {
        switch composerMode {
        case .none:
            return
        case .newList:
            onCancelNewList?()
        case .rename:
            onCancelRenameList?()
        }
    }

    /// Swaps the header row for the confirmation, or back. The confirmation
    /// takes focus so Return and Escape reach it rather than the quick-add
    /// field.
    private func renderDeleteConfirmation(_ summary: TaskListDeletionSummary?) {
        let wasShowing = !deleteConfirmationView.isHidden
        if let summary {
            deleteConfirmationView.render(summary)
        }
        guard (summary != nil) != wasShowing else { return }
        mainRow.isHidden = summary != nil
        deleteConfirmationView.isHidden = summary == nil
        deleteConfirmationView.setDefaultButtonEnabled(summary != nil)
        if summary != nil {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.deleteConfirmationView.isHidden else { return }
                self.window?.makeFirstResponder(self.deleteConfirmationView)
            }
        }
    }

    /// Builds the picker from `TaskListPicker.entries`: today's flat menu
    /// with one account, lists grouped under each account's email with two
    /// or more.
    /// The account of the shown list, with two or more accounts.
    private var paneAccount: GoogleAccount?
    /// Before the list name: the account's color, with two or more accounts.
    private let accountBadgeView = NSImageView()
    static let accountBadgeIdentifier = NSUserInterfaceItemIdentifier("paneAccountBadge")

    private func renderAccountBadge() {
        guard let paneAccount else {
            accountBadgeView.isHidden = true
            accountBadgeView.toolTip = nil
            listPopup.toolTip = "Switch task list"
            return
        }
        let name = paneAccount.shortName.map { "\($0) (\(paneAccount.email ?? ""))" } ?? paneAccount.displayName
        accountBadgeView.image = AccountBadge.icon(paneAccount.iconName, colorHex: paneAccount.colorHex, pointSize: 12)
        accountBadgeView.isHidden = false
        accountBadgeView.toolTip = name
        accountBadgeView.setAccessibilityLabel("Account \(paneAccount.displayName)")
        listPopup.toolTip = name
    }

    private func rebuildListMenu(
        taskLists: [TaskList],
        accounts: [GoogleAccount],
        selectedListID: String?,
        pendingListIDs: Set<String>,
        savedViews: [SavedView]?,
        selectedViewID: UUID?
    ) {
        representedListIDs = [:]
        viewIDsByItem = [:]
        newListAccountIDs = [:]
        newListMenuItem = nil
        let menu = NSMenu()
        menu.autoenablesItems = false

        for entry in TaskListPicker.entries(taskLists: taskLists, accounts: accounts, savedViews: savedViews) {
            switch entry {
            case .header(let title, let toolTip, let colorHex, let iconName):
                let item = NSMenuItem.sectionHeader(title: title)
                item.toolTip = toolTip
                item.image = AccountBadge.icon(iconName, colorHex: colorHex, pointSize: 11)
                menu.addItem(item)
            case .list(let id, let title):
                let item = NSMenuItem(title: title, action: #selector(listMenuItemSelected(_:)), keyEquivalent: "")
                item.target = self
                item.state = id == selectedListID ? .on : .off
                item.representedObject = id
                // Indented under its account's header.
                item.indentationLevel = accounts.count > 1 ? 1 : 0
                if pendingListIDs.contains(id) {
                    // Created offline; Google has not created it yet.
                    item.image = NSImage(
                        systemSymbolName: PendingEditPresentation.pendingMarkerSymbol,
                        accessibilityDescription: PendingEditPresentation.pendingMarkerLabel
                    )
                    item.toolTip = PendingEditPresentation.pendingMarkerLabel
                }
                menu.addItem(item)
            case .separator:
                menu.addItem(.separator())
            case .newList(let accountID, let title):
                // `representedObject` stays nil so `listSelectionChanged(_:)`
                // never treats it as a list; it is matched by identity.
                let item = NSMenuItem(title: title, action: #selector(newListMenuItemSelected(_:)), keyEquivalent: "")
                item.target = self
                item.isEnabled = true
                menu.addItem(item)
                newListAccountIDs[ObjectIdentifier(item)] = accountID ?? ""
                if newListMenuItem == nil {
                    newListMenuItem = item
                }
            case .view(let id, let title):
                let item = NSMenuItem(title: title, action: #selector(viewMenuItemSelected(_:)), keyEquivalent: "")
                item.target = self
                item.state = id == selectedViewID ? .on : .off
                item.indentationLevel = 1
                item.image = TaskMenuAppKit.symbol("square.stack", pointSize: 12)
                viewIDsByItem[ObjectIdentifier(item)] = id
                menu.addItem(item)
            case .newView(let title):
                let item = NSMenuItem(title: title, action: #selector(newViewMenuItemSelected(_:)), keyEquivalent: "")
                item.target = self
                item.indentationLevel = 1
                menu.addItem(item)
                viewIDsByItem[ObjectIdentifier(item)] = Self.newViewMarker
            }
        }

        listPopup.menu = menu
        if let selectedViewID,
           let selectedIndex = menu.items.firstIndex(where: { viewIDsByItem[ObjectIdentifier($0)] == selectedViewID }) {
            listPopup.selectItem(at: selectedIndex)
        } else if let selectedIndex = menu.items.firstIndex(where: { ($0.representedObject as? String) == selectedListID }) {
            listPopup.selectItem(at: selectedIndex)
        }
    }

    private func headerTitle(listTitle: String) -> NSAttributedString {
        NSAttributedString(
            string: listTitle,
            attributes: [
                .font: NSFont.systemFont(ofSize: isTiny ? 12 : 14),
                .foregroundColor: NSColor.labelColor
            ]
        )
    }

    private func headerIconContainer(_ button: NSButton) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(button)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 26),
            container.heightAnchor.constraint(equalToConstant: 24),
            button.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            button.widthAnchor.constraint(equalToConstant: 26),
            button.heightAnchor.constraint(equalToConstant: 24)
        ])
        return container
    }

    private func refreshControlContainer() -> NSView {
        refreshSpinner.style = .spinning
        refreshSpinner.controlSize = .small
        refreshSpinner.setAccessibilityLabel("Refreshing tasks")
        refreshSpinner.isDisplayedWhenStopped = false
        refreshSpinner.isHidden = true
        refreshSpinner.translatesAutoresizingMaskIntoConstraints = false

        let container = headerIconContainer(refreshButton)
        container.addSubview(refreshSpinner)
        NSLayoutConstraint.activate([
            refreshSpinner.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            refreshSpinner.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        return container
    }

    private func showRefreshSpinner() {
        refreshSpinnerStopTask?.cancel()
        refreshSpinnerStopTask = nil
        refreshButton.isHidden = true
        refreshSpinner.isHidden = false
        refreshSpinner.startAnimation(nil)
    }

    private func hideRefreshSpinnerAfterMinimumDelay() {
        guard !refreshSpinner.isHidden else { return }
        refreshSpinnerStopTask?.cancel()
        refreshSpinnerStopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !Task.isCancelled else { return }
            self.refreshSpinner.stopAnimation(nil)
            self.refreshSpinner.isHidden = true
            self.refreshButton.isHidden = false
            self.refreshSpinnerStopTask = nil
        }
    }

    /// Builds the sort button's menu. Kept separate from `showSortMenu()` so
    /// tests can inspect the items without popping a tracking menu.
    func sortMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let viewSort {
            // A view's sort and completed switch are saved with the view.
            for sort in SavedViewSort.allCases {
                let item = ClosureMenuItem(title: sort.displayName) { [weak self] in
                    self?.onSelectViewSort?(sort)
                }
                item.state = sort == viewSort ? .on : .off
                menu.addItem(item)
            }
            menu.addItem(.separator())
            let reverse = ClosureMenuItem(title: "Reverse order") { [weak self] in
                self?.onToggleViewSortReversed?()
            }
            reverse.state = viewSortReversed ? .on : .off
            menu.addItem(reverse)
            let completed = ClosureMenuItem(title: "Show Completed Tasks") { [weak self] in
                self?.onToggleViewShowsCompleted?()
            }
            completed.state = viewShowsCompleted ? .on : .off
            menu.addItem(completed)
            return menu
        }
        for order in TaskSortOrder.allCases {
            let item = ClosureMenuItem(title: order.displayName) { [weak self] in
                self?.onSelectSortOrder?(order)
            }
            item.state = order == sortOrder ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let reverseItem = ClosureMenuItem(title: "Reverse order") { [weak self] in
            self?.onToggleSortReversed?()
        }
        reverseItem.state = isSortReversed ? .on : .off
        menu.addItem(reverseItem)
        return menu
    }

    private func showSortMenu() {
        let menu = sortMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sortButton.bounds.height + 4), in: sortButton)
    }

    /// Builds the "…" menu. Kept separate from `showOverflowMenu()` so tests can
    /// inspect the items without popping a tracking menu.
    /// The window entry at the top of the "…" menu.
    enum WindowMenuItem: Equatable {
        case none
        /// In the popover: opens the resizable window.
        case openInWindow
        /// In the window: the Keep on Top setting, checked when on.
        case keepOnTop(Bool)
    }

    var windowMenuItem: WindowMenuItem = .none
    /// The two-lists button. The resizable window hides it: its panes come
    /// from the "…" menu instead.
    var showsLayoutButton = true {
        didSet { layoutButtonContainer?.isHidden = isTiny || !showsLayoutButton }
    }
    private var layoutButtonContainer: NSView?
    /// In the window's pane layout: a drag that starts on the header's empty
    /// space picks the pane up, to dock it beside another one.
    var onBeginPaneDrag: ((NSEvent) -> Void)?
    private var paneDragStart: NSPoint?
    var onOpenInWindow: (() -> Void)?
    var onToggleKeepOnTop: (() -> Void)?
    /// In the window: Text Size and the pane commands, listed after Keep on Top.
    var windowMenuExtraItems: (() -> [NSMenuItem])?
    /// Bulk items for the current multi-selection, listed first in "…".
    var selectionMenuItems: (() -> [NSMenuItem])?
    /// Tiny tier of the window: the list name, the open-task count and "…"
    /// only. Refresh, sort and the two-list button come back when it grows.
    var isTiny = false {
        didSet {
            guard isTiny != oldValue else { return }
            updateTinyLayout()
        }
    }
    var openTaskCount = 0 {
        didSet { openTaskCountLabel.stringValue = "\(openTaskCount)" }
    }
    private let openTaskCountLabel = NSTextField(labelWithString: "0")
    /// Header controls the tiny tier hides.
    private var fullLayoutOnlyViews: [NSView] = []

    private static let fullInsets = (top: CGFloat(9), bottom: CGFloat(8))
    /// Tiny: about 29 pt tall instead of 41.
    private static let tinyInsets = (top: CGFloat(3), bottom: CGFloat(2))
    private var stackTopConstraint: NSLayoutConstraint?
    private var stackBottomConstraint: NSLayoutConstraint?
    private var lastListTitle = ""

    private func updateTinyLayout() {
        fullLayoutOnlyViews.forEach { $0.isHidden = isTiny }
        layoutButtonContainer?.isHidden = isTiny || !showsLayoutButton
        openTaskCountLabel.isHidden = !isTiny
        openTaskCountLabel.font = .monospacedDigitSystemFont(ofSize: isTiny ? 11 : 12, weight: .medium)
        let insets = isTiny ? Self.tinyInsets : Self.fullInsets
        stackTopConstraint?.constant = insets.top
        stackBottomConstraint?.constant = insets.bottom
        listPopup.controlSize = isTiny ? .small : .regular
        listPopup.font = .systemFont(ofSize: isTiny ? 12 : 14)
        listPopup.attributedTitle = headerTitle(listTitle: lastListTitle)
    }

    // MARK: - Pane dragging

    override func mouseDown(with event: NSEvent) {
        guard onBeginPaneDrag != nil else {
            super.mouseDown(with: event)
            return
        }
        paneDragStart = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = paneDragStart, let onBeginPaneDrag else {
            super.mouseDragged(with: event)
            return
        }
        let location = event.locationInWindow
        guard abs(location.x - start.x) > 4 || abs(location.y - start.y) > 4 else { return }
        paneDragStart = nil
        onBeginPaneDrag(event)
    }

    override func mouseUp(with event: NSEvent) {
        paneDragStart = nil
        super.mouseUp(with: event)
    }

    func overflowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if viewSort != nil {
            menu.addItem(ClosureMenuItem(title: "Edit View…") { [weak self] in
                self?.onEditView?()
            })
            menu.addItem(ClosureMenuItem(title: "Delete View…") { [weak self] in
                self?.onDeleteView?()
            })
            menu.addItem(.separator())
        }
        let selectionItems = selectionMenuItems?() ?? []
        if !selectionItems.isEmpty {
            selectionItems.forEach(menu.addItem)
            menu.addItem(.separator())
        }

        switch windowMenuItem {
        case .none:
            break
        case .openInWindow:
            menu.addItem(ClosureMenuItem(title: "Open in Window") { [weak self] in
                self?.onOpenInWindow?()
            })
            menu.addItem(.separator())
        case let .keepOnTop(isOn):
            let item = ClosureMenuItem(title: "Keep on Top") { [weak self] in
                self?.onToggleKeepOnTop?()
            }
            item.state = isOn ? .on : .off
            menu.addItem(item)
            let extras = windowMenuExtraItems?() ?? []
            if !extras.isEmpty {
                extras.forEach(menu.addItem)
            }
            menu.addItem(.separator())
        }

        menu.addItem(ClosureMenuItem(title: "Settings…") { [weak self] in
            self?.onOpenSettings?()
        })
        if let menuListTitle {
            menu.addItem(.separator())
            let renameItem = ClosureMenuItem(
                title: TaskListManagementPresentation.renameMenuTitle(listTitle: menuListTitle)
            ) { [weak self] in
                self?.onBeginRenameList?()
            }
            // Off while the list is read-only (saved tasks shown offline).
            renameItem.isEnabled = canRenameList
            menu.addItem(renameItem)
            let deleteItem = ClosureMenuItem(
                title: TaskListManagementPresentation.deleteMenuTitle(listTitle: menuListTitle)
            ) { [weak self] in
                self?.onRequestDeleteList?()
            }
            deleteItem.isEnabled = canDeleteList && !isDefaultList
            if isDefaultList {
                deleteItem.subtitle = TaskListManagementPresentation.defaultListDeleteNote
            }
            menu.addItem(deleteItem)
            menu.addItem(.separator())
        }
        menu.addItem(ClosureMenuItem(title: isDemoMode ? "Exit demo" : "Sign out") { [weak self] in
            self?.onSignOut?()
        })
        #if DEBUG
        if !isDemoMode {
            let forceOffline = ClosureMenuItem(title: "Force Offline") { [weak self] in
                self?.onToggleForceOffline?()
            }
            forceOffline.state = isForcingOffline ? .on : .off
            menu.addItem(forceOffline)
        }
        #endif
        menu.addItem(ClosureMenuItem(title: "Quit") {
            NSApplication.shared.terminate(nil)
        })
        return menu
    }

    private func showOverflowMenu() {
        let menu = overflowMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: overflowButton.bounds.height + 4), in: overflowButton)
    }

    /// Marks "New View…" among `viewIDsByItem`.
    private static let newViewMarker = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    @objc private func viewMenuItemSelected(_ sender: NSMenuItem) {
        guard let id = viewIDsByItem[ObjectIdentifier(sender)], id != Self.newViewMarker else { return }
        onSelectView?(id)
    }

    @objc private func newViewMenuItemSelected(_ sender: NSMenuItem) {
        restoreSelectionAfterMenuAction()
        onBeginNewView?()
    }

    private func restoreSelectionAfterMenuAction() {
        if let lastSelectedViewID,
           let index = listPopup.itemArray.firstIndex(where: { viewIDsByItem[ObjectIdentifier($0)] == lastSelectedViewID }) {
            listPopup.selectItem(at: index)
        } else if let lastSelectedListID,
           let index = listPopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == lastSelectedListID }) {
            listPopup.selectItem(at: index)
        }
    }

    @objc private func listSelectionChanged(_ sender: NSPopUpButton) {
        if let selectedItem = sender.selectedItem, let id = viewIDsByItem[ObjectIdentifier(selectedItem)] {
            // Views and "New View…" are handled by their own item actions;
            // AppKit may send both, and both paths are idempotent upstream.
            if id == Self.newViewMarker {
                restoreSelectionAfterMenuAction()
                onBeginNewView?()
            } else {
                onSelectView?(id)
            }
        } else if let listID = sender.selectedItem?.representedObject as? String {
            onSelectList?(listID)
        } else if let selectedItem = sender.selectedItem,
                  let accountID = newListAccountIDs[ObjectIdentifier(selectedItem)] {
            // AppKit may dispatch through the item's action, the popup's
            // action, or both; the controller side is idempotent.
            beginNewList(accountID: accountID.isEmpty ? nil : accountID)
        }
    }

    @objc private func listMenuItemSelected(_ sender: NSMenuItem) {
        guard let listID = sender.representedObject as? String else { return }
        onSelectList?(listID)
    }

    @objc private func newListMenuItemSelected(_ sender: NSMenuItem) {
        let accountID = newListAccountIDs[ObjectIdentifier(sender)] ?? ""
        beginNewList(accountID: accountID.isEmpty ? nil : accountID)
    }

    private func beginNewList(accountID: String?) {
        // The popup just moved its selection to "New List…"; put it back on
        // the current list so nothing flashes when the picker returns.
        if let lastSelectedListID,
           let index = listPopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == lastSelectedListID }) {
            listPopup.selectItem(at: index)
        } else {
            listPopup.select(nil)
        }
        newListAccountID = accountID
        onBeginNewList?()
    }
}

/// The header's "Delete …?" question: what the list holds, Cancel as the
/// default button, and a destructive Delete. Return and Escape cancel; only a
/// click on Delete deletes.
@MainActor
final class TaskListDeleteConfirmationView: NSView {
    var onCancel: (() -> Void)?
    var onConfirm: (() -> Void)?

    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private let deleteButton = NSButton(title: "Delete", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    func render(_ summary: TaskListDeletionSummary) {
        titleLabel.stringValue = TaskListManagementPresentation.deleteConfirmationTitle(for: summary)
        detailLabel.stringValue = TaskListManagementPresentation.deleteConfirmationDetail(for: summary)
        setAccessibilityLabel(titleLabel.stringValue)
    }

    /// Return belongs to Cancel only while the question shows, so a hidden
    /// confirmation never claims the key from the rest of the window.
    func setDefaultButtonEnabled(_ enabled: Bool) {
        cancelButton.keyEquivalent = enabled ? "\r" : ""
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53, 36, 76: // Escape, Return, keypad Enter
            onCancel?()
        default:
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.maximumNumberOfLines = 2
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.maximumNumberOfLines = 2
        for label in [titleLabel, detailLabel] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            // Below the page stack's 260 edge constraints: a label hugging
            // its text at 250 would otherwise pull the whole header in from
            // the leading edge.
            label.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        }

        cancelButton.bezelStyle = .push
        cancelButton.controlSize = .small
        cancelButton.target = self
        cancelButton.action = #selector(cancelPressed)
        deleteButton.bezelStyle = .push
        deleteButton.controlSize = .small
        deleteButton.hasDestructiveAction = true
        deleteButton.bezelColor = .systemRed
        deleteButton.target = self
        deleteButton.action = #selector(deletePressed)

        let buttons = NSStackView(views: [TaskMenuAppKit.spacer(), cancelButton, deleteButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [titleLabel, detailLabel, buttons])
        stack.orientation = .vertical
        // Full width, so the labels wrap instead of widening the popover.
        stack.alignment = .width
        stack.spacing = 4
        stack.setCustomSpacing(8, after: detailLabel)
        addSubview(stack)
        TaskMenuAppKit.pin(stack, to: self, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        NSLayoutConstraint.activate([
            titleLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            detailLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        applyBackgroundColor()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyBackgroundColor()
    }

    /// A light red wash marks the header as asking about something
    /// destructive; resolved per appearance like the other layer colors.
    private func applyBackgroundColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.08).cgColor
        }
    }

    @objc private func cancelPressed() {
        onCancel?()
    }

    @objc private func deletePressed() {
        onConfirm?()
    }
}

@MainActor
final class TaskQuickAddView: NSView {
    var onCommit: ((String) -> Void)?
    var onEscapeWithEmptyField: (() -> Void)?

    private let container = NSView()
    private let field = TaskMenuTextField(placeholder: "")
    /// In a view: picks another of its lists for the next task only.
    private let targetButton = TaskMenuActionButton(
        symbolName: "list.bullet",
        pointSize: 12,
        weight: .medium,
        accessibilityDescription: "Add to another list"
    )
    private var defaultTitle = ""
    private var targetLists: [TaskList] = []
    /// The list picked for the next task; nil adds to the default.
    private(set) var targetListID: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// `targetLists` (a view's lists) shows the menu that picks another
    /// list for one task; empty hides it.
    /// Names the list a task goes to: the picked list's id, or nil for the
    /// default. Unset, the placeholder names the list title.
    var titleForTarget: ((String?) -> String)?

    /// The field's placeholder, for tests.
    var placeholder: String { field.placeholderString ?? "" }

    /// Whether the button that picks another list shows.
    var isTargetButtonShown: Bool { !targetButton.isHidden }

    /// Refreshes the placeholder, e.g. when the selection changes.
    func refreshPlaceholder() {
        updatePlaceholder()
    }

    private var accounts: [GoogleAccount] = []

    /// `accounts` groups the list menu under account headers when the lists
    /// span two or more of them.
    func render(listTitle: String, targetLists: [TaskList] = [], accounts: [GoogleAccount] = []) {
        defaultTitle = listTitle
        self.targetLists = targetLists
        self.accounts = accounts
        if let targetListID, !targetLists.contains(where: { $0.id == targetListID }) {
            self.targetListID = nil
        }
        targetButton.isHidden = targetLists.count < 2
        updatePlaceholder()
    }

    /// The list picked for this task, reset to the default for the next.
    func takeTargetListID() -> String? {
        defer {
            targetListID = nil
            updatePlaceholder()
        }
        return targetListID
    }

    private func updatePlaceholder() {
        let title = titleForTarget?(targetListID)
            ?? targetLists.first { $0.id == targetListID }?.title
            ?? defaultTitle
        field.placeholderString = "Add a task to \(title)"
    }

    /// Built separately so tests can read it. Lists of two or more accounts
    /// are grouped under their account's header.
    func targetMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for group in AccountListGroups.groups(targetLists, accounts: accounts) {
            if let header = group.header {
                menu.addItem(header.menuItem())
            }
            for list in group.lists {
                let item = ClosureMenuItem(title: list.title) { [weak self] in
                    self?.targetListID = list.id
                    self?.updatePlaceholder()
                    self?.focusField()
                }
                item.state = list.id == targetListID ? .on : .off
                item.indentationLevel = group.header == nil ? 0 : 1
                menu.addItem(item)
            }
        }
        return menu
    }

    var isFieldEnabled: Bool { field.isEnabled }

    func focusField() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.field)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyBackgroundColors()
    }

    /// Layer colors are resolved CGColors; reapply them when the effective
    /// appearance changes so light/dark switches don't leave stale colors.
    private func applyBackgroundColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.28).cgColor
            container.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.7).cgColor
            container.layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.62).cgColor
        }
    }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        container.wantsLayer = true
        container.layer?.cornerRadius = 7
        container.layer?.borderWidth = 1
        container.translatesAutoresizingMaskIntoConstraints = false
        applyBackgroundColors()

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 7
        container.addSubview(stack)
        TaskMenuAppKit.pin(
            stack,
            to: container,
            insets: NSEdgeInsets(top: 5, left: 9, bottom: 5, right: 8)
        )

        let plus = NSImageView(image: TaskMenuAppKit.symbol("plus", pointSize: 12, weight: .medium) ?? NSImage())
        plus.contentTintColor = .tertiaryLabelColor
        plus.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            plus.widthAnchor.constraint(equalToConstant: 12),
            plus.heightAnchor.constraint(equalToConstant: 12)
        ])
        stack.addArrangedSubview(plus)

        field.font = .systemFont(ofSize: 13)
        field.setAccessibilityLabel("Add a task")
        field.onCommit = { [weak self] _ in
            self?.commit()
        }
        field.onEscape = { [weak self] in
            self?.handleEscape()
        }
        stack.addArrangedSubview(field)
        targetButton.isHidden = true
        targetButton.toolTip = "Add the next task to another list of this view"
        targetButton.onPress = { [weak self] in
            guard let self else { return }
            targetMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: targetButton.bounds.height + 4), in: targetButton)
        }
        stack.addArrangedSubview(targetButton)

        addSubview(container)
        TaskMenuAppKit.pin(
            container,
            to: self,
            insets: NSEdgeInsets(top: 9, left: 10, bottom: 9, right: 10)
        )
    }

    private func commit() {
        let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        field.stringValue = ""
        onCommit?(title)
        focusField()
    }

    private func handleEscape() {
        if field.stringValue.isEmpty {
            onEscapeWithEmptyField?()
        } else {
            field.stringValue = ""
        }
    }
}

@MainActor
final class TaskSearchBarView: NSView {
    var onSearchTextChange: ((String) -> Void)?
    var onEscapeWithEmptyField: (() -> Void)?

    private let container = NSView()
    private let field = TaskMenuTextField(placeholder: "Filter tasks…")
    private let resultCountLabel = TaskMenuAppKit.label(
        "",
        font: .systemFont(ofSize: 11),
        color: .secondaryLabelColor
    )
    private let clearButton = TaskMenuActionButton(
        symbolName: "xmark.circle.fill",
        pointSize: 11,
        weight: .regular,
        accessibilityDescription: "Clear filter"
    )

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func render(searchText: String, isSearching: Bool, resultCount: Int) {
        if field.stringValue != searchText {
            field.stringValue = searchText
        }
        clearButton.isHidden = searchText.isEmpty
        resultCountLabel.isHidden = !isSearching
        resultCountLabel.stringValue = searchResultCountText(resultCount)
    }

    /// Mirrors `TaskQuickAddView.focusField()`. Making the field first responder
    /// selects any existing filter text, which is the expected ⌘F behavior.
    func focusField() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.field)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyBackgroundColors()
    }

    /// Layer colors are resolved CGColors; reapply them when the effective
    /// appearance changes so light/dark switches don't leave stale colors.
    private func applyBackgroundColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            container.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.7).cgColor
            container.layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.62).cgColor
        }
    }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false

        container.wantsLayer = true
        container.layer?.cornerRadius = 7
        container.layer?.borderWidth = 1
        container.translatesAutoresizingMaskIntoConstraints = false
        applyBackgroundColors()

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 7
        container.addSubview(stack)
        TaskMenuAppKit.pin(
            stack,
            to: container,
            insets: NSEdgeInsets(top: 5, left: 9, bottom: 5, right: 8)
        )

        let magnifier = NSImageView(
            image: TaskMenuAppKit.symbol("magnifyingglass", pointSize: 12, weight: .medium) ?? NSImage()
        )
        magnifier.contentTintColor = .tertiaryLabelColor
        magnifier.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            magnifier.widthAnchor.constraint(equalToConstant: 12),
            magnifier.heightAnchor.constraint(equalToConstant: 12)
        ])
        stack.addArrangedSubview(magnifier)

        field.font = .systemFont(ofSize: 13)
        field.setAccessibilityLabel("Filter tasks")
        field.onChange = { [weak self] text in
            self?.onSearchTextChange?(text)
        }
        field.onEscape = { [weak self] in
            self?.handleEscape()
        }
        stack.addArrangedSubview(field)

        resultCountLabel.isHidden = true
        stack.addArrangedSubview(resultCountLabel)

        clearButton.refusesFirstResponder = true
        clearButton.contentTintColor = .secondaryLabelColor
        clearButton.isHidden = true
        clearButton.onPress = { [weak self] in
            self?.clear()
        }
        NSLayoutConstraint.activate([
            clearButton.widthAnchor.constraint(equalToConstant: 16),
            clearButton.heightAnchor.constraint(equalToConstant: 16)
        ])
        stack.addArrangedSubview(clearButton)

        addSubview(container)
        TaskMenuAppKit.pin(
            container,
            to: self,
            insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        )
    }

    private func clear() {
        field.stringValue = ""
        onSearchTextChange?("")
    }

    private func handleEscape() {
        if field.stringValue.isEmpty {
            onEscapeWithEmptyField?()
        } else {
            clear()
        }
    }
}
