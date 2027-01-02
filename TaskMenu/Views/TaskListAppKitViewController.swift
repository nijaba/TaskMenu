import AppKit

/// One task-list pane: list picker, filter, quick add, task list, and the
/// pushed task editor. The popover instantiates one per visible pane, each
/// rendering its own `TaskListPane` and passing that pane to every `AppState`
/// mutation, so two panes never touch each other's list.
@MainActor
final class TaskListAppKitViewController: NSViewController {
    private let appState: AppState
    private let pane: TaskListPane
    private let onOpenSettings: () -> Void
    private let onOpenSupport: () -> Void
    /// The one-time thank-you card, while it is on screen.
    private var supportCardView: SupportCardView?
    /// Whether this is the list that shows the card: with several, one card is
    /// enough.
    var hostsSupportCard: Bool {
        didSet { if hostsSupportCard != oldValue, isViewLoaded { renderSupportCard() } }
    }
    private let onRequestClose: () -> Void
    private let appStateObserver = TaskMenuAppStateObserver()
    private var dayChangeObserver: (any NSObjectProtocol)?
    /// Tasks Google refused after their list or view left the screen.
    private var refusedTasks: [AddFieldPlace: RefusedTask] = [:]
    private var renderedAddFieldPlace: AddFieldPlace?

    private var showCompleted = false
    private var expandedCompletedSubtaskParentIDs: Set<String> = []
    /// Task whose inline "add subtask" field is open, from the row context menu.
    private var addingSubtaskParentID: String?
    /// Whether the header shows the inline new-list field instead of the picker.
    private var isComposingNewList = false
    /// The list the header's inline rename field was opened for, nil while
    /// there is none. The field closes when the pane stops showing that list.
    private var renamingListID: String?
    /// The delete question on screen: its alert, and the list it is about.
    private var deleteQuestion: (alertID: AlertService.ID, listID: String)?
    /// Set while the task count is fetched before asking, so a second
    /// request does not start another fetch; cleared to drop the request.
    private var deletionRequestID: UUID?

    /// Most notes preview lines under a task title: by the list's width.
    var notesPreviewLineLimit = 1 {
        didSet {
            guard notesPreviewLineLimit != oldValue else { return }
            contentView.notesPreviewLineLimit = notesPreviewLineLimit
            guard isViewLoaded else { return }
            renderListScreen()
        }
    }
    /// The text size (`AppState.windowTextScale`), applied to the rows and
    /// every editor this pane shows.
    var textScale: CGFloat = 1 {
        didSet {
            guard textScale != oldValue else { return }
            contentView.textScale = textScale
            embeddedDetail?.textScale = textScale
            detailController?.textScale = textScale
            subtaskDetailController?.textScale = textScale
        }
    }
    /// In a wide popover: an open task sits beside the list instead of
    /// sliding over it, and follows the selection. A change takes the open
    /// editor along, with whatever is typed in it. Set it only while
    /// `canMoveEditor`.
    var showsEditorBeside = false {
        didSet {
            guard showsEditorBeside != oldValue, isViewLoaded else { return }
            applyEditorBesideLayout()
        }
    }
    /// A page that covered the list is gone, or a slide has ended:
    /// `canMoveEditor` may have changed.
    var onPageSettled: (() -> Void)?
    /// The list's own width, without an open editor column, after a layout
    /// or when that column comes or goes.
    var onListWidthChange: ((CGFloat) -> Void)?
    private var reportedListWidth: CGFloat = 0
    /// `--select <n>`: select the first n open tasks after the first load.
    var initialSelectionCount: Int?
    /// Draws this pane's questions and its editors'. Set before the view loads.
    lazy var alerts: AlertService = appState.alerts
    /// Asks before deleting tasks, on the question card. Replaced in tests.
    lazy var confirmDeletion: TaskDeleteConfirmation.Ask = { [weak self] tasks, completion in
        guard let self else { return }
        let taskIDs = Set(tasks.map(\.id))
        // Those a view leaves out go too.
        let subtaskIDs = Set(tasks.flatMap { task in
            self.appState.siblingTasks(ofTaskID: task.id, in: self.pane).filter { $0.parent == task.id }
        }.map(\.id))
        TaskDeleteConfirmation.ask(
            about: tasks,
            subtaskCount: subtaskIDs.subtracting(taskIDs).count,
            alerts: alerts,
            completion: completion
        )
    }
    /// The page holding the editor beside the list, while a task is open.
    private struct EmbeddedPage {
        let detail: TaskDetailAppKitViewController
        let view: NSView
        let contentLeading: NSLayoutConstraint
        /// Set for a subtask clicked in its parent's editor. Over the list,
        /// where the parent has no row beside it, Back returns to that one.
        var parentID: String?
    }
    private var embeddedPage: EmbeddedPage?
    /// The editor beside the list, while a task is open there. A subtask's
    /// editor may cover it (`subtaskDetailController`).
    var embeddedDetail: TaskDetailAppKitViewController? { embeddedPage?.detail }
    /// While the selected row only follows the open editor.
    private var isSelectingOpenTask = false
    private let editorColumn = NSView()
    private var listPageWidthConstraint: NSLayoutConstraint?
    private var editorColumnWidthConstraint: NSLayoutConstraint?
    /// Drag handle over the hairline between the list and the editor.
    private let editorDivider = EditorDividerHandle()
    /// The editor column's width, hairline included, as last applied.
    private(set) var editorColumnWidth = TaskMenuMetrics.popoverWidth + TaskMenuMetrics.paneDividerWidth
    private let selectionActionBar = NSStackView()
    private let selectionCountLabel = TaskMenuAppKit.label(
        "",
        font: .systemFont(ofSize: 12, weight: .medium),
        color: .secondaryLabelColor
    )
    private var selectionActionBarSeparator: NSView?
    private weak var selectionMoveButton: NSButton?
    private var hasAppliedInitialSelection = false

    var selectedTaskIDs: [String] { contentView.selectedTasks.map(\.id) }

    /// The quick-add field's placeholder, for tests.
    var quickAddPlaceholder: String { quickAddView.placeholder }

    /// The selection a new task follows in a view, in display order.
    private var addTargetSelection: [String] { selectedTaskIDs }

    /// Selects these tasks, opening the completed section or a collapsed
    /// parent when one of them is inside it.
    func selectTasks(withIDs taskIDs: [String]) {
        let tasks = taskIDs.compactMap { id in pane.tasks.first { $0.id == id } }
        var needsRender = false
        if !showCompleted, tasks.contains(where: \.isCompleted) {
            showCompleted = true
            needsRender = true
        }
        for parentID in Set(tasks.compactMap(\.parent)) where pane.collapsedTaskIDs.contains(parentID) {
            pane.expandTask(parentID)
            needsRender = true
        }
        if needsRender {
            renderListContent()
        }
        contentView.selectTasks(withIDs: taskIDs)
    }

    /// Bulk items for the right-click menu; empty unless two or
    /// more tasks are selected.
    func selectionMenuItems() -> [NSMenuItem] {
        let tasks = contentView.selectedTasks
        guard tasks.count > 1 else { return [] }
        let count = tasks.count
        var items: [NSMenuItem] = [
            ClosureMenuItem(title: "Mark \(count) Done", symbolName: "checkmark.circle") { [weak self] in
                self?.setSelection(tasks, completed: true)
            },
            ClosureMenuItem(title: "Mark \(count) Not Done", symbolName: "circle") { [weak self] in
                self?.setSelection(tasks, completed: false)
            }
        ]
        if let moveMenu = moveMenu(for: tasks) {
            let moveItem = NSMenuItem(title: "Move \(count) to", action: nil, keyEquivalent: "")
            moveItem.image = TaskMenuAppKit.symbol("arrow.turn.up.right", pointSize: 13)
            moveItem.submenu = moveMenu
            items.append(moveItem)
        }
        items.append(ClosureMenuItem(title: "Delete \(count)…", symbolName: "trash") { [weak self] in
            self?.requestDelete(tasks)
        })
        items.forEach { $0.isEnabled = true }
        return items
    }


    private let containerView = NSView()
    private let listPageView = NSStackView()
    private let headerView = TaskListHeaderView()
    // For tests: what the quick-add field, refresh button and rows offer.
    var isQuickAddEnabled: Bool { quickAddView.isFieldEnabled }
    var isRefreshButtonEnabled: Bool { headerView.isRefreshEnabled }
    var completionTogglesEnabled: [Bool] { contentView.completionTogglesEnabled }
    func canOpenTasks() -> Bool { contentView.canOpenTasks }
    /// The header's pin: nil without one. For tests.
    var isPinShownOn: Bool { headerView.isPinned }
    func pressPin() { headerView.pressPin() }
    /// Presses the header's Refresh button, as a click would.
    func pressRefreshButton() { headerView.pressRefresh() }
    /// The list picker's menu as it would pop up now.
    var listPickerMenu: NSMenu? { headerView.listPickerMenu }
    private let searchBarView = TaskSearchBarView()
    private let quickAddView = TaskQuickAddView()
    private let quickAddSeparator = TaskMenuAppKit.separator()
    /// For tests: no field where nothing can be added.
    var isQuickAddHidden: Bool { quickAddView.isHidden }
    private let contentView = TaskListContentView()
    /// Under the filter while a view has lists or accounts that are gone.
    private let viewNoteLabel: NSTextField = {
        let label = TaskMenuAppKit.label("", font: .systemFont(ofSize: 11), color: .secondaryLabelColor, lines: 2)
        label.isHidden = true
        return label
    }()

    /// The page pushed over the list: the task editor or the view editor.
    private var detailPage: NSViewController?
    /// The task editor pushed over the list, if that is the page shown.
    var detailController: TaskDetailAppKitViewController? { detailPage as? TaskDetailAppKitViewController }
    /// A subtask's editor opened from the task editor's subtask section.
    /// It sits over the task editor, which stays alive (hidden) underneath so
    /// its unsaved edits survive the round trip.
    private(set) var subtaskDetailController: TaskDetailAppKitViewController?
    private var detailPageView: NSView?
    private var listLeadingConstraint: NSLayoutConstraint?
    private var detailLeadingConstraint: NSLayoutConstraint?
    private var detailContentLeadingConstraint: NSLayoutConstraint?
    private var subtaskPageView: NSView?
    private var subtaskLeadingConstraint: NSLayoutConstraint?
    /// Internal (read-only) so tests can see a slide in progress.
    private(set) var isTransitioningDetail = false
    /// Whether to skip slide motion. Tests replace it; the app follows the
    /// Reduce Motion accessibility setting.
    var prefersReducedMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Runs one navigation slide: applies `changes` over `duration` and calls
    /// `completion` when it ends. `changes(true)` goes through `animator()`
    /// proxies, which only move while the screen is drawing; `changes(false)`
    /// moves at once. Tests replace this to finish slides on demand, so they
    /// also pass with the screen locked.
    var runDetailSlide: @MainActor (
        _ duration: TimeInterval,
        _ changes: @escaping @MainActor (_ animated: Bool) -> Void,
        _ completion: @escaping @MainActor () -> Void
    ) -> Void = TaskListAppKitViewController.animateDetailSlide
    /// Dismissals asked for while a slide ran, run in order once it ends.
    /// Each re-checks that its page is still the open one, so one whose
    /// page has gone meanwhile does nothing.
    private var pendingDismissals: [@MainActor () -> Void] = []
    /// Internal (read-only) so tests can tell how many dismissals wait.
    var pendingDismissalCount: Int { pendingDismissals.count }
    private var hasPresentedCaptureDetail = false
    /// What had focus on the list page when the editor was pushed, given
    /// focus back when the editor closes while focus is inside it.
    private weak var listFocusBeforeDetail: NSView?

    /// How far the list page parallax-slides behind an incoming detail page.
    private static let listParallaxFactor: CGFloat = 0.3
    private static let detailTransitionDuration: TimeInterval = 0.28

    init(
        appState: AppState,
        pane: TaskListPane,
        onOpenSettings: @escaping () -> Void,
        onOpenSupport: @escaping () -> Void = {},
        onRequestClose: @escaping () -> Void
    ) {
        self.appState = appState
        self.pane = pane
        self.onOpenSettings = onOpenSettings
        self.onOpenSupport = onOpenSupport
        hostsSupportCard = pane.id == .primary
        self.onRequestClose = onRequestClose
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        MainActor.assumeIsolated {
            appStateObserver.invalidate()
            if let dayChangeObserver {
                NotificationCenter.default.removeObserver(dayChangeObserver)
            }
        }
    }

    override func loadView() {
        containerView.translatesAutoresizingMaskIntoConstraints = false
        // The push/pop slide animates layer-backed frames; without an explicit
        // layer here the transition snaps instead of sliding.
        containerView.wantsLayer = true
        // Pages slide in from one width to the right and aside to the left.
        // With two panes, those overhangs would cover the other pane.
        containerView.clipsToBounds = true
        view = containerView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureControls()
        buildListPage()
        renderListScreen()
        observeAppState()
        observeDayChanges()
    }

    /// The editor beside the list keeps its share as the window resizes.
    override func viewDidLayout() {
        super.viewDidLayout()
        applyEditorColumnWidth()
        reportListWidth()
        // Not inside the layout pass.
        if showsSupportCard != (supportCardView != nil) {
            Task { self.renderSupportCard() }
        }
    }

    /// Only the primary pane takes focus; otherwise the last pane to appear
    /// would steal it.
    override func viewDidAppear() {
        super.viewDidAppear()
        let lastFocus = focusWhenHidden
        focusWhenHidden = nil
        if let editor = openEditor {
            guard lastFocus != nil || pane.id == .primary else { return }
            // Queued like the add field's focus, so that a second list that
            // had it gets it after the first one.
            DispatchQueue.main.async { [weak editor] in
                guard let editor, lastFocus?.restore() != true else { return }
                editor.focusTitleField()
                editor.titleField.currentEditor()?.selectedRange = NSRange(
                    location: (editor.titleField.stringValue as NSString).length, length: 0
                )
            }
        } else if pane.id == .primary {
            quickAddView.focusField()
        }
    }

    /// The field being typed in as the popover closes with a task open, for
    /// when it opens again.
    private var focusWhenHidden: EditorFocus?

    override func viewWillDisappear() {
        super.viewWillDisappear()
        guard openEditor != nil, view.window?.firstResponder is NSTextView else { return }
        focusWhenHidden = EditorFocus(in: view)
    }

    /// A closed-and-reopened popover shows the picker again, and the
    /// quick-add focus in `viewDidAppear` never competes with the field.
    override func viewDidDisappear() {
        super.viewDidDisappear()
        contentView.forgetOlderCompleted()
        quickAddView.dismissCalendar()
        // A name being typed is still there when the popover opens again.
        if !headerView.hasTypedName {
            closeNewListComposer()
            closeRenameField()
        }
        closeDeleteQuestion()
        // Or the question would wait for the next time the popover opens.
        deletionRequestID = nil
    }

    private func configureControls() {
        headerView.onSelectList = { [weak self] listID in
            self?.selectList(listID)
        }
        headerView.openTaskCountOfList = { [appState] in appState.openTaskCount(ofListID: $0) }
        headerView.openTaskCountOfView = { [appState] id in
            // None on Completed, whose number only grows.
            appState.view(withID: id).flatMap { $0.show == .completed ? nil : appState.openTaskCount(of: $0) }
        }
        headerView.onFetchMissingCounts = { [weak appState] in await appState?.fetchMissingPickerCounts(onCount: $0) }
        headerView.onOpenSettings = onOpenSettings
        headerView.onRefresh = { [appState, pane] in
            Task {
                await appState.refreshTasks(in: pane)
            }
        }
        headerView.isDemoMode = appState.isDemoMode
        headerView.onSignOut = { [appState] in PaneMenu.signOut(appState) }
        headerView.windowMenuExtraItems = { [weak self] in
            self?.windowMenuExtraItems() ?? []
        }
        headerView.onToggleSideBySide = { [appState] in
            appState.sideBySideListsEnabled.toggle()
        }
        headerView.onTogglePin = { [appState] in
            appState.isPopoverPinned.toggle()
        }
        #if DEBUG
        headerView.onToggleForceOffline = { [appState] in
            appState.forcesOffline.toggle()
        }
        #endif
        let confirmDiscard: AlertService.ConfirmDiscard = { [weak self] question, discard in
            self?.alerts.confirmDiscard(question, discard: discard)
        }
        headerView.confirmDiscard = confirmDiscard
        quickAddView.confirmDiscard = confirmDiscard
        contentView.confirmDiscard = confirmDiscard
        headerView.onBeginNewList = { [weak self] in
            self?.openNewListComposer()
        }
        headerView.onCommitNewList = { [weak self] title in
            self?.commitNewList(title: title)
        }
        headerView.onCancelNewList = { [weak self] in
            self?.closeNewListComposer()
            self?.quickAddView.focusField()
        }
        headerView.onBeginRenameList = { [weak self] in
            self?.openRenameField()
        }
        headerView.onCommitRenameList = { [weak self] title in
            self?.commitRename(title: title)
        }
        headerView.onCancelRenameList = { [weak self] in
            self?.closeRenameField()
            self?.quickAddView.focusField()
        }
        headerView.onRequestDeleteList = { [weak self] in
            self?.requestDeleteConfirmation()
        }
        headerView.onSelectView = { [weak self] id in
            self?.selectView(id)
        }
        headerView.onBeginNewView = { [weak self] in
            self?.presentViewEditor(editing: nil)
        }
        headerView.onEditView = { [weak self] in
            guard let self else { return }
            presentViewEditor(editing: appState.savedView(in: pane))
        }
        headerView.onDeleteView = { [weak self] in
            self?.confirmDeleteView()
        }
        headerView.onSelectViewSort = { [weak self] sort in
            guard let self else { return }
            closeAddSubtaskField()
            appState.setViewSort(sort, in: pane)
        }
        headerView.onToggleViewShowsCompleted = { [weak self] in
            guard let self, let view = appState.savedView(in: pane) else { return }
            closeAddSubtaskField()
            appState.setViewShowsCompleted(!view.showsCompleted, in: pane)
        }
        headerView.onToggleViewSortReversed = { [weak self] in
            guard let self, let view = appState.savedView(in: pane) else { return }
            closeAddSubtaskField()
            appState.setViewSortReversed(!view.isSortReversed, in: pane)
        }
        headerView.onSelectSortOrder = { [weak self] order in
            guard let self, order != pane.sortOrder else { return }
            // Re-sorting rebuilds the rows, which would drop the inline subtask
            // field and whatever was typed in it (same rule as list switches
            // and filtering).
            closeAddSubtaskField()
            appState.setSortOrder(order, in: pane)
        }
        headerView.onToggleSortReversed = { [weak self] in
            guard let self else { return }
            closeAddSubtaskField()
            appState.setSortReversed(!pane.isSortReversed, in: pane)
        }

        quickAddView.calendarHost = { [weak self] in self?.listPageView }
        quickAddView.onCommit = { [weak self] draft in
            guard let self else { return }
            // Clear any active filter so the new task is visible and can flash.
            pane.searchText = ""
            // A list picked for this one task in a view, then back to the
            // view's default.
            let targetListID = quickAddView.takeTargetListID()
            let place = addFieldPlace
            let selection = addTargetSelection
            Task { [weak self] in
                guard let self else { return }
                let task = await appState.addTask(
                    title: draft.title,
                    notes: draft.notes,
                    due: draft.dueDate.map { DateFormatting.formatGoogleTaskDueDate($0) },
                    in: pane,
                    toList: targetListID,
                    selectedTaskIDs: selection
                )
                guard let task else {
                    putBack(RefusedTask(draft: draft, targetListID: targetListID), in: place)
                    return
                }
                contentView.flashTask(taskID: task.id)
            }
        }
        quickAddView.onEscapeWithEmptyField = { [weak self] in
            self?.onRequestClose()
        }

        searchBarView.onSearchTextChange = { [weak self] text in
            // Filtering rebuilds every row, which would discard the inline
            // subtask field along with anything typed into it.
            guard let self else { return }
            closeAddSubtaskField()
            // In a view too, whose own filter only Edit View changes: views
            // sync, and a search is for this Mac and this moment.
            pane.searchText = text
        }
        searchBarView.onEscapeWithEmptyField = { [weak self] in
            self?.onRequestClose()
        }
    }

    private func buildListPage() {
        configureContentView(contentView)

        listPageView.orientation = .vertical
        listPageView.alignment = .width
        listPageView.spacing = 0
        listPageView.translatesAutoresizingMaskIntoConstraints = false

        let searchSeparator = TaskMenuAppKit.separator()
        listPageView.addArrangedSubview(headerView)
        listPageView.addArrangedSubview(TaskMenuAppKit.separator())
        listPageView.addArrangedSubview(searchBarView)
        listPageView.addArrangedSubview(viewNoteLabel)
        listPageView.addArrangedSubview(searchSeparator)
        listPageView.addArrangedSubview(contentView)
        buildSelectionActionBar()
        listPageView.addArrangedSubview(quickAddSeparator)
        listPageView.addArrangedSubview(quickAddView)

        containerView.addSubview(listPageView)
        let leading = listPageView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor)
        listLeadingConstraint = leading
        let width = listPageView.widthAnchor.constraint(equalTo: containerView.widthAnchor)
        // Below the window's stay-put priority, so the editor beside the
        // list never sets a minimum window width: shrinking out of the wide
        // tier must reach the size the user drags to.
        width.priority = NSLayoutConstraint.Priority(rawValue: NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 1)
        listPageWidthConstraint = width
        NSLayoutConstraint.activate([
            leading,
            listPageView.topAnchor.constraint(equalTo: containerView.topAnchor),
            listPageView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            width,
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 1)
        ])
        applyEditorBesideLayout()
    }

    // MARK: - Editor Beside The List (wide tier)

    /// A fixed popover-width column on the right with a hairline on its
    /// leading edge; the list takes the rest.
    /// Built the first time the pane goes wide, so the popover's view
    /// hierarchy stays as it was.
    private func buildEditorColumnIfNeeded() {
        guard editorColumn.superview == nil else { return }
        editorColumn.identifier = NSUserInterfaceItemIdentifier("editorColumn")
        editorColumn.translatesAutoresizingMaskIntoConstraints = false
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        editorColumn.addSubview(divider)

        containerView.addSubview(editorColumn)
        // Below the window's stay-put priority like the list page's width,
        // so the editor never sets a minimum window width.
        let columnWidth = editorColumn.widthAnchor.constraint(equalToConstant: editorColumnWidth)
        columnWidth.priority = NSLayoutConstraint.Priority(rawValue: NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 1)
        editorColumnWidthConstraint = columnWidth

        editorDivider.identifier = NSUserInterfaceItemIdentifier("editorDivider")
        editorDivider.translatesAutoresizingMaskIntoConstraints = false
        editorDivider.onDrag = { [weak self] locationInWindow in
            self?.dragEditorDivider(to: locationInWindow)
        }
        containerView.addSubview(editorDivider, positioned: .above, relativeTo: editorColumn)
        NSLayoutConstraint.activate([
            editorDivider.centerXAnchor.constraint(equalTo: editorColumn.leadingAnchor, constant: TaskMenuMetrics.paneDividerWidth / 2),
            editorDivider.topAnchor.constraint(equalTo: containerView.topAnchor),
            editorDivider.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            editorDivider.widthAnchor.constraint(equalToConstant: EditorDividerHandle.hitWidth)
        ])
        NSLayoutConstraint.activate([
            editorColumn.topAnchor.constraint(equalTo: containerView.topAnchor),
            editorColumn.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            editorColumn.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            columnWidth,
            divider.leadingAnchor.constraint(equalTo: editorColumn.leadingAnchor),
            divider.topAnchor.constraint(equalTo: editorColumn.topAnchor),
            divider.bottomAnchor.constraint(equalTo: editorColumn.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: TaskMenuMetrics.paneDividerWidth)
        ])
    }

    private func applyEditorBesideLayout() {
        contentView.keepsSelectionWhenOpening = showsEditorBeside || editorPane != nil
        if showsEditorBeside {
            buildEditorColumnIfNeeded()
            moveEditorBesideList()
        } else {
            moveEditorOverList()
        }
        updateEditorColumn()
    }

    /// The column takes room only while a task is open in it.
    private func updateEditorColumn() {
        editorColumn.isHidden = !isEditorColumnShown
        editorDivider.isHidden = !isEditorColumnShown
        applyEditorColumnWidth()
        if isEditorColumnShown { fitEditors(toColumnWidth: editorColumnWidth) }
        reportListWidth()
    }

    private func reportListWidth() {
        let width = containerView.bounds.width - (isEditorColumnShown ? editorColumnWidth : 0)
        guard width > 0, width != reportedListWidth else { return }
        reportedListWidth = width
        // Not in the middle of a layout: it may redraw the rows.
        DispatchQueue.main.async { [weak self] in
            self?.onListWidthChange?(width)
        }
    }

    private var isEditorColumnShown: Bool { showsEditorBeside && embeddedPage != nil }

    /// Whether the open editor, if any, can change places now: not while it
    /// slides, and not under a saved view's editor.
    var canMoveEditor: Bool { !isTransitioningDetail && (detailPage == nil || detailController != nil) }

    /// The editor over the list, and a subtask's over that, go beside it.
    private func moveEditorBesideList() {
        guard let detail = detailController,
              let page = detailPageView,
              let contentLeading = detailContentLeadingConstraint
        else { return }
        let focus = EditorFocus(in: page)
        listPageView.isHidden = false
        listLeadingConstraint?.constant = 0
        detailPage = nil
        detailPageView = nil
        detailLeadingConstraint = nil
        detailContentLeadingConstraint = nil
        showInColumn(EmbeddedPage(detail: detail, view: page, contentLeading: contentLeading))
        subtaskDetailController?.titleField.maximumLines = Self.maximumTitleLines(beside: true)
        selectOpenTask()
        // Nothing hidden takes the focus.
        updateEditorColumn()
        focus?.restore()
    }

    /// The editor beside the list covers it, as if opened there.
    private func moveEditorOverList() {
        guard let embedded = embeddedPage else { return }
        let focus = EditorFocus(in: embedded.view)
        let listFocus = Self.focusedView(in: listPageView)
        closeListFields()
        embeddedPage = nil
        selectWithoutOpening([])
        let detail = embedded.detail
        place(detail, beside: false)
        if subtaskDetailController == nil,
           let parentID = embedded.parentID,
           let parent = pane.tasks.first(where: { $0.id == parentID }) {
            let parentDetail = makeEditor(for: parent)
            addChild(parentDetail)
            let parentPage = makePage(holding: parentDetail.view)
            showOverList(parentDetail, page: parentPage, contentLeading: pin(parentDetail.view, slidingIn: parentPage))
            detail.backTitle = parent.title
            subtaskDetailController = detail
            subtaskPageView = embedded.view
            subtaskLeadingConstraint = attach(embedded.view, to: parentPage)
            parentDetail.view.isHidden = true
        } else {
            showOverList(detail, page: embedded.view, contentLeading: embedded.contentLeading)
            subtaskDetailController?.titleField.maximumLines = Self.maximumTitleLines(beside: false)
        }
        listPageView.isHidden = true
        if let focus {
            focus.restore()
        } else if let listFocus {
            // The list is covered now: its keys go to the editor.
            listFocusBeforeDetail = listFocus
            view.window?.makeFirstResponder(openEditor?.view)
        }
    }

    private func showInColumn(_ embedded: EmbeddedPage) {
        place(embedded.detail, beside: true)
        attach(embedded.view, to: editorColumn, leadingInset: TaskMenuMetrics.paneDividerWidth)
        embeddedPage = embedded
    }

    private func showOverList(_ page: NSViewController, page pageView: NSView, contentLeading: NSLayoutConstraint, offset: CGFloat = 0) {
        detailPage = page
        detailPageView = pageView
        detailContentLeadingConstraint = contentLeading
        detailLeadingConstraint = attach(pageView, to: containerView, offset: offset)
    }

    /// Beside the list there is nothing to go back to, and room for a longer
    /// title (#33).
    private func place(_ detail: TaskDetailAppKitViewController, beside: Bool) {
        detail.standsBesideList = beside
        detail.titleField.maximumLines = Self.maximumTitleLines(beside: beside)
    }

    private static func maximumTitleLines(beside: Bool) -> Int { beside ? 5 : 3 }

    /// Highlights the row of the task that is open beside the list.
    private func selectOpenTask() {
        guard let taskID = openEditor?.taskID else { return }
        selectWithoutOpening([taskID])
    }

    private func selectWithoutOpening(_ taskIDs: [String]) {
        isSelectingOpenTask = true
        selectTasks(withIDs: taskIDs)
        isSelectingOpenTask = false
    }

    /// Opens the one selected task beside the list; none or several close
    /// the editor there.
    private func updateEmbeddedEditor(for tasks: [TaskItem], openedFrom parentID: String? = nil) {
        guard showsEditorBeside else { return }
        if tasks.isEmpty, let embeddedDetail, outlivesRow(embeddedDetail) { return }
        guard tasks.count == 1, let task = tasks.first else {
            removeEmbeddedEditor(saving: true)
            return
        }
        if openEditor?.taskID == task.id { return }
        removeEmbeddedEditor(saving: true)
        let detail = makeEditor(for: task)
        // Before its view loads.
        place(detail, beside: true)
        addChild(detail)
        let page = makePage(holding: detail.view)
        showInColumn(EmbeddedPage(
            detail: detail, view: page, contentLeading: pin(detail.view, slidingIn: page), parentID: parentID
        ))
        updateEditorColumn()
    }

    /// An editor that closes itself wherever it is by then: beside the list,
    /// over it, or over its parent's. One no longer on screen (a late save)
    /// closes nothing.
    private func makeEditor(for task: TaskItem, backTitle: String? = nil) -> TaskDetailAppKitViewController {
        weak var opened: TaskDetailAppKitViewController?
        let detail = TaskDetailAppKitViewController(
            appState: appState, pane: pane, task: task, backTitle: backTitle, alerts: alerts
        ) { [weak self] in
            guard let self, let opened else { return }
            closeEditor(opened)
        }
        opened = detail
        detail.onOpenSubtask = { [weak self] child in
            self?.openSubtask(child)
        }
        // Fills the pane: in the popover the spare height goes to the notes,
        // in the window the width too.
        detail.fillsAvailableSpace = true
        detail.textScale = textScale
        return detail
    }

    /// A tick in the editor took the open task's row away, and undoing it
    /// brought the row back: lit again, like the row of any open task.
    private func highlightReturnedRow() {
        let taskID = embeddedDetail != nil
            ? openEditor?.taskID
            : editorPane.flatMap { $0.source === self ? $0.openTaskID : nil }
        guard let taskID, contentView.selectedTasks.isEmpty, contentView.hasRow(taskID: taskID) else { return }
        isSelectingOpenTask = true
        contentView.selectTasks(withIDs: [taskID])
        isSelectingOpenTask = false
    }

    /// Whether `detail` stays open with no row selected: its task was ticked
    /// in it, which took the row away, and a second click can undo that.
    func outlivesRow(_ detail: TaskDetailAppKitViewController) -> Bool {
        detail.staysWithoutRow && !contentView.hasRow(taskID: detail.taskID)
    }

    private func closeEditor(_ detail: TaskDetailAppKitViewController) {
        if subtaskDetailController === detail {
            dismissSubtaskDetail(detail)
        } else if embeddedDetail === detail {
            closeEmbeddedEditor()
        } else {
            dismissPage(detail)
        }
    }

    /// Beside the list its row is right there, so that opens the subtask;
    /// over the list it slides over its parent's editor.
    private func openSubtask(_ child: TaskItem) {
        guard let parent = embeddedDetail else {
            presentSubtaskDetail(for: child)
            return
        }
        selectWithoutOpening([child.id])
        updateEmbeddedEditor(for: [child], openedFrom: parent.taskID)
    }

    /// Saves what is typed in every open editor, before they go away.
    func saveOpenEditors() {
        subtaskDetailController?.saveIfEdited()
        detailController?.saveIfEdited()
        embeddedDetail?.saveIfEdited()
    }

    /// Splits the window by the saved fraction, clamped so the editor keeps
    /// the popover's width and the list keeps a usable one.
    private func applyEditorColumnWidth() {
        guard isEditorColumnShown else {
            listPageWidthConstraint?.constant = 0
            return
        }
        let width = Self.editorColumnWidth(
            forContainerWidth: containerView.bounds.width,
            fraction: CGFloat(appState.windowEditorFraction)
        )
        guard abs(width - editorColumnWidth) > 0.5 || listPageWidthConstraint?.constant != -width else { return }
        editorColumnWidth = width
        fitEditors(toColumnWidth: width)
        editorColumnWidthConstraint?.constant = width
        listPageWidthConstraint?.constant = -width
    }

    /// Before the column narrows: all the format buttons of a wider header
    /// would hold it open, over the list.
    private func fitEditors(toColumnWidth width: CGFloat) {
        for editor in [embeddedDetail, subtaskDetailController] {
            editor?.fitFormatButtons(toHeaderWidth: width - TaskMenuMetrics.paneDividerWidth)
        }
    }

    static let minimumEditorColumnWidth = TaskMenuMetrics.popoverWidth + TaskMenuMetrics.paneDividerWidth
    static let minimumListWidthBesideEditor: CGFloat = 240

    /// The editor column's width (hairline included) for a container width
    /// and the share the user gave it.
    static func editorColumnWidth(forContainerWidth containerWidth: CGFloat, fraction: CGFloat) -> CGFloat {
        let maximum = containerWidth - minimumListWidthBesideEditor
        let wanted = (containerWidth * fraction).rounded()
        return max(minimumEditorColumnWidth, min(wanted, maximum))
    }

    /// Moves the divider under the pointer.
    private func dragEditorDivider(to locationInWindow: NSPoint) {
        let containerWidth = containerView.bounds.width
        guard containerWidth > 0 else { return }
        let x = containerView.convert(locationInWindow, from: nil).x
        setEditorFraction((containerWidth - x) / containerWidth)
    }

    /// Gives the editor `fraction` of the width, clamped, and remembers it.
    /// Internal so tests can stand in for a drag.
    func setEditorFraction(_ fraction: CGFloat) {
        let containerWidth = containerView.bounds.width
        // Store what is shown, so a later drag starts where the divider is.
        let clamped = containerWidth > 0
            ? Self.editorColumnWidth(forContainerWidth: containerWidth, fraction: fraction) / containerWidth
            : fraction
        appState.windowEditorFraction = Double(min(max(clamped, 0), 1))
        applyEditorColumnWidth()
    }

    private func removeEmbeddedEditor(saving: Bool) {
        guard let embedded = embeddedPage else { return }
        if saving { saveOpenEditors() }
        removeSubtaskDetail()
        embedded.detail.view.removeFromSuperview()
        embedded.detail.removeFromParent()
        embedded.view.removeFromSuperview()
        embeddedPage = nil
        updateEditorColumn()
    }

    /// ×, Delete or a move in the editor: it has already saved, so it
    /// goes without saving again, and the selection is cleared.
    private func closeEmbeddedEditor() {
        let hadFocus = embeddedPage.map { Self.firstResponder(in: $0.view) } ?? false
        removeEmbeddedEditor(saving: false)
        contentView.selectTasks(withIDs: [])
        if hadFocus { restoreListFocus() }
    }

    /// Before this list is put away while the popover shows one list: saves
    /// and closes its editor. The add field keeps its text. False when a
    /// page is sliding or a saved view is being edited, which a hidden list
    /// can't keep.
    func putAway() -> Bool {
        guard canMoveEditor else { return false }
        saveOpenEditors()
        if let detail = detailController {
            listPageView.isHidden = false
            listLeadingConstraint?.constant = 0
            removeDetail(detail)
        }
        return true
    }

    /// The editor pane shows the task open over this list, which closes here,
    /// or else what is selected.
    func handSelectionToEditorPane() {
        let openTaskID = openEditor?.taskID
        Task { [weak self] in
            // The editor saves first, so the pane shows the edited task.
            guard let self, await leaveOpenEditor(), let editorPane else { return }
            if let openTaskID { selectTasks(withIDs: [openTaskID]) }
            editorPane.show(contentView.selectedTasks, from: self)
        }
    }

    // MARK: - Multi-Selection

    private func buildSelectionActionBar() {
        selectionActionBar.identifier = NSUserInterfaceItemIdentifier("selectionActionBar")
        selectionActionBar.orientation = .horizontal
        selectionActionBar.alignment = .centerY
        selectionActionBar.spacing = 2
        selectionActionBar.edgeInsets = NSEdgeInsets(top: 4, left: 12, bottom: 4, right: 8)
        selectionActionBar.addArrangedSubview(selectionCountLabel)
        selectionActionBar.addArrangedSubview(TaskMenuAppKit.spacer())
        let buttons: [(String, String, () -> Void)] = [
            ("checkmark.circle", "Mark selected done", { [weak self] in
                guard let self else { return }
                setSelection(contentView.selectedTasks, completed: true)
            }),
            ("circle", "Mark selected not done", { [weak self] in
                guard let self else { return }
                setSelection(contentView.selectedTasks, completed: false)
            }),
            ("arrow.turn.up.right", "Move selected to", { [weak self] in
                self?.showMoveMenuFromActionBar()
            }),
            ("trash", "Delete selected", { [weak self] in
                guard let self else { return }
                requestDelete(contentView.selectedTasks)
            })
        ]
        for (symbol, label, action) in buttons {
            let button = TaskMenuActionButton(symbolName: symbol, pointSize: 14, accessibilityDescription: label, onPress: action)
            button.setAccessibilityLabel(label)
            if symbol == "arrow.turn.up.right" {
                selectionMoveButton = button
            }
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true
            button.heightAnchor.constraint(equalToConstant: 24).isActive = true
            selectionActionBar.addArrangedSubview(button)
        }
        let separator = TaskMenuAppKit.separator()
        selectionActionBarSeparator = separator
        listPageView.addArrangedSubview(separator)
        listPageView.addArrangedSubview(selectionActionBar)
        updateSelectionActionBar()
    }

    /// From two selected tasks.
    private func updateSelectionActionBar() {
        let count = contentView.selectedTasks.count
        let isShown = count > 1
        selectionCountLabel.stringValue = "\(count) selected"
        selectionActionBar.isHidden = !isShown
        selectionActionBarSeparator?.isHidden = !isShown
    }

    private func selectionDidChange(_ tasks: [TaskItem]) {
        updateSelectionActionBar()
        // In a view a new task follows the selection; say where it goes.
        if pane.selectedViewID != nil {
            quickAddView.refreshPlaceholder()
        }
        if !isSelectingOpenTask { updateEmbeddedEditor(for: tasks) }
        // A selection here takes the editor pane over; clearing it only
        // empties the editor when the editor shows this pane's task.
        if !isSelectingOpenTask, let editorPane, !tasks.isEmpty || editorPane.source === self {
            if !tasks.isEmpty { onActivate?() }
            editorPane.show(tasks, from: self)
        }
    }

    private func setSelection(_ tasks: [TaskItem], completed: Bool) {
        guard !tasks.isEmpty else { return }
        contentView.beginBulkCompletion(of: tasks, completed: completed)
        Task { [appState, pane, contentView] in
            _ = await appState.setTasksCompleted(completed, tasks, in: pane)
            contentView.finishBulkCompletion()
        }
    }

    private func moveMenu(for tasks: [TaskItem]) -> NSMenu? {
        let destinations = appState.bulkMoveDestinations(for: tasks, in: pane)
        guard !destinations.isEmpty else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for list in destinations {
            menu.addItem(ClosureMenuItem(title: list.title) { [weak self] in
                guard let self else { return }
                removeEmbeddedEditor(saving: true)
                contentView.selectTasks(withIDs: [])
                Task { [appState, pane] in
                    _ = await appState.moveTasks(tasks, toList: list.id, from: pane)
                }
            })
        }
        return menu
    }

    private func showMoveMenuFromActionBar() {
        guard let menu = moveMenu(for: contentView.selectedTasks),
              let button = selectionMoveButton
        else {
            return
        }
        // The bar is at the bottom of the window: open the menu above it.
        let y = button.isFlipped ? -menu.size.height - 4 : button.bounds.height + menu.size.height + 4
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: button)
    }

    /// One confirmation naming the count, then the deletion.
    private func requestDelete(_ tasks: [TaskItem]) {
        guard !tasks.isEmpty else { return }
        confirmDeletion(tasks) { [weak self] confirmed in
            guard let self, confirmed else { return }
            removeEmbeddedEditor(saving: false)
            contentView.selectTasks(withIDs: [])
            Task { [appState, pane] in
                _ = await appState.deleteTasks(tasks, in: pane)
            }
        }
    }

    /// `--select <n>`: once the first tasks arrive.
    private func applyInitialSelectionIfNeeded() {
        guard !hasAppliedInitialSelection,
              let count = initialSelectionCount,
              !pane.tasks.isEmpty
        else {
            return
        }
        hasAppliedInitialSelection = true
        let ids = TaskListPresentation.incompleteRootTasks(from: appState, pane: pane).prefix(count).map(\.id)
        selectTasks(withIDs: Array(ids))
    }

    /// The window's own "…" items: Text Size, then whatever the host adds
    /// (the pane commands).
    /// Internal so tests can read the window's "…" menu additions.
    func windowMenuExtraItems() -> [NSMenuItem] {
        [TextSizeMenu.item(appState: appState)] + (paneMenuItems?() ?? [])
    }

    /// The pane commands for this pane's "…" menu, and the popover's Show Panes.
    var paneMenuItems: (() -> [NSMenuItem])?

    // MARK: - Window Panes

    var paneID: TaskListPaneID { pane.id }
    var taskListPane: TaskListPane { pane }

    /// The window's editor pane, when its layout has one: opening or
    /// selecting a task shows it there instead of sliding an editor over
    /// the list.
    weak var editorPane: WindowEditorPaneViewController? {
        didSet {
            contentView.keepsSelectionWhenOpening = editorPane != nil || showsEditorBeside
        }
    }

    /// A drag that starts on the header's empty space (window panes only).
    var onBeginPaneDrag: ((NSEvent) -> Void)? {
        didSet { headerView.onBeginPaneDrag = onBeginPaneDrag }
    }

    /// The header's two-lists button; the window hides it.
    var showsLayoutButton = true {
        didSet { headerView.showsLayoutButton = showsLayoutButton }
    }

    /// The selection changed or a task opened here (window panes: this
    /// becomes the list the editor pane follows).
    var onActivate: (() -> Void)?

    /// The editor pane closed its task (Done, Delete, a move).
    func clearSelectionAfterEditorClosed() {
        contentView.selectTasks(withIDs: [])
    }

    /// ⌃⌥ + arrow landed here: focus the rows, or quick add when the list is empty.
    func focusPane() {
        guard let window = view.window else { return }
        if let rows = contentView.rowsFocusView {
            window.makeFirstResponder(rows)
        } else {
            quickAddView.focusField()
        }
    }

    // MARK: - Main Menu Actions

    /// ⌘N (File > New Task). Reached from the main menu through the responder
    /// chain, so it works from any field on the list page.
    @objc func focusQuickAdd(_ sender: Any?) {
        guard isShowingListPage, !quickAddView.isHidden else { return }
        quickAddView.focusField()
    }

    /// ⌘F (Edit > Filter Tasks).
    @objc func focusFilterField(_ sender: Any?) {
        guard isShowingListPage else { return }
        searchBarView.focusField()
    }

    /// The detail page is pushed over the list and stays non-nil for the
    /// duration of both slide transitions, so this is also false while animating.
    private var isShowingListPage: Bool { detailPage == nil }

    // MARK: - Detail Navigation

    /// Pushes the edit screen over the list with a navigation slide; the list
    /// page parallax-slides behind it. Skips motion when the user prefers
    /// reduced motion. Internal so tests can open the editor.
    func presentTaskDetail(for task: TaskItem) {
        guard detailPage == nil, !isTransitioningDetail else { return }

        closeListFields()
        appState.clearDeadlineRefusal(in: pane)
        listFocusBeforeDetail = Self.focusedView(in: listPageView)

        let detail = makeEditor(for: task)
        pushPage(detail)
        // Focus moves into the editor (its root, not a field), off the list
        // page it covers, so Escape reaches the editor and goes back.
        view.window?.makeFirstResponder(detail.view)
    }

    /// Before a page covers the list. The detail screen has its own
    /// add-subtask field; leaving the list's inline one open would put a
    /// stale field behind it. Same for the header's new-list and rename
    /// fields, and a pending delete question.
    private func closeListFields() {
        if addingSubtaskParentID != nil {
            closeAddSubtaskField()
            renderListContent()
        }
        closeNewListComposer()
        closeRenameField()
        closeDeleteQuestion()
    }

    /// Before another task opens here from outside, such as a clicked
    /// reminder: saves and closes the open editor. False when a saved view is
    /// being edited, which stays.
    func leaveOpenEditor() async -> Bool {
        for _ in 0..<40 where isTransitioningDetail {
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard let page = detailPage else { return true }
        guard let detail = page as? TaskDetailAppKitViewController, !isTransitioningDetail else { return false }
        subtaskDetailController?.saveIfEdited()
        detail.saveIfEdited()
        listPageView.isHidden = false
        listLeadingConstraint?.constant = 0
        removeDetail(detail)
        return true
    }

    /// The editor on screen, over the list or beside it; a subtask's before
    /// its parent's.
    var openEditor: TaskDetailAppKitViewController? { subtaskDetailController ?? detailController ?? embeddedDetail }

    /// Opens a loaded task from outside the list, as a click on its row does.
    func openTask(withID taskID: String) {
        guard let task = pane.tasks.first(where: { $0.id == taskID }) else { return }
        if showsEditorBeside {
            renderListContent()
            selectTasks(withIDs: [taskID])
            // A row hidden by the filter can't be selected.
            updateEmbeddedEditor(for: [task])
            return
        }
        guard let editorPane else {
            presentTaskDetail(for: task)
            return
        }
        // The list may have just changed: its rows first.
        renderListContent()
        selectTasks(withIDs: [taskID])
        // A row hidden by the filter can't be selected.
        onActivate?()
        editorPane.show([task], from: self)
    }

    /// Shows another list, as the picker does, with its last loaded tasks.
    func showList(_ listID: String) {
        guard listID != pane.selectedListId || pane.selectedViewID != nil else { return }
        closeNewListComposer()
        closeRenameField()
        closeDeleteQuestion()
        resetPerListUIState()
        appState.selectListWithoutRefresh(listID, in: pane)
    }

    /// Slides `page` over the list page.
    private func pushPage(_ page: NSViewController) {
        addChild(page)
        let pageView = makePage(holding: page.view)
        // The editor follows its own leading constraint so a subtask editor
        // can parallax it aside.
        showOverList(
            page, page: pageView, contentLeading: pin(page.view, slidingIn: pageView), offset: containerView.bounds.width
        )

        slide(push: true, front: detailLeadingConstraint, back: listLeadingConstraint) { [weak self] in
            self?.listPageView.isHidden = true
        }
    }

    /// Pops `page` if it is still the open one, and slides the list page back
    /// into place. A save can land within a slide (demo mode, a fast
    /// response), so a pop asked for meanwhile waits for the slide instead of
    /// being dropped, which would leave the editor stuck in its closing state.
    private func dismissPage(_ page: NSViewController) {
        guard detailPage === page else { return }
        guard !isTransitioningDetail else {
            pendingDismissals.append { [weak self, weak page] in
                guard let self, let page else { return }
                self.dismissPage(page)
            }
            return
        }
        appState.clearDeadlineRefusal(in: pane)
        listPageView.isHidden = false
        slide(push: false, front: detailLeadingConstraint, back: listLeadingConstraint) { [weak self] in
            guard let self else { return }
            // Removing the focused editor would leave the window itself as
            // first responder, off the responder chain ⌘N/⌘F travel, so
            // focus goes back to the list. Judged once the slide ends, so
            // a click elsewhere meanwhile (the other pane, a field) stands.
            let hadFocus = detailPageView.map { Self.firstResponder(in: $0) } ?? false
            removeDetail(page)
            if hadFocus {
                restoreListFocus()
            }
        }
    }

    /// Back on the list page: what had focus before the push if it is still
    /// there, else the rows (the quick-add field when the list is empty).
    private func restoreListFocus() {
        guard let window = view.window else { return }
        if let previous = listFocusBeforeDetail,
           previous.window === window,
           previous.isDescendant(of: listPageView),
           window.makeFirstResponder(previous) {
            return
        }
        if let rows = contentView.rowsFocusView, window.makeFirstResponder(rows) {
            return
        }
        quickAddView.focusField()
    }

    /// Shows a subtask's editor over its parent's editor (#15), with the
    /// same slide as list to editor. Back on it returns to the
    /// parent's editor, not the list.
    private func presentSubtaskDetail(for child: TaskItem) {
        guard let parentDetail = detailController,
              let pageView = detailPageView,
              subtaskDetailController == nil,
              !isTransitioningDetail,
              !parentDetail.isClosing
        else {
            return
        }

        appState.clearDeadlineRefusal(in: pane)
        let parentTitle = parentDetail.titleField.stringValue
        let subtaskDetail = makeEditor(for: child, backTitle: parentTitle.isEmpty ? nil : parentTitle)
        addChild(subtaskDetail)
        subtaskDetailController = subtaskDetail

        let subtaskPage = makePage(holding: subtaskDetail.view)
        let leading = attach(subtaskPage, to: pageView, offset: pageView.bounds.width)
        _ = pin(subtaskDetail.view, slidingIn: subtaskPage)
        subtaskPageView = subtaskPage
        subtaskLeadingConstraint = leading

        let hadFocus = Self.firstResponder(in: parentDetail.view)
        slide(push: true, front: leading, back: detailContentLeadingConstraint) {
            parentDetail.view.isHidden = true
        }
        view.window?.makeFirstResponder(hadFocus ? subtaskDetail.titleField : subtaskDetail.view)
    }

    /// Waits for a running slide like `dismissPage(_:)`.
    private func dismissSubtaskDetail(_ subtaskDetail: TaskDetailAppKitViewController) {
        guard subtaskDetailController === subtaskDetail else { return }
        guard !isTransitioningDetail else {
            pendingDismissals.append { [weak self, weak subtaskDetail] in
                guard let self, let subtaskDetail else { return }
                self.dismissSubtaskDetail(subtaskDetail)
            }
            return
        }
        appState.clearDeadlineRefusal(in: pane)
        let hadFocus = Self.firstResponder(in: subtaskDetail.view)
        guard let parentDetail = detailController ?? embeddedDetail else {
            removeSubtaskDetail()
            return
        }
        parentDetail.view.isHidden = false
        // After Return saved the subtask, focus goes to the parent's editor
        // rather than its title, where a held Return would save it too.
        let focusesTitle = hadFocus && !subtaskDetail.isClosingFromReturn
        view.window?.makeFirstResponder(focusesTitle ? parentDetail.titleField : parentDetail.view)
        slide(
            push: false,
            front: subtaskLeadingConstraint,
            back: detailContentLeadingConstraint ?? embeddedPage?.contentLeading,
            across: subtaskPageView?.superview
        ) { [weak self] in
            guard let self else { return }
            removeSubtaskDetail()
            if embeddedDetail === parentDetail { selectOpenTask() }
        }
    }

    private func removeSubtaskDetail() {
        guard let subtaskDetail = subtaskDetailController else { return }
        subtaskDetail.view.removeFromSuperview()
        subtaskDetail.removeFromParent()
        subtaskPageView?.removeFromSuperview()
        subtaskPageView = nil
        subtaskLeadingConstraint = nil
        subtaskDetailController = nil
    }

    // MARK: Slides

    /// An opaque-ish page, matching the popover material, for `content`.
    private func makePage(holding content: NSView) -> NSView {
        let page = NSVisualEffectView()
        page.material = .popover
        page.blendingMode = .withinWindow
        page.state = .active
        page.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(content)
        return page
    }

    /// Lays `page` over `container`, taking it from wherever it was. An
    /// `offset` of the container's width puts it off screen to the right, so
    /// a push can slide it in.
    @discardableResult
    private func attach(
        _ page: NSView, to container: NSView, leadingInset: CGFloat = 0, offset: CGFloat = 0
    ) -> NSLayoutConstraint {
        page.removeFromSuperview()
        container.addSubview(page)
        let leading = page.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: leadingInset + offset)
        NSLayoutConstraint.activate([
            leading,
            page.topAnchor.constraint(equalTo: container.topAnchor),
            page.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            page.widthAnchor.constraint(equalTo: container.widthAnchor, constant: -leadingInset)
        ])
        return leading
    }

    /// Pins `content` to fill `page` through a leading constraint (rather
    /// than a trailing one) so it can be slid aside.
    private func pin(_ content: NSView, slidingIn page: NSView) -> NSLayoutConstraint {
        let leading = content.leadingAnchor.constraint(equalTo: page.leadingAnchor)
        NSLayoutConstraint.activate([
            leading,
            content.topAnchor.constraint(equalTo: page.topAnchor),
            content.bottomAnchor.constraint(equalTo: page.bottomAnchor),
            content.widthAnchor.constraint(equalTo: page.widthAnchor)
        ])
        return leading
    }

    /// The one navigation slide, for list to editor and editor to subtask
    /// editor alike. A push slides the `front` page in from the right while
    /// the page behind (`back`) parallax-slides left; a pop reverses it.
    /// Blocks other pushes and pops while it runs; with Reduce Motion (or
    /// no window to animate in) it jumps to the end at once.
    private func slide(
        push: Bool,
        front: NSLayoutConstraint?,
        back: NSLayoutConstraint?,
        across container: NSView? = nil,
        completion: @escaping @MainActor () -> Void
    ) {
        let width = (container ?? containerView).bounds.width
        guard shouldAnimateDetailTransition else {
            front?.constant = push ? 0 : width
            back?.constant = 0
            completion()
            return
        }

        containerView.layoutSubtreeIfNeeded()
        isTransitioningDetail = true
        let parallaxOffset = -width * Self.listParallaxFactor
        runDetailSlide(Self.detailTransitionDuration, { animated in
            (animated ? front?.animator() : front)?.constant = push ? 0 : width
            (animated ? back?.animator() : back)?.constant = push ? parallaxOffset : 0
        }, { [weak self] in
            // A window that is not on screen can stop the animation short of
            // its end; land the pages exactly.
            front?.constant = push ? 0 : width
            back?.constant = push ? parallaxOffset : 0
            completion()
            self?.isTransitioningDetail = false
            self?.runPendingDismissals()
            self?.onPageSettled?()
        })
    }

    /// Runs the dismissals that waited for a slide. One that starts another
    /// slide sends the rest back to wait for that one.
    private func runPendingDismissals() {
        let pending = pendingDismissals
        pendingDismissals = []
        for dismiss in pending {
            dismiss()
        }
    }

    /// The real slide: an ease-out `NSAnimationContext` group whose
    /// completion hops back to the main actor.
    private static func animateDetailSlide(
        duration: TimeInterval,
        changes: @escaping @MainActor (_ animated: Bool) -> Void,
        completion: @escaping @MainActor () -> Void
    ) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            changes(true)
        }, completionHandler: {
            Task { @MainActor in completion() }
        })
    }

    /// Whether keyboard focus is inside `container`, so Escape keeps reaching
    /// whichever editor is on screen after a subtask push or pop.
    private static func firstResponder(in container: NSView) -> Bool {
        focusedView(in: container) != nil
    }

    /// The view inside `container` with keyboard focus, if any; a field
    /// being edited stands for its field editor.
    static func focusedView(in container: NSView) -> NSView? {
        guard let responder = container.window?.firstResponder else { return nil }
        let view: NSView?
        if let textView = responder as? NSTextView, textView.isFieldEditor {
            view = textView.delegate as? NSView
        } else {
            view = responder as? NSView
        }
        guard let view, view.isDescendant(of: container) else { return nil }
        return view
    }

    private func removeDetail(_ detail: NSViewController) {
        removeSubtaskDetail()
        detail.view.removeFromSuperview()
        detail.removeFromParent()
        detailPageView?.removeFromSuperview()
        detailPageView = nil
        detailPage = nil
        detailLeadingConstraint = nil
        detailContentLeadingConstraint = nil
        onPageSettled?()
    }

    private var shouldAnimateDetailTransition: Bool {
        view.window != nil
            && containerView.bounds.width > 0
            && !prefersReducedMotion()
    }

    private func configureContentView(_ contentView: TaskListContentView) {
        contentView.allowsMultipleSelection = true
        contentView.linkOpener = .system(alerts: alerts)
        contentView.onOpenTask = { [weak self] task in
            guard let self else { return }
            if let editorPane {
                onActivate?()
                editorPane.show([task], from: self)
            } else if showsEditorBeside {
                updateEmbeddedEditor(for: [task])
            } else {
                presentTaskDetail(for: task)
            }
        }
        contentView.onActivateTask = { [weak self] task in
            guard let self else { return }
            if let editorPane {
                onActivate?()
                editorPane.show([task], from: self)
                editorPane.focusTitleField()
            } else if showsEditorBeside {
                updateEmbeddedEditor(for: [task])
                embeddedDetail?.focusTitleField()
            } else {
                presentTaskDetail(for: task)
            }
        }
        contentView.onSelectionChange = { [weak self] tasks in
            self?.selectionDidChange(tasks)
        }
        contentView.onToggleSelection = { [weak self] tasks in
            self?.setSelection(tasks, completed: TaskSelectionRules.completionTarget(for: tasks))
        }
        contentView.onDeleteSelection = { [weak self] tasks in
            self?.requestDelete(tasks)
        }
        contentView.selectionMenu = { [weak self] _ in
            guard let self else { return nil }
            let items = selectionMenuItems()
            guard !items.isEmpty else { return nil }
            let menu = NSMenu()
            menu.autoenablesItems = false
            items.forEach(menu.addItem)
            return menu
        }
        contentView.onToggleTask = { [appState, pane] task in
            Task {
                await appState.toggleTask(task, in: pane)
            }
        }
        contentView.onDeleteTask = { [weak self] task in
            self?.confirmDeletion([task]) { [weak self] confirmed in
                guard let self, confirmed else { return }
                Task { [appState, pane] in
                    await appState.deleteTask(task, in: pane)
                }
            }
        }
        contentView.onMoveTaskToList = { [weak self] task, listID in
            guard let self else { return }
            // The composer row belongs to the row that is about to leave the list.
            if addingSubtaskParentID == task.id {
                closeAddSubtaskField()
            }
            Task { [appState, pane] in
                await appState.moveTask(task, toList: listID, from: pane)
            }
        }
        contentView.onMoveTask = { [appState, pane] task, newParentID, previousTaskID in
            Task {
                await appState.moveTask(task, toParent: newParentID, after: previousTaskID, in: pane)
            }
        }
        contentView.onMoveTaskCommand = { [appState, pane] task, command in
            Task {
                await appState.moveTask(task, by: command, in: pane)
            }
        }
        contentView.onBeginAddSubtask = { [weak self] task in
            self?.openAddSubtaskField(for: task)
        }
        contentView.onAddSubtask = { [weak self] title, parentID in
            Task { [weak self] in
                guard let self,
                      let subtask = await appState.addSubtask(title: title, parentId: parentID, in: pane)
                else { return }
                contentView.flashTask(taskID: subtask.id)
            }
        }
        contentView.onCancelAddSubtask = { [weak self] in
            self?.closeAddSubtaskField()
            self?.renderListContent()
        }
        contentView.onToggleCollapsed = { [weak self] taskID in
            Task { @MainActor [weak self] in
                self?.pane.toggleCollapsed(taskID)
                self?.renderListContent()
            }
        }
        contentView.onToggleCompletedSection = { [weak self] in
            Task { @MainActor [weak self] in
                self?.showCompleted.toggle()
                self?.renderListContent()
            }
        }
        contentView.onToggleCompletedSubtasks = { [weak self] parentID in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if expandedCompletedSubtaskParentIDs.contains(parentID) {
                    expandedCompletedSubtaskParentIDs.remove(parentID)
                } else {
                    expandedCompletedSubtaskParentIDs.insert(parentID)
                }
                renderListContent()
            }
        }
    }

    /// Opens the inline subtask field under `task`. Any active filter is
    /// cleared so the parent (and the subtask about to be created) is visible,
    /// and a collapsed parent is expanded so the field itself is on screen.
    private func openAddSubtaskField(for task: TaskItem) {
        pane.searchText = ""
        pane.expandTask(task.id)
        addingSubtaskParentID = task.id
        renderListContent()
    }

    private func closeAddSubtaskField() {
        addingSubtaskParentID = nil
    }

    // MARK: - New List Composer

    /// Idempotent: the popup can dispatch "New List…" through both the item's
    /// action and its own, so a double fire must not re-render twice.
    private func openNewListComposer() {
        guard !isComposingNewList else { return }
        renamingListID = nil
        isComposingNewList = true
        renderListScreen()
    }

    private func closeNewListComposer() {
        guard isComposingNewList else { return }
        isComposingNewList = false
        renderListScreen()
    }

    /// Enter in the header field: close the field first so a slow request
    /// never leaves an editable field over a picker that is about to change,
    /// reset the per-list UI the way a list switch does (`AppState` selects
    /// the new list itself, bypassing `selectList(_:)` here), then create and
    /// select.
    private func commitNewList(title: String) {
        closeNewListComposer()
        resetPerListUIState()
        quickAddView.focusField()
        let newListAccountID = headerView.newListAccountID
        Task { [appState, pane] in
            await appState.createTaskList(title: title, in: pane, accountID: newListAccountID)
        }
    }

    // MARK: - Rename and Delete

    private func openRenameField() {
        guard renamingListID == nil,
              let listID = pane.selectedListId,
              pane.selectedViewID == nil,
              appState.canManageTaskList(listID)
        else { return }
        isComposingNewList = false
        renamingListID = listID
        renderListScreen()
    }

    private func closeRenameField() {
        guard renamingListID != nil else { return }
        renamingListID = nil
        renderListScreen()
    }

    /// Closes the field at once; the picker shows the new name when Google
    /// confirms it, and keeps the old one, with the error in the strip, when
    /// it does not. Renames the list the field was opened for, whatever the
    /// pane shows by now.
    private func commitRename(title: String) {
        guard let listID = renamingListID else { return }
        closeRenameField()
        quickAddView.focusField()
        Task { [appState] in
            await appState.renameTaskList(listID, to: title)
        }
    }

    /// Fetches the task count first, then asks through `AppState.alerts`. The
    /// question is dropped if the pane moved to another list meanwhile.
    private func requestDeleteConfirmation() {
        guard let listID = pane.selectedListId,
              pane.selectedViewID == nil,
              appState.canDeleteTaskList(listID),
              deletionRequestID == nil
        else { return }
        closeNewListComposer()
        closeRenameField()
        let requestID = UUID()
        deletionRequestID = requestID
        Task { [weak self, appState] in
            let summary = await appState.deletionSummary(forList: listID)
            guard let self, deletionRequestID == requestID else { return }
            deletionRequestID = nil
            guard let summary, pane.selectedListId == listID, pane.selectedViewID == nil, detailPage == nil else { return }
            askToDelete(summary)
        }
    }

    private func askToDelete(_ summary: TaskListDeletionSummary) {
        let alert = TaskListManagementPresentation.deleteAlert(for: summary)
        let alertID = alerts.present(alert) { [weak self] button in
            guard let self else { return }
            deleteQuestion = nil
            if button.role == .destructive {
                deleteList(summary.listID)
            } else {
                quickAddView.focusField()
            }
        }
        deleteQuestion = alertID.map { ($0, summary.listID) }
    }

    /// Takes the question down unanswered, if it is showing.
    private func closeDeleteQuestion() {
        guard let deleteQuestion else { return }
        self.deleteQuestion = nil
        alerts.dismiss(deleteQuestion.alertID)
    }

    /// Delete was clicked: the per-list UI resets the way a list switch does;
    /// `AppState` moves the pane to the next list once Google confirms.
    private func deleteList(_ listID: String) {
        resetPerListUIState()
        quickAddView.focusField()
        Task { [appState] in
            await appState.deleteTaskList(listID)
        }
    }

    /// Shared by `selectList(_:)` and `commitNewList(title:)`.
    private func resetPerListUIState() {
        showCompleted = false
        expandedCompletedSubtaskParentIDs = []
        closeAddSubtaskField()
        pane.searchText = ""
    }

    /// One-shot `--capture task` hook: the seeded tasks arrive asynchronously,
    /// so the push waits for the first render that has one to open. Only the
    /// primary pane opens it.
    private func presentTaskDetailForCaptureIfNeeded() {
        guard !hasPresentedCaptureDetail,
              pane.id == .primary,
              TaskMenuApp.captureScreen == .task,
              let task = appState.rootTasks(in: pane).first(where: {
                  !$0.isCompleted && !appState.subtasks(of: $0.id, in: pane).isEmpty
              }) ?? appState.rootTasks(in: pane).first(where: { !$0.isCompleted })
        else {
            return
        }

        hasPresentedCaptureDetail = true
        presentTaskDetail(for: task)
    }

    /// A lower pane would have no room left for the tasks.
    private static let minimumHeightForSupportCard: CGFloat = 420

    private var showsSupportCard: Bool {
        let height = containerView.bounds.height
        return hostsSupportCard && appState.showsSupportCard && (height == 0 || height >= Self.minimumHeightForSupportCard)
    }

    /// Between the list and the add-task field, which stays where it is.
    private func renderSupportCard() {
        guard showsSupportCard != (supportCardView != nil) else { return }
        if let supportCardView {
            listPageView.removeArrangedSubview(supportCardView)
            supportCardView.removeFromSuperview()
            self.supportCardView = nil
            return
        }
        let card = SupportCardView()
        card.onLeaveTip = { [weak self] in
            self?.appState.dismissSupportCard()
            self?.onOpenSupport()
        }
        card.onDecline = { [weak self] in
            self?.appState.dismissSupportCard()
        }
        let index = listPageView.arrangedSubviews.firstIndex(of: contentView).map { $0 + 1 }
        listPageView.insertArrangedSubview(card, at: index ?? 0)
        card.widthAnchor.constraint(equalTo: listPageView.widthAnchor).isActive = true
        supportCardView = card
    }

    private func renderListScreen() {
        presentTaskDetailForCaptureIfNeeded()
        renderSupportCard()
        let listTitle = appState.paneTitle(pane)
        let view = appState.savedView(in: pane)
        // A list deleted or switched away from elsewhere (the other pane, a
        // refresh), or a view picked, takes its pending rename or question
        // with it.
        if let deleteQuestion, deleteQuestion.listID != pane.selectedListId || view != nil {
            closeDeleteQuestion()
        }
        if renamingListID != nil, renamingListID != appState.selectedList(in: pane)?.id || view != nil {
            renamingListID = nil
        }
        // Lists only: a view has Edit View… and Delete View… in their place.
        let manageableListID = view == nil ? pane.selectedListId : nil
        headerView.isSideBySideEnabled = appState.sideBySideListsEnabled
        headerView.isPinned = appState.isPopoverPinned
        #if DEBUG
        headerView.isForcingOffline = appState.forcesOffline
        #endif
        headerView.render(
            listTitle: listTitle,
            taskLists: appState.taskLists,
            selectedListID: pane.selectedListId,
            sortOrder: pane.sortOrder,
            isSortReversed: pane.isSortReversed,
            isLoading: pane.isLoading,
            isComposingNewList: isComposingNewList,
            accounts: appState.accounts,
            pendingListIDs: Set(appState.taskLists.map(\.id).filter { appState.isPending(listID: $0) }),
            settingsListIDs: Set(appState.taskLists.map(\.id).filter(appState.settingsSync.isSettingsList)),
            viewSort: view?.sort,
            viewShowsCompleted: view?.showsCompleted ?? true,
            viewSortReversed: view?.isSortReversed ?? false,
            savedViews: appState.savedViews,
            fixedViewNames: Dictionary(uniqueKeysWithValues: FixedView.allCases.map { ($0, appState.view($0).name) }),
            selectedViewID: pane.selectedViewID,
            offersSavedViews: appState.isSignedIn,
            paneAccount: appState.paneAccount(pane),
            isRenamingList: renamingListID != nil,
            canRenameList: manageableListID.map(appState.canManageTaskList) ?? false,
            canDeleteList: manageableListID.map(appState.canDeleteTaskList) ?? false,
            isDefaultList: manageableListID.map(appState.isDefaultTaskList) ?? false
        )
        if view != nil {
            quickAddView.titleForTarget = { [weak self] picked in
                guard let self else { return listTitle }
                return appState.addTargetTitle(in: pane, selectedTaskIDs: addTargetSelection, pickedListID: picked) ?? listTitle
            }
            quickAddView.accountForTarget = { [weak self] picked in
                guard let self else { return nil }
                return appState.addTargetAccount(in: pane, selectedTaskIDs: addTargetSelection, pickedListID: picked)
            }
            quickAddView.render(
                listTitle: appState.viewDefaultList(in: pane)?.title ?? listTitle,
                targetLists: appState.viewResolution(in: pane)?.lists ?? [],
                accounts: appState.accounts
            )
        } else {
            quickAddView.titleForTarget = nil
            quickAddView.accountForTarget = nil
            quickAddView.render(listTitle: listTitle)
        }
        // Nothing can be added to finished tasks.
        quickAddView.isHidden = view?.show == .completed
        quickAddSeparator.isHidden = quickAddView.isHidden
        if renderedAddFieldPlace != addFieldPlace {
            renderedAddFieldPlace = addFieldPlace
            putBackRefusedTask()
        }
        let note = appState.viewResolution(in: pane)?.note
        viewNoteLabel.stringValue = note ?? ""
        viewNoteLabel.isHidden = note == nil
        searchBarView.render(
            searchText: pane.searchText,
            isSearching: pane.isSearching,
            resultCount: appState.searchMatchCount(in: pane)
        )
        renderListContent()
    }

    private func renderListContent() {
        // The inline subtask field goes with its parent: deleted, completed or
        // nested, here, in the other pane or by a refresh. Left set, it would
        // keep Move and dragging switched off with no field on screen.
        if let parentID = addingSubtaskParentID,
           !pane.tasks.contains(where: { $0.id == parentID && $0.parent == nil && !$0.isCompleted }) {
            closeAddSubtaskField()
        }
        contentView.render(
            appState: appState,
            pane: pane,
            showCompleted: showCompleted,
            expandedCompletedSubtaskParentIDs: expandedCompletedSubtaskParentIDs,
            addingSubtaskParentID: addingSubtaskParentID
        )
        applyInitialSelectionIfNeeded()
        highlightReturnedRow()
    }

    private func selectView(_ id: UUID) {
        guard id != pane.selectedViewID else { return }
        closeNewListComposer()
        closeRenameField()
        closeDeleteQuestion()
        resetPerListUIState()
        Task { [appState, pane] in
            await appState.selectView(id, in: pane)
        }
    }

    // MARK: - Saved View Editor

    /// Pushes the view editor like the task editor. Idempotent: AppKit can
    /// send "New View…" twice.
    private func presentViewEditor(editing view: SavedView?) {
        guard detailPage == nil, !isTransitioningDetail else { return }
        closeNewListComposer()
        closeRenameField()
        closeDeleteQuestion()
        closeAddSubtaskField()
        listFocusBeforeDetail = Self.focusedView(in: listPageView)
        weak var openedEditor: SavedViewEditorViewController?
        let editor = SavedViewEditorViewController(
            view: view,
            taskLists: appState.ordinaryLists,
            accounts: appState.accounts,
            isShared: appState.settingsSync.isOn,
            onSave: { [weak self] saved in
                guard let self else { return }
                let isNew = !appState.savedViews.contains { $0.id == saved.id }
                appState.saveView(saved)
                if isNew {
                    resetPerListUIState()
                    Task { [appState, pane] in
                        await appState.selectView(saved.id, in: pane)
                    }
                }
                if let openedEditor { dismissPage(openedEditor) }
            },
            onCancel: { [weak self] in
                guard let self, let openedEditor else { return }
                guard openedEditor.hasChanges else {
                    dismissPage(openedEditor)
                    return
                }
                alerts.confirmDiscard(.discardView) { [weak self, weak openedEditor] in
                    if let openedEditor { self?.dismissPage(openedEditor) }
                }
            }
        )
        openedEditor = editor
        pushPage(editor)
    }

    /// Deleting a view removes only its settings; no task is touched.
    private func confirmDeleteView() {
        guard let view = appState.savedView(in: pane) else { return }
        let alert = NSAlert()
        alert.messageText = SavedViewPresentation.deleteTitle(view)
        alert.informativeText = SavedViewPresentation.deleteDetail
        alert.addButton(withTitle: "Delete View")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        resetPerListUIState()
        appState.deleteView(view.id)
    }

    private func selectList(_ listID: String) {
        guard listID != pane.selectedListId || pane.selectedViewID != nil else { return }
        closeNewListComposer()
        closeRenameField()
        closeDeleteQuestion()
        resetPerListUIState()
        Task { [appState, pane] in
            await appState.selectList(listID, in: pane)
        }
    }

    /// What the add field adds to: the list or saved view on screen.
    private enum AddFieldPlace: Hashable {
        case list(String?)
        case view(UUID)
    }

    private struct RefusedTask {
        let draft: TaskQuickAddDraft
        let targetListID: String?
    }

    private var addFieldPlace: AddFieldPlace {
        pane.selectedViewID.map(AddFieldPlace.view) ?? .list(pane.selectedListId)
    }

    /// Back in the add field only where the task was typed: under another
    /// list, Return would add it there.
    private func putBack(_ task: RefusedTask, in place: AddFieldPlace) {
        if place == addFieldPlace {
            quickAddView.restore(task.draft, targetListID: task.targetListID)
        } else {
            refusedTasks[place] = task
        }
    }

    /// Called as a list or view comes on screen. The task waits for the next
    /// time if something else is typed in the field.
    private func putBackRefusedTask() {
        guard quickAddView.isEmpty, let task = refusedTasks.removeValue(forKey: addFieldPlace) else { return }
        quickAddView.restore(task.draft, targetListID: task.targetListID)
    }

    /// A date chosen for the next task can wait in the add field overnight,
    /// and a pinned popover can stay open.
    private func observeDayChanges() {
        dayChangeObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.quickAddView.refreshDateTitle()
                self?.renderListContent()
            }
        }
    }

    /// Tracks the pane's own state, never the primary-pane forwarders on
    /// `AppState`, so the secondary pane re-renders on its own changes.
    private func observeAppState() {
        appStateObserver.observe { [appState, pane] in
            _ = pane.isLoading
            _ = appState.savedTasksDate
            _ = appState.savedOnlyListIDs
            _ = appState.taskLists
            _ = pane.selectedListId
            _ = pane.selectedViewID
            _ = appState.savedViews
            _ = appState.changedFixedViews
            _ = pane.viewDay
            _ = pane.tasks
            _ = pane.collapsedTaskIDs
            _ = pane.searchText
            _ = pane.sortOrder
            _ = pane.isSortReversed
            _ = appState.sideBySideListsEnabled
            // Row markers clear as Google confirms each queued edit.
            _ = appState.pendingEdits
            #if DEBUG
            _ = appState.forcesOffline
            #endif
            _ = appState.isPopoverPinned
            _ = appState.notesPreviewEnabled
            _ = appState.markdownNotesEnabled
            _ = appState.showsSupportCard
        } onChange: { [weak self] in
            self?.renderListScreen()
        }
    }
}

extension TaskListAppKitViewController: NSMenuItemValidation {
    /// Greys out ⌘N/⌘F whenever the list page is not showing. Note this is the
    /// *display* half of the scoping only: `performKeyEquivalent` was observed
    /// to still claim the event for a disabled item, so the guards inside
    /// `focusQuickAdd`/`focusFilterField` are what actually make them inert.
    /// Everything else must stay enabled — the clipboard items resolve to a text
    /// view earlier in the responder chain, but a blanket `false` here would be
    /// a silent trap for anything that does reach this controller.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(focusQuickAdd(_:)), #selector(focusFilterField(_:)):
            return isShowingListPage
                && (menuItem.action != #selector(focusQuickAdd(_:)) || !quickAddView.isHidden)
        default:
            return true
        }
    }
}

/// Where the keyboard was inside a view, to put it back once the view has
/// moved: taking a view out of its window ends the typing in it.
@MainActor
struct EditorFocus {
    private weak var view: NSView?
    private let selection: NSRange?

    /// nil when the focus is elsewhere.
    init?(in container: NSView) {
        guard let view = TaskListAppKitViewController.focusedView(in: container) else { return nil }
        self.view = view
        selection = (container.window?.firstResponder as? NSTextView)?.selectedRange()
    }

    /// False when the view is gone or covered.
    @discardableResult
    func restore() -> Bool {
        guard let view, let window = view.window, !view.isHiddenOrHasHiddenAncestor,
              window.makeFirstResponder(view)
        else { return false }
        if let selection, let text = window.firstResponder as? NSTextView,
           NSMaxRange(selection) <= (text.string as NSString).length {
            text.setSelectedRange(selection)
        }
        return true
    }
}

/// A few points of drag area over the hairline between the list and the
/// editor beside it; shows the resize cursor and reports drags.
@MainActor
final class EditorDividerHandle: NSView {
    static let hitWidth: CGFloat = 7
    var onDrag: ((NSPoint) -> Void)?

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        onDrag?(event.locationInWindow)
    }
}
