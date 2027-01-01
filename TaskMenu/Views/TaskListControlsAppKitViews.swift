import AppKit

@MainActor
final class TaskListHeaderView: NSView, NSMenuDelegate {
    var onSelectList: ((String) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onSignOut: (() -> Void)?
    var onSelectSortOrder: ((TaskSortOrder) -> Void)?
    /// A saved view was chosen from the picker.
    var onSelectView: ((UUID) -> Void)?
    /// "New View…" was chosen from the picker.
    var onBeginNewView: (() -> Void)?
    /// "Edit View…" / "Delete View…" in the list picker while showing a view.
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
    /// "Rename List…" was chosen from the list picker.
    var onBeginRenameList: (() -> Void)?
    /// Enter in the rename field with a trimmed title that differs from the
    /// list's current one.
    var onCommitRenameList: ((String) -> Void)?
    /// Escape, or Enter with a blank or unchanged title, in the rename field.
    var onCancelRenameList: (() -> Void)?
    /// Asks before something typed is dropped; unset, it is dropped at once.
    var confirmDiscard: AlertService.ConfirmDiscard = { _, discard in discard() }
    /// "Delete List…" was chosen from the list picker.
    var onRequestDeleteList: (() -> Void)?
    /// Retitles the sign-out item, which leaves the demo instead.
    var isDemoMode = false
    /// Selected state of the two-column layout button.
    var isSideBySideEnabled = false {
        didSet { updateLayoutButton() }
    }
    /// The two-column layout button was pressed.
    var onToggleSideBySide: (() -> Void)?
    /// Whether the popover is pinned open.
    var isPinned = false {
        didSet { updatePinButton() }
    }
    /// The pin button was pressed.
    var onTogglePin: (() -> Void)?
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

    private let listPopup = ListPickerButton(frame: .zero, pullsDown: false)
    /// Hosts both the list picker and the inline new-list field so hiding one
    /// never detaches it from the layout (an `NSStackView` drops hidden
    /// arranged subviews, which would change the header height).
    private let listSwitcherContainer = NSView()
    private let newListContainer = NSView()
    private let newListField = TaskMenuTextField(placeholder: "List name")
    /// The picker's items that act instead of switching lists.
    private weak var newListMenuItem: NSMenuItem?
    private weak var renameListMenuItem: NSMenuItem?
    private weak var deleteListMenuItem: NSMenuItem?
    private weak var editViewMenuItem: NSMenuItem?
    private weak var deleteViewMenuItem: NSMenuItem?
    /// Active while composing: asks for more width than the header has at a
    /// priority just above the picker's hugging, so the field grows to fill
    /// what the buttons leave instead of hugging the hidden picker's title.
    private var newListExpandConstraint: NSLayoutConstraint?
    /// What the inline field is for: naming a new list, or renaming the one
    /// shown.
    private enum ComposerMode: Equatable {
        case none
        case newList
        case rename(listID: String, originalTitle: String)

        /// Whether `other` is the same edit, though perhaps of a list that
        /// got another title meanwhile.
        func isSameEdit(as other: ComposerMode) -> Bool {
            if case let .rename(listID, _) = self, case let .rename(otherListID, _) = other {
                return listID == otherListID
            }
            return self == other
        }
    }

    /// Last rendered composer state; visibility and the field's text only
    /// change on transitions so background re-renders never clear typing.
    private var composerMode = ComposerMode.none
    /// Names still being typed when their field closed without an answer
    /// (another list, a task opened): back when it opens again. By the ID of
    /// the list being renamed, "" for a new one.
    private var unfinishedNames: [String: String] = [:]
    private var canRenameList = true
    private var canDeleteList = false
    private var isDefaultList = false
    /// Selected list from the last render, restored after "New List…",
    /// "Rename List…" or "Delete List…" moves the popup's selection onto itself.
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
    private let pinButton = TaskMenuActionButton(
        symbolName: "pin",
        pointSize: 13,
        weight: .medium,
        accessibilityDescription: "Keep open"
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
        accounts: [AccountSummary] = [],
        pendingListIDs: Set<String> = [],
        settingsListIDs: Set<String> = [],
        viewSort: SavedViewSort? = nil,
        viewShowsCompleted: Bool = true,
        viewSortReversed: Bool = false,
        savedViews: [SavedView] = [],
        fixedViewNames: [FixedView: String] = [:],
        selectedViewID: UUID? = nil,
        offersSavedViews: Bool = false,
        paneAccount: AccountSummary? = nil,
        isRenamingList: Bool = false,
        canRenameList: Bool = true,
        canDeleteList: Bool = false,
        isDefaultList: Bool = false
    ) {
        self.sortOrder = sortOrder
        self.viewSort = viewSort
        self.viewShowsCompleted = viewShowsCompleted
        self.viewSortReversed = viewSortReversed
        self.isSortReversed = isSortReversed
        updateSortButton()
        lastSelectedListID = selectedListID
        lastSelectedViewID = selectedViewID
        // The four fixed views have an order of their own.
        sortButton.superview?.isHidden = selectedViewID.flatMap(FixedView.init(id:)) != nil
        self.paneAccount = paneAccount
        let selectedTitle = taskLists.first { $0.id == selectedListID }?.title
        self.canRenameList = canRenameList
        self.canDeleteList = canDeleteList
        self.isDefaultList = isDefaultList
        rebuildListMenu(
            taskLists: taskLists, accounts: accounts, selectedListID: selectedListID, pendingListIDs: pendingListIDs,
            settingsListIDs: settingsListIDs, savedViews: offersSavedViews ? savedViews : nil,
            fixedViewNames: fixedViewNames, selectedViewID: selectedViewID
        )
        listPopup.attributedTitle = headerTitle(listTitle: listTitle)
        renderAccountBadge()
        // The menu always offers "New List…", so the picker stays usable
        // with one list, or none.
        listPopup.isEnabled = true
        let mode: ComposerMode = if isRenamingList, let selectedListID, let selectedTitle {
            .rename(listID: selectedListID, originalTitle: selectedTitle)
        } else if isComposingNewList {
            .newList
        } else {
            .none
        }
        if mode.isSameEdit(as: composerMode) {
            // Renamed elsewhere (the other pane) meanwhile: follow the new
            // title only while nothing was typed.
            if case let .rename(_, newTitle) = mode,
               case let .rename(_, oldTitle) = composerMode,
               newTitle != oldTitle,
               newListField.stringValue == oldTitle {
                newListField.stringValue = newTitle
            }
            composerMode = mode
        } else {
            if hasTypedName { unfinishedNames[Self.key(of: composerMode)] = newListField.stringValue }
            composerMode = mode
            let unfinished = mode == .none ? nil : unfinishedNames.removeValue(forKey: Self.key(of: mode))
            let isComposing = mode != .none
            listPopup.isHidden = isComposing
            newListContainer.isHidden = !isComposing
            newListExpandConstraint?.isActive = isComposing
            if case let .rename(_, originalTitle) = mode {
                newListField.stringValue = unfinished ?? originalTitle
                newListField.setAccessibilityLabel("List name")
            } else {
                newListField.stringValue = unfinished ?? ""
                newListField.setAccessibilityLabel("New list name")
            }
            if isComposing {
                focusNewListField(selectingAll: mode != .newList && unfinished == nil)
            }
        }
        refreshButton.isEnabled = !isLoading
        if isLoading {
            showRefreshSpinner()
        } else {
            hideRefreshSpinnerAfterMinimumDelay()
        }
    }

    /// Whether the inline field holds a name that closing it would lose.
    var hasTypedName: Bool {
        let name = newListField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return switch composerMode {
        case .none: false
        case .newList: !name.isEmpty
        case let .rename(_, originalTitle): !name.isEmpty && name != originalTitle
        }
    }

    private static func key(of mode: ComposerMode) -> String {
        if case let .rename(listID, _) = mode { listID } else { "" }
    }

    var isRefreshEnabled: Bool { refreshButton.isEnabled }
    /// For tests: the list picker's menu, as it would pop up now.
    var listPickerMenu: NSMenu? { listPopup.menu }
    /// For tests: what a click on the Refresh button does.
    func pressRefresh() { refreshButton.onPress?() }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let top = stack.topAnchor.constraint(equalTo: topAnchor, constant: 9)
        let bottom = bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: 8)
        NSLayoutConstraint.activate([
            top,
            bottom,
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: 10)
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

        stack.addArrangedSubview(TaskMenuAppKit.spacer())
        let layoutButtonContainer = headerIconContainer(layoutButton)
        layoutButtonContainer.identifier = NSUserInterfaceItemIdentifier("layoutButtonContainer")
        self.layoutButtonContainer = layoutButtonContainer
        stack.addArrangedSubview(refreshControlContainer())
        stack.addArrangedSubview(layoutButtonContainer)
        stack.addArrangedSubview(headerIconContainer(sortButton))
        stack.addArrangedSubview(headerIconContainer(pinButton))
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
        pinButton.setButtonType(.pushOnPushOff)
        pinButton.setAccessibilityLabel("Keep open")
        updatePinButton()
        pinButton.onPress = { [weak self] in
            self?.onTogglePin?()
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

    private func updatePinButton() {
        let isOn = isPinned
        pinButton.state = isOn ? .on : .off
        pinButton.image = TaskMenuAppKit.symbol(
            isOn ? "pin.fill" : "pin",
            pointSize: 13,
            weight: .medium,
            accessibilityDescription: "Keep open"
        )
        pinButton.contentTintColor = isOn ? .controlAccentColor : .secondaryLabelColor
        pinButton.toolTip = isOn ? "Close when you click elsewhere" : "Keep open"
    }

    /// Presses the pin, as a click would. For tests.
    func pressPin() { pinButton.performClick(nil) }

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
            newListContainer.layer?.borderColor = NSColor.separatorColor.cgColor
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
            newListField.stringValue = ""
            onCommitNewList?(title)
        case let .rename(_, originalTitle):
            guard !title.isEmpty, title != originalTitle else {
                onCancelRenameList?()
                return
            }
            newListField.stringValue = originalTitle
            onCommitRenameList?(title)
        }
    }

    private func cancelComposer() {
        guard hasTypedName else {
            closeComposer()
            return
        }
        confirmDiscard(.discardListName) { [weak self] in
            self?.newListField.stringValue = ""
            self?.closeComposer()
        }
    }

    private func closeComposer() {
        switch composerMode {
        case .none:
            return
        case .newList:
            onCancelNewList?()
        case .rename:
            onCancelRenameList?()
        }
    }

    /// Builds the picker from `TaskListPicker.entries`: today's flat menu
    /// with one account, lists grouped under each account's email with two
    /// or more.
    /// The account of the shown list, with two or more accounts.
    private var paneAccount: AccountSummary?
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
        accounts: [AccountSummary],
        selectedListID: String?,
        pendingListIDs: Set<String>,
        settingsListIDs: Set<String>,
        savedViews: [SavedView]?,
        fixedViewNames: [FixedView: String],
        selectedViewID: UUID?
    ) {
        representedListIDs = [:]
        viewIDsByItem = [:]
        newListAccountIDs = [:]
        newListMenuItem = nil
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        for entry in TaskListPicker.entries(taskLists: taskLists, accounts: accounts, savedViews: savedViews) {
            switch entry {
            case .header(let title, let toolTip, let colorHex, let iconName):
                let item = NSMenuItem.sectionHeader(title: title)
                item.toolTip = toolTip
                item.image = AccountBadge.icon(iconName, colorHex: colorHex, pointSize: 11)
                item.alwaysShowsImage()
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
                    item.alwaysShowsImage()
                    item.toolTip = PendingEditPresentation.pendingMarkerLabel
                } else if settingsListIDs.contains(id) {
                    item.image = TaskMenuAppKit.symbol("gearshape", pointSize: 12)
                    item.alwaysShowsImage()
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
                // Named only with two or more accounts.
                if let account = accounts.first(where: { $0.id == accountID }) {
                    item.image = AccountBadge.icon(of: account)
                    item.alwaysShowsImage()
                }
                menu.addItem(item)
                newListAccountIDs[ObjectIdentifier(item)] = accountID ?? ""
                if newListMenuItem == nil {
                    newListMenuItem = item
                }
            case .fixedView(let view):
                let item = NSMenuItem(
                    title: fixedViewNames[view] ?? view.name, action: #selector(viewMenuItemSelected(_:)), keyEquivalent: ""
                )
                item.target = self
                item.state = view.id == selectedViewID ? .on : .off
                item.image = TaskMenuAppKit.symbol(
                    // A plain checkmark is how a menu marks the chosen item.
                    view == .completed ? "checkmark.circle" : view.symbolName, pointSize: 12
                )
                item.alwaysShowsImage()
                viewIDsByItem[ObjectIdentifier(item)] = view.id
                menu.addItem(item)
            case .view(let id, let title):
                let item = NSMenuItem(title: title, action: #selector(viewMenuItemSelected(_:)), keyEquivalent: "")
                item.target = self
                item.state = id == selectedViewID ? .on : .off
                item.indentationLevel = 1
                item.image = TaskMenuAppKit.symbol("square.stack", pointSize: 12)
                item.alwaysShowsImage()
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
        // For the view or the list shown.
        if let selectedViewID, savedViews?.contains(where: { $0.id == selectedViewID }) == true {
            addViewActions(to: menu)
        } else if selectedViewID == nil, taskLists.contains(where: { $0.id == selectedListID }) {
            addListActions(to: menu)
        }

        listPopup.menu = menu
        if let selectedViewID,
           let selectedIndex = menu.items.firstIndex(where: { viewIDsByItem[ObjectIdentifier($0)] == selectedViewID }) {
            listPopup.selectItem(at: selectedIndex)
        } else if let selectedIndex = menu.items.firstIndex(where: { ($0.representedObject as? String) == selectedListID }) {
            listPopup.selectItem(at: selectedIndex)
        }
    }

    /// Open tasks of a list or a saved view for the picker; nil for one that
    /// is not loaded yet.
    var openTaskCountOfList: ((String) -> Int?)?
    var openTaskCountOfView: ((UUID) -> Int?)?

    /// Fetches what the counts lack, and runs its argument after each list.
    var onFetchMissingCounts: ((@escaping @MainActor () -> Void) async -> Void)?

    /// Counted as the picker opens, so it needs no redraw when tasks change.
    func menuNeedsUpdate(_ menu: NSMenu) {
        showCounts(in: menu)
    }

    func menuWillOpen(_ menu: NSMenu) {
        Task { [weak self, weak menu] in
            await self?.onFetchMissingCounts? {
                guard let self, let menu else { return }
                showCounts(in: menu)
            }
        }
    }

    private func showCounts(in menu: NSMenu) {
        for item in menu.items {
            let count: Int? = if let viewID = viewIDsByItem[ObjectIdentifier(item)] {
                openTaskCountOfView?(viewID)
            } else if let listID = item.representedObject as? String {
                openTaskCountOfList?(listID)
            } else {
                nil
            }
            item.badge = count.flatMap { $0 > 0 ? NSMenuItemBadge(count: $0) : nil }
        }
    }

    /// Rename and Delete act on the list shown.
    private func addListActions(to menu: NSMenu) {
        let renameItem = NSMenuItem(
            title: TaskListManagementPresentation.renameMenuTitle,
            action: #selector(renameListMenuItemSelected(_:)),
            keyEquivalent: ""
        )
        renameItem.target = self
        // Off while the list is read-only (saved tasks shown offline).
        renameItem.isEnabled = canRenameList
        menu.addItem(renameItem)
        renameListMenuItem = renameItem

        let deleteItem = NSMenuItem(
            title: TaskListManagementPresentation.deleteMenuTitle,
            action: #selector(deleteListMenuItemSelected(_:)),
            keyEquivalent: ""
        )
        deleteItem.target = self
        deleteItem.isEnabled = canDeleteList && !isDefaultList
        if isDefaultList {
            deleteItem.subtitle = TaskListManagementPresentation.defaultListDeleteNote
        }
        menu.addItem(deleteItem)
        deleteListMenuItem = deleteItem
    }

    /// Edit and Delete act on the view shown.
    private func addViewActions(to menu: NSMenu) {
        let editItem = NSMenuItem(
            title: SavedViewPresentation.editMenuTitle,
            action: #selector(editViewMenuItemSelected(_:)),
            keyEquivalent: ""
        )
        editItem.target = self
        menu.addItem(editItem)
        editViewMenuItem = editItem

        let deleteItem = NSMenuItem(
            title: SavedViewPresentation.deleteMenuTitle,
            action: #selector(deleteViewMenuItemSelected(_:)),
            keyEquivalent: ""
        )
        deleteItem.target = self
        menu.addItem(deleteItem)
        deleteViewMenuItem = deleteItem
    }

    private func headerTitle(listTitle: String) -> NSAttributedString {
        NSAttributedString(
            string: listTitle,
            attributes: [
                .font: NSFont.systemFont(ofSize: 14),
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

    /// The two-lists button. Panes hide it: they come
    /// from the "…" menu instead.
    var showsLayoutButton = true {
        didSet { layoutButtonContainer?.isHidden = !showsLayoutButton }
    }
    private var layoutButtonContainer: NSView?
    /// In a pane layout: a drag that starts on the header's empty
    /// space picks the pane up, to dock it beside another one.
    var onBeginPaneDrag: ((NSEvent) -> Void)?
    private var paneDragStart: NSPoint?
    /// Text Size, Show Panes and the pane commands.
    var windowMenuExtraItems: (() -> [NSMenuItem])?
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

    /// Builds the "…" menu. Kept separate from `showOverflowMenu()` so tests can
    /// inspect the items without popping a tracking menu.
    func overflowMenu() -> NSMenu {
        var app = PaneMenu.App(
            isDemoMode: isDemoMode,
            onOpenSettings: { [weak self] in self?.onOpenSettings?() },
            onSignOut: { [weak self] in self?.onSignOut?() }
        )
        #if DEBUG
        app.isForcingOffline = isForcingOffline
        app.onToggleForceOffline = { [weak self] in self?.onToggleForceOffline?() }
        #endif
        return PaneMenu.menu(extras: windowMenuExtraItems?() ?? [], app: app)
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
        } else if let selectedItem = sender.selectedItem {
            // AppKit may dispatch through the item's action, the popup's
            // action, or both; the controller side is idempotent.
            if let accountID = newListAccountIDs[ObjectIdentifier(selectedItem)] {
                beginNewList(accountID: accountID.isEmpty ? nil : accountID)
            } else if selectedItem === renameListMenuItem {
                beginRenameList()
            } else if selectedItem === deleteListMenuItem {
                requestDeleteList()
            } else if selectedItem === editViewMenuItem {
                editView()
            } else if selectedItem === deleteViewMenuItem {
                deleteView()
            }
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

    @objc private func renameListMenuItemSelected(_ sender: NSMenuItem) {
        beginRenameList()
    }

    @objc private func deleteListMenuItemSelected(_ sender: NSMenuItem) {
        requestDeleteList()
    }

    @objc private func editViewMenuItemSelected(_ sender: NSMenuItem) {
        editView()
    }

    @objc private func deleteViewMenuItemSelected(_ sender: NSMenuItem) {
        deleteView()
    }

    private func editView() {
        restoreSelectionAfterMenuAction()
        onEditView?()
    }

    private func deleteView() {
        restoreSelectionAfterMenuAction()
        onDeleteView?()
    }

    private func beginNewList(accountID: String?) {
        restoreSelectedList()
        newListAccountID = accountID
        onBeginNewList?()
    }

    private func beginRenameList() {
        restoreSelectedList()
        onBeginRenameList?()
    }

    private func requestDeleteList() {
        restoreSelectedList()
        onRequestDeleteList?()
    }

    /// The popup just moved its selection to an action item; put it back on
    /// the current list so the picker keeps naming it.
    private func restoreSelectedList() {
        if let lastSelectedListID,
           let index = listPopup.itemArray.firstIndex(where: { ($0.representedObject as? String) == lastSelectedListID }) {
            listPopup.selectItem(at: index)
        } else {
            listPopup.select(nil)
        }
    }
}

/// Opens its menu below itself. A pop-up button puts the chosen item over
/// itself, and right under the menu bar the items above it, such as Today,
/// then start out of sight.
@MainActor
final class ListPickerButton: NSPopUpButton {
    /// Replaced in tests, where an open menu would wait for a click.
    var popUpMenu: (_ menu: NSMenu, _ point: NSPoint, _ view: NSView) -> Void = { menu, point, view in
        menu.popUp(positioning: nil, at: point, in: view)
    }

    override func mouseDown(with event: NSEvent) {
        showMenu()
    }

    override func keyDown(with event: NSEvent) {
        if event.specialKey == .upArrow || event.specialKey == .downArrow {
            showMenu()
        } else {
            super.keyDown(with: event)
        }
    }

    /// Space comes here too.
    override func performClick(_ sender: Any?) {
        showMenu()
    }

    override func accessibilityPerformPress() -> Bool {
        showMenu()
        return isEnabled
    }

    override func accessibilityPerformShowMenu() -> Bool {
        showMenu()
        return isEnabled
    }

    private func showMenu() {
        guard isEnabled, let menu else { return }
        popUpMenu(menu, NSPoint(x: 0, y: isFlipped ? bounds.maxY + 4 : bounds.minY - 4), self)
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
            container.layer?.borderColor = NSColor.separatorColor.cgColor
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
