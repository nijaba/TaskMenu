import AppKit

@MainActor
private enum TaskDetailViewMetrics {
    static let horizontalInset: CGFloat = 12
    /// The notes box: its height in Edit and for short notes, and the most
    /// View mode grows it to (#42).
    static let notesMinHeight: CGFloat = 62
    static let notesMaxHeight: CGFloat = 200
    /// Just taller than its controls, so three rows fit beside a tall title.
    static let metaRowHeight: CGFloat = 28
    static let subtaskRowHeight: CGFloat = 32
    static let maxVisibleSubtaskRows: CGFloat = 6
    /// Rows the subtask list keeps when the editor runs short of height (a
    /// wrapped title, the demo banner or error strip): it scrolls instead.
    static let minVisibleSubtaskRows: CGFloat = 2
    static var subtaskScrollMaxHeight: CGFloat {
        subtaskRowHeight * maxVisibleSubtaskRows
    }
    /// The subtask list's wanted height gives way below this, under the
    /// controls' compression resistance (750), so a tall title takes its
    /// rows rather than pushing the editor out of the popover.
    static let subtaskPreferredHeightPriority = NSLayoutConstraint.Priority(rawValue: 740)
    static var contentWidth: CGFloat {
        TaskMenuMetrics.popoverWidth - horizontalInset * 2
    }
    /// Fixed notes height in the popover, and the floor when filling.
    static let notesMinimumHeight: CGFloat = 62
    /// About eight lines: notes keep this much before subtasks take more
    /// height than their usual five rows.
    static let notesPreferredFillHeight: CGFloat = 140
    /// What opened notes keep before the subtasks get more than two rows.
    static let openNotesHeight: CGFloat = 200
    /// Notes this little longer than their box are not worth a button.
    static let notesCutSlack: CGFloat = 50
}

@MainActor
final class TaskDetailAppKitViewController: NSViewController, NSTextViewDelegate, NSTextFieldDelegate {
    private let appState: AppState
    /// The pane this editor was pushed from; every read and mutation goes
    /// through it, so the second pane's editor never touches the first's list.
    private let pane: TaskListPane
    private var task: TaskItem
    private let closeEditor: () -> Void
    /// Whether the editor is gone, so a refused deadline can't be shown in it.
    private var hasLeft: Bool { isDismissed || (wasRemoved && parent == nil) }
    private var isDismissed = false
    /// Hosts also take it out to put it elsewhere, as the popover resizes.
    private var wasRemoved = false
    /// Back button label; defaults to the list title. A subtask editor pushed
    /// from its parent's editor names the parent instead.
    var backTitle: String? {
        didSet {
            guard backTitle != oldValue, isViewLoaded else { return }
            showBackTitle()
        }
    }
    /// Set by the host to push a subtask's editor when a subtask row is clicked.
    var onOpenSubtask: ((TaskItem) -> Void)?
    /// Set once ×, Back, Delete or a list move has started: the editor closes
    /// when that lands, so no subtask editor may open over it meanwhile.
    private(set) var isClosing = false
    private var isDeleting = false
    /// Set when Return in the title started the save that closes the
    /// editor. A subtask editor closed that way hands focus to its parent's
    /// editor, not its title, so a held Return does not save the parent too.
    private(set) var isClosingFromReturn = false

    private let rootStack = TaskDetailRootView()
    /// Internal so tests can type into it before a save or move.
    let titleField = TaskTitleField()
    /// Internal so tests can read and type into the notes.
    let notesTextView = MarkdownNotesTextView()
    /// Whether this editor formats notes as Markdown (#42), read once at
    /// load so a Settings change never swaps controls under the cursor.
    let formatsMarkdown: Bool
    /// View shows the formatted notes, Edit the plain text. A click on the
    /// formatted notes starts editing and leaving them ends it; empty notes,
    /// and every note without Markdown, are always in Edit.
    private(set) var notesMode: TaskDetailNotesMode = .edit
    /// The raw notes while the View mode shows their formatted copy.
    private var notesSource: String
    /// Whether the cursor is in the notes. The format buttons show only then.
    private(set) var isTypingNotes = false
    /// The row of format buttons under the notes; nil without Markdown.
    private(set) var formatButtons: NSStackView?
    /// Tests replace it to hold the button down.
    var isMouseButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    /// Watches for clicks outside the notes while typing in them.
    private var clickMonitor: TaskDetailClickMonitor?
    /// Everything below the header.
    private weak var contentView: NSView?
    private var clickedOutsideNotes = false
    private var defaultLinkTextAttributes: [NSAttributedString.Key: Any] = [:]
    private let notesPlaceholderLabel = TaskMenuAppKit.label(
        "Notes",
        font: .systemFont(ofSize: 13),
        color: .tertiaryLabelColor
    )
    /// The due date and deadline rows. Internal so tests can drive them.
    let dueDateField: TaskDetailDateField
    let deadlineField: TaskDetailDateField
    /// The deadline the editor opened with; see `changesDeadline`.
    private var originalDeadline: Date?
    /// The task as the fields were filled from it, or last saved while the
    /// editor stayed open. `task` follows later refreshes and the fields
    /// don't, so what the user changed is judged against this.
    private var openedTask: TaskItem
    /// The notes this editor opened with or sent by ticking a box. Any
    /// other notes on the task were written elsewhere; see `savedBaseline`.
    private var ownNotes: Set<String?>
    /// The last of them known to be saved.
    private var savedNotes: String?
    /// What was last sent to be saved, while ticks are still being saved.
    private var sentNotes: String?
    private var ticksBeingSaved = 0
    /// Internal so tests can inspect the list picker's items and state.
    let listPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    /// Internal so tests can measure the editor's layout.
    let subtaskScrollView = NSScrollView()
    private let subtaskDocumentView = TaskDetailFlippedDocumentView()
    let subtaskListStack = NSStackView()
    /// The wanted height (up to six rows); filling, the six-row box.
    private var subtaskScrollHeightConstraint: NSLayoutConstraint?
    private var subtaskPreferredHeightConstraint: NSLayoutConstraint?
    private var subtaskMaximumHeightConstraint: NSLayoutConstraint?
    /// The popover's floor (up to two rows) and cap, so a three-line title
    /// shrinks the list instead of pushing Delete Task out of view.
    private var subtaskScrollMinHeightConstraint: NSLayoutConstraint?
    private var subtaskScrollMaxHeightConstraint: NSLayoutConstraint?
    private(set) var addSubtaskField: TaskMenuTextField?
    private(set) var addSubtaskRowView: NSView?
    private var addSubtaskFieldNeedsInitialFocus = false
    var dueDatePicker: NSDatePicker? { dueDateField.picker }
    var dueDateClearButton: NSButton? { dueDateField.clearButton }
    /// The open calendar, of either date row.
    private var calendarOverlay: TaskCalendarOverlay?
    var calendarPicker: NSDatePicker? { calendarOverlay?.picker }
    private(set) weak var backButton: NSButton?
    /// Internal so tests can press it and check where it sits.
    private(set) weak var deleteButton: NSButton?
    /// The task's own circle, beside its title.
    private(set) weak var doneCircle: NSButton?
    /// What the circle shows while a tap is being saved; nil is the task's own
    /// state. The count tells an older tap that a newer one has taken over.
    private var tappedCompletion: Bool?
    private var tapCount = 0
    /// The open subtasks that were ticked with the task here.
    private var tickedWithTask: [String] = []
    /// The last save of a tap on the circle, which its tick waits for; false
    /// when Google refused it.
    private var savingEdits: Task<Bool, Never>?
    /// The notes box's wanted height; View mode fits it to the notes.
    private(set) var notesHeightConstraint: NSLayoutConstraint?
    private var notesPreferredHeightConstraint: NSLayoutConstraint?
    /// Over the end of notes that are cut because the subtasks take the room.
    /// Internal so tests can press it.
    private(set) lazy var showMoreView = TaskDetailShowMoreView { [weak self] in self?.openNotes() }
    var notesAreCut: Bool { !showMoreView.isHidden }
    /// Show More or a click in cut notes gave them the subtasks' room, until
    /// the editor closes.
    private(set) var notesAreOpen = false
    /// Typing started in them, so they are not cut any more.
    private var notesStayWhole = false
    private let appStateObserver = TaskMenuAppStateObserver()

    var taskID: String { task.id }
    var isCalendarOpen: Bool { calendarOverlay != nil }
    /// The notes box; internal so tests can measure it.
    var notesScrollView: NSScrollView? { notesTextView.enclosingScrollView }

    /// Beside the list, or in the editor pane, where no page is under it.
    var standsBesideList = false {
        didSet {
            guard standsBesideList != oldValue, isViewLoaded else { return }
            showBackTitle()
        }
    }
    /// A subtask's editor over its parent's goes back with an arrow. Every
    /// other one closes with ×, and both save.
    var returnsToParent: Bool { backTitle != nil && !standsBesideList }
    /// In a pane, or beside the list, the editor stretches to its host: fields
    /// span the width, subtasks show every row that fits, and notes take
    /// the remaining height. Over the list it keeps the fixed 320 pt layout.
    /// Set before the view loads.
    var fillsAvailableSpace = false
    /// Set by a host with a header row of its own (the editor pane): the
    /// editor's header (×, the title and the trash) is then not added above
    /// the editor, and the host shows `headerView` in its own row instead, so
    /// there is one header.
    var hostsHeaderElsewhere = false
    /// The editor's header row, built with the view.
    private(set) var headerView: NSView?
    /// The text size: the title, notes, labels and
    /// subtask rows grow with it. A change after the view
    /// loads re-sizes the title, notes and subtask rows in place.
    var textScale: CGFloat = 1 {
        didSet {
            guard textScale != oldValue, isViewLoaded else { return }
            titleField.font = .systemFont(ofSize: 13 * textScale, weight: .medium)
            if formatsMarkdown, notesMode == .view {
                // Re-render rather than flatten the formatted runs to one font.
                renderNotesView()
            } else {
                notesTextView.font = .systemFont(ofSize: 13 * textScale)
                notesTextView.typingAttributes = plainNotesAttributes
            }
            notesPlaceholderLabel.font = .systemFont(ofSize: 13 * textScale)
            showMoreView.textScale = textScale
            renderSubtasks()
            renderCompletion()
        }
    }

    /// A subtask row's height at this editor's text size.
    private var subtaskRowHeight: CGFloat {
        (TaskDetailViewMetrics.subtaskRowHeight * textScale).rounded()
    }

    private var subtaskScrollMaxHeight: CGFloat {
        subtaskRowHeight * TaskDetailViewMetrics.maxVisibleSubtaskRows
    }

    /// The list the task was opened from: a save as the pane changes to
    /// another list still goes there.
    private let openedListID: String?

    /// Saves typed changes without leaving; used when the editor beside the
    /// list switches to another task or goes away. Does nothing when the
    /// title, notes, due day and deadline are unchanged.
    func saveIfEdited() {
        // An edit of a task being deleted has nowhere to go.
        guard isViewLoaded, !isDeleting else { return }
        // A move takes care of what is typed itself.
        if !isClosing { addSubtask() }
        guard hasUnsavedChanges else { return }
        let edited = editedTaskFromFields()
        let changesDeadline = changesDeadline
        // The editor may stay open: the same change is not sent again.
        let opened = savedBaseline()
        let unsavedFrom = originalDeadline
        openedTask = edited
        ownNotes.insert(edited.notes)
        savedNotes = edited.notes
        sentNotes = edited.notes
        originalDeadline = deadlineField.date
        Task { [appState, pane, openedListID, savingEdits] in
            _ = await savingEdits?.value
            let outcome = await appState.updateTask(
                edited, openedAs: opened, changesDeadline: changesDeadline, in: pane, openedInListID: openedListID
            )
            guard outcome == .deadlineRefused else { return }
            self.originalDeadline = unsavedFrom
            self.openedTask.deadline = opened.deadline
            await saveWithoutDeadline(edited, openedAs: opened)
        }
    }

    /// After Google refused the deadline of an editor that is gone: nothing is
    /// left to come back to, so the rest of the edit is saved without it. The
    /// error strip says why it is missing.
    private func saveWithoutDeadline(_ edited: TaskItem, openedAs opened: TaskItem) async {
        var rest = edited
        rest.deadline = opened.deadline
        await appState.updateTask(
            rest, openedAs: opened, in: pane, openedInListID: openedListID, keepsDeadlineRefusal: true
        )
    }

    private func onDismiss() {
        isDismissed = true
        closeEditor()
    }

    override func removeFromParent() {
        wasRemoved = true
        super.removeFromParent()
    }

    private var hasUnsavedChanges: Bool {
        var lastSaved = openedTask
        lastSaved.notes = savedNotes
        return changesDeadline || !PendingEditQueue.hasSameFields(editedTaskFromFields(), lastSaved)
    }

    /// Whether Escape would drop something typed here. Notes sent by ticking a
    /// box are on their way already.
    private var hasChangesToDrop: Bool {
        guard isViewLoaded else { return false }
        var edited = editedTaskFromFields()
        if ownNotes.contains(edited.notes) { edited.notes = openedTask.notes }
        return changesDeadline || hasTypedSubtask || !PendingEditQueue.hasSameFields(edited, openedTask)
    }

    private var hasTypedSubtask: Bool {
        addSubtaskField?.stringValue.contains { !$0.isWhitespace } == true
    }

    /// × and Back: saves, a subtask still being typed too, and closes.
    func saveAndClose() {
        closeCalendar()
        guard !isClosing else {
            // Pressed again while it saves: the save goes on without the
            // editor, with what was typed meanwhile.
            if !isDeleting { addSubtask() }
            saveIfEdited()
            onDismiss()
            return
        }
        addSubtask()
        if hasUnsavedChanges { saveTask() } else { onDismiss() }
    }

    func focusTitleField() {
        view.window?.makeFirstResponder(titleField)
    }

    init(
        appState: AppState,
        pane: TaskListPane? = nil,
        task: TaskItem,
        backTitle: String? = nil,
        alerts: AlertService? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.appState = appState
        self.pane = pane ?? appState.primaryPane
        self.task = task
        self.openedListID = appState.listID(ofTaskID: task.id, in: self.pane)
        self.dueDateField = TaskDetailDateField(date: task.dueDate, calendarLabel: "Choose a scheduled date")
        self.deadlineField = TaskDetailDateField(date: task.deadlineDate, calendarLabel: "Choose a deadline")
        self.originalDeadline = task.deadlineDate
        self.openedTask = task
        self.ownNotes = [task.notes]
        self.savedNotes = task.notes
        self.backTitle = backTitle
        self.formatsMarkdown = appState.markdownNotesEnabled
        self.notesSource = task.notes ?? ""
        closeEditor = onDismiss
        self.alerts = alerts ?? appState.alerts
        linkOpener = .system(alerts: self.alerts)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        rootStack.orientation = .vertical
        rootStack.alignment = .width
        rootStack.spacing = 0
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view = rootStack

        let header = header()
        headerView = header
        if !hostsHeaderElsewhere {
            rootStack.addArrangedSubview(header)
            rootStack.addArrangedSubview(TaskMenuAppKit.separator())
        }
        let content = content()
        rootStack.addArrangedSubview(content)
        contentView = content
        stretchArrangedSubviewsIfFilling(of: rootStack, only: [content])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureDateFields()
        renderSubtasks()
        observeAppState()
        // Empty notes are ready to type.
        setNotesMode(hasNotes ? .view : .edit, focus: false)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard fillsAvailableSpace else {
            // The text fills its box, so a click below the last line counts too.
            if let height = notesTextView.enclosingScrollView?.contentSize.height,
               abs(notesTextView.minSize.height - height) > 0.5 {
                notesTextView.minSize = NSSize(width: 0, height: height)
                notesTextView.sizeToFit()
            }
            return
        }
        // Else the scroll views still have the width of the pass before.
        rootStack.arrangedSubviews.forEach { $0.layoutSubtreeIfNeeded() }
        // Frame-based document views follow their scroll views' width.
        if let notesScrollView = notesTextView.enclosingScrollView {
            let size = notesScrollView.contentSize
            notesTextView.minSize = NSSize(width: 0, height: size.height)
            if abs(notesTextView.frame.width - size.width) > 0.5 || notesTextView.frame.height < size.height {
                notesTextView.setFrameSize(NSSize(width: size.width, height: max(notesTextView.frame.height, size.height)))
            }
        }
        if abs(subtaskDocumentView.frame.width - subtaskDocumentWidth) > 0.5 {
            updateSubtaskScrollMetrics()
        }
        updateNotesCut()
    }

    /// Long notes end in Show More while the subtasks use the room, instead
    /// of scrolling in a small box.
    private func updateNotesCut() {
        guard let scrollView = notesTextView.enclosingScrollView as? TaskDetailNotesScrollView else { return }
        var isCut = false
        let rows = CGFloat(subtaskListStack.arrangedSubviews.count)
        if fillsAvailableSpace, !notesAreOpen, !notesStayWhole, rows > TaskDetailViewMetrics.maxVisibleSubtaskRows {
            // Of the frame: a scroll bar that comes and goes changes the rest.
            let wanted = notesTextHeight(inWidth: scrollView.frame.width)
            isCut = wanted > scrollView.frame.height + TaskDetailViewMetrics.notesCutSlack
        }
        guard isCut != notesAreCut else { return }
        showMoreView.isHidden = !isCut
        scrollView.isCut = isCut
        scrollView.hasVerticalScroller = !isCut
        if isCut { notesTextView.scroll(.zero) }
    }

    /// Shows cut notes with the room of all but the first five subtasks.
    func openNotes() {
        notesStayWhole = true
        guard notesAreCut else { return }
        notesAreOpen = true
        notesPreferredHeightConstraint?.constant = TaskDetailViewMetrics.openNotesHeight
        updateSubtaskScrollMetrics()
        updateNotesCut()
    }

    /// A stack's `.width` alignment only stretches its views at the stack's
    /// low hugging priority, so the views' own fitting widths win. Filling,
    /// pin them to the stack's width instead.
    private func stretchArrangedSubviewsIfFilling(of stack: NSStackView, only views: [NSView]? = nil) {
        guard fillsAvailableSpace else { return }
        for view in views ?? stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    /// Pins `view` to the popover's content width; in the window the
    /// stack's `.width` alignment stretches it instead.
    private func fixWidthUnlessFilling(_ view: NSView) {
        guard !fillsAvailableSpace else { return }
        view.widthAnchor.constraint(equalToConstant: TaskDetailViewMetrics.contentWidth).isActive = true
    }

    override func cancelOperation(_ sender: Any?) {
        // Escape closes the calendar first so it does not also discard the edit.
        if isCalendarOpen {
            closeCalendar()
            return
        }
        guard hasChangesToDrop else {
            onDismiss()
            return
        }
        alerts.confirmDiscard(TaskDetailEditing.discardAlert()) { [weak self] in
            guard let self, !hasLeft else { return }
            onDismiss()
        }
    }

    /// Opens a link clicked in the notes (or pressed with VoiceOver), asking
    /// first for an app link. Tests inject one that records instead of opening.
    var linkOpener: TaskLinkOpener

    /// Draws this editor's questions.
    private let alerts: AlertService

    func textDidChange(_ notification: Notification) {
        guard notesMode == .edit else { return }
        notesPlaceholderLabel.isHidden = !notesTextView.string.isEmpty
        TaskLinkText.applyLinks(to: notesTextView, appResolver: linkOpener.appResolver)
    }

    /// Return in a Markdown list starts the next item (or ends the list on
    /// an empty one). Escape only ends the typing, as it closes the calendar
    /// first; the next one closes the editor.
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard textView === notesTextView, formatsMarkdown, notesMode == .edit else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)), !isCalendarOpen, isTypingNotes {
            view.window?.makeFirstResponder(view)
            return true
        }
        guard commandSelector == #selector(NSResponder.insertNewline(_:)),
              let edit = MarkdownEditing.continueList(in: textView.string, selection: textView.selectedRange())
        else { return false }
        applyNotesEdit(edit)
        return true
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard textView === notesTextView else { return false }
        if let boxLocation = MarkdownNotesRenderer.checkboxLocation(from: link) {
            toggleChecklistItem(atBoxLocation: boxLocation)
            return true
        }
        let url = (link as? URL) ?? (link as? String).flatMap { URL(string: $0) }
        guard let url else { return false }
        // Handled either way: a cancelled app link must not fall through to
        // NSTextView's own opening.
        linkOpener.openAfterCurrentEvent(url)
        return true
    }

    private func header() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = Self.headerSpacing
        container.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let leading = stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 4)
        NSLayoutConstraint.activate([
            leading,
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 9),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8)
        ])

        let backButton = TaskMenuActionButton(title: "") { [weak self] in
            self?.saveAndClose()
        }
        backButton.contentTintColor = .controlAccentColor
        // Keep long list names from colliding with the centered title.
        backButton.cell?.lineBreakMode = .byTruncatingTail
        backButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            backButton.widthAnchor.constraint(lessThanOrEqualToConstant: 110),
            backButton.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.headerIconSize),
            backButton.heightAnchor.constraint(equalToConstant: Self.headerIconSize)
        ])
        stack.addArrangedSubview(backButton)
        self.backButton = backButton
        showBackTitle()

        let spacer = TaskMenuAppKit.spacer()
        stack.addArrangedSubview(spacer)
        // One gap between its neighbours, not two.
        stack.setCustomSpacing(0, after: spacer)

        // An icon, because the 320 pt header also holds × or Back and the title.
        let deleteButton = TaskMenuActionButton(
            symbolName: "trash",
            pointSize: 13,
            accessibilityDescription: "Delete Task"
        ) { [weak self] in
            self?.askToDeleteTask()
        }
        deleteButton.setAccessibilityLabel("Delete Task")
        deleteButton.contentTintColor = .systemRed
        NSLayoutConstraint.activate([
            deleteButton.widthAnchor.constraint(equalToConstant: 24),
            deleteButton.heightAnchor.constraint(equalToConstant: 22)
        ])
        stack.addArrangedSubview(deleteButton)
        self.deleteButton = deleteButton

        let title = TaskMenuAppKit.label(
            "Edit Task",
            font: .boldSystemFont(ofSize: 13),
            color: .labelColor
        )
        container.addSubview(title)
        NSLayoutConstraint.activate([
            title.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            // In a narrow pane Back's name is cut shorter.
            title.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 4),
            title.centerYAnchor.constraint(equalTo: stack.centerYAnchor)
        ])
        return container
    }

    /// Shows × or Back, and names where Back goes: on the button and in
    /// its tooltip. Not a checkmark or "Done": that
    /// would look like marking the task done.
    private func showBackTitle() {
        guard let backButton else { return }
        let parentTitle = returnsToParent ? backTitle : nil
        backButton.image = TaskMenuAppKit.symbol(
            parentTitle == nil ? "xmark" : "chevron.left", pointSize: 12, weight: .medium,
            accessibilityDescription: parentTitle == nil ? "Close" : "Back"
        )
        backButton.title = parentTitle ?? ""
        backButton.imagePosition = backButton.title.isEmpty ? .imageOnly : .imageLeading
        backButton.toolTip = parentTitle ?? "Save and close"
        backButton.setAccessibilityLabel(parentTitle.map { "Back to \($0)" } ?? "Close")
    }

    /// Between the header's groups.
    private static let headerSpacing: CGFloat = 5

    /// The icons are about 10 pt; the buttons are as tall as the trash and at
    /// least as wide, so a click just beside an icon counts.
    private static let headerIconSize: CGFloat = 22

    /// Every format, in one row that fits the narrowest editor pane (280 pt).
    private func makeFormatButtons() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        // Takes the width of the rows around it, so the buttons start where the
        // notes do.
        stack.setHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons: [(String, String, TaskDetailNotesFormat)] = [
            ("bold", "Bold (⌘B)", .bold),
            ("italic", "Italic (⌘I)", .italic),
            ("strikethrough", "Strikethrough (⇧⌘X)", .strikethrough),
            ("textformat.size", "Heading", .line(.heading)),
            ("list.bullet", "Bullet List", .line(.bullet)),
            ("list.number", "Numbered List", .line(.numbered)),
            ("checklist", "Checklist", .line(.checklist)),
            ("text.quote", "Quote", .line(.quote)),
            ("link", "Link (⌘K)", .link),
            ("chevron.left.forwardslash.chevron.right", "Code", .code)
        ]
        for (symbol, label, format) in buttons {
            let button = TaskMenuActionButton(
                symbolName: symbol,
                pointSize: 12,
                weight: .medium,
                accessibilityDescription: label
            ) { [weak self] in
                self?.applyNotesFormat(format)
            }
            button.contentTintColor = .labelColor
            button.toolTip = label
            // Else a click could take the cursor out of the notes.
            button.refusesFirstResponder = true
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 22),
                button.heightAnchor.constraint(equalToConstant: 22)
            ])
            stack.addArrangedSubview(button)
        }
        return stack
    }

    private var hasNotes: Bool {
        !currentNotesText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A click on the formatted notes, Tab or Return in them, or VoiceOver:
    /// shows the plain text with the cursor where `renderedIndex` was clicked,
    /// or at the end. Internal so tests can start without a mouse.
    func startEditingNotes(atRenderedIndex renderedIndex: Int? = nil) {
        guard formatsMarkdown, notesMode == .view, !isClosing else { return }
        let location = renderedIndex.flatMap { index in
            notesTextView.textStorage.map {
                MarkdownNotesRenderer.sourceLocation(ofRenderedIndex: index, in: $0, source: notesSource)
            }
        }
        setNotesMode(.edit, focus: true)
        if let location {
            // Cut notes have just been given more room.
            view.layoutSubtreeIfNeeded()
            let caret = NSRange(location: location, length: 0)
            notesTextView.setSelectedRange(caret)
            notesTextView.scrollRangeToVisible(caret)
        }
    }

    private func notesFocusChanged(_ isFocused: Bool) {
        // Cut notes show whole once there is a cursor in the plain text.
        if isFocused, notesMode == .edit { openNotes() }
        guard formatsMarkdown else { return }
        if isFocused {
            if notesMode == .edit {
                showFormatButtons(true)
            } else if let event = NSApp.currentEvent, event.type == .keyDown, event.keyCode == 48 {
                // Tab starts typing, as in the other fields. Not while the
                // window is still moving the focus.
                Task { [weak self] in
                    guard let self, view.window?.firstResponder === notesTextView else { return }
                    startEditingNotes()
                }
            }
        } else if isTypingNotes {
            endNotesEditingAfterClick()
        }
    }

    /// Shows the notes formatted once the click that took the cursor out of
    /// them is over: the notes change height, and what is below them must not
    /// move from under the mouse.
    private func endNotesEditingAfterClick(wasMouseDown: Bool = false) {
        // The default mode, which a control following the mouse keeps waiting.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let isMouseDown = self.isMouseButtonDown()
                guard isMouseDown || wasMouseDown else {
                    self.endNotesEditing()
                    return
                }
                // Once more after the button is up, for the click's own action.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(50))
                    self?.endNotesEditingAfterClick(wasMouseDown: isMouseDown)
                }
            }
        }
    }

    /// A click below the header that isn't in the notes or on their format
    /// buttons ends the typing. Buttons, such as a subtask's circle, don't
    /// take the cursor themselves. Internal so tests can click without a mouse.
    func mouseWentDown(at windowPoint: NSPoint) {
        func isInside(_ view: NSView?) -> Bool {
            view.map { $0.bounds.contains($0.convert(windowPoint, from: nil)) } ?? false
        }
        clickedOutsideNotes = isTypingNotes && isInside(contentView)
            && !isInside(notesTextView.enclosingScrollView) && !isInside(formatButtons)
        if clickedOutsideNotes { endNotesEditingAfterClick(wasMouseDown: true) }
    }

    private func endNotesEditing() {
        // Without a window the popover is closed, and with a question on
        // screen the cursor comes back: both leave the notes as they are.
        guard isTypingNotes, !isClosing, let window = view.window, alerts.current == nil else { return }
        if clickedOutsideNotes, window.firstResponder === notesTextView {
            // Comes back here once the focus has moved.
            clickedOutsideNotes = false
            window.makeFirstResponder(view)
        }
        guard window.firstResponder !== notesTextView else { return }
        if hasNotes {
            setNotesMode(.view, focus: false)
        } else {
            showFormatButtons(false)
        }
    }

    private func showFormatButtons(_ isTyping: Bool) {
        isTypingNotes = isTyping
        formatButtons?.isHidden = !isTyping
        clickedOutsideNotes = false
        if !isTyping {
            clickMonitor = nil
        } else if clickMonitor == nil {
            clickMonitor = TaskDetailClickMonitor { [weak self] event in
                guard let self, event.window === view.window else { return }
                mouseWentDown(at: event.locationInWindow)
            }
        }
    }

    /// Switches the notes between the formatted copy and the plain text.
    /// Internal so tests can drive it.
    func setNotesMode(_ mode: TaskDetailNotesMode, focus: Bool) {
        let mode: TaskDetailNotesMode = formatsMarkdown ? mode : .edit
        if notesMode == .edit {
            notesSource = notesTextView.string
        }
        notesMode = mode

        // Undo history belongs to the raw text; the formatted copy is not an edit.
        notesTextView.undoManager?.removeAllActions(withTarget: notesTextView)
        if let storage = notesTextView.textStorage {
            notesTextView.undoManager?.removeAllActions(withTarget: storage)
        }
        notesTextView.onStartEditing = mode == .view
            ? { [weak self] in self?.startEditingNotes(atRenderedIndex: $0) }
            : nil
        switch mode {
        case .view:
            renderNotesView()
            showFormatButtons(false)
        case .edit:
            let attributes = plainNotesAttributes
            notesTextView.isEditable = true
            notesTextView.linkTextAttributes = defaultLinkTextAttributes
            notesTextView.textStorage?.setAttributedString(NSAttributedString(string: notesSource, attributes: attributes))
            notesTextView.typingAttributes = attributes
            TaskLinkText.applyLinks(to: notesTextView, appResolver: linkOpener.appResolver)
            notesPlaceholderLabel.isHidden = !notesSource.isEmpty
            if focus {
                openNotes()
                view.window?.makeFirstResponder(notesTextView)
                notesTextView.setSelectedRange(NSRange(location: (notesSource as NSString).length, length: 0))
            }
            showFormatButtons(formatsMarkdown && view.window?.firstResponder === notesTextView)
        }
    }

    private var plainNotesAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 13 * textScale), .foregroundColor: NSColor.labelColor]
    }

    private func renderNotesView() {
        notesTextView.isEditable = false
        notesTextView.isSelectable = true
        // Rendered links carry their own color and underline; the view adds
        // only the pointing hand, so checkboxes don't turn blue.
        notesTextView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        notesTextView.textStorage?.setAttributedString(MarkdownNotesRenderer.render(
            notesSource,
            font: .systemFont(ofSize: 13 * textScale),
            color: .labelColor,
            appResolver: linkOpener.appResolver
        ))
        notesPlaceholderLabel.isHidden = !notesSource.isEmpty
        fitNotesHeightToRenderedText()
        view.needsLayout = true
    }

    /// Grows the notes box to show the formatted notes without scrolling,
    /// between `notesMinHeight` and `notesMaxHeight`. Edit mode keeps the
    /// height View gave it, so switching modes doesn't make the editor jump.
    private func fitNotesHeightToRenderedText() {
        let wanted = notesTextHeight(inWidth: TaskDetailViewMetrics.contentWidth)
        notesHeightConstraint?.constant = min(
            max(wanted, TaskDetailViewMetrics.notesMinHeight),
            TaskDetailViewMetrics.notesMaxHeight
        )
    }

    /// The height of a notes box that wide with all of the notes in it.
    private func notesTextHeight(inWidth width: CGFloat) -> CGFloat {
        guard let storage = notesTextView.textStorage else { return 0 }
        let inset = notesTextView.textContainerInset
        let padding = notesTextView.textContainer?.lineFragmentPadding ?? 5
        // Bezel border (1 pt each side) and the text container's insets.
        let textWidth = max(width - 2 - inset.width * 2 - padding * 2, 1)
        let bounds = storage.boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return ceil(bounds.height) + inset.height * 2 + 2
    }

    /// The notes as they would be saved, whichever mode shows them.
    var currentNotesText: String {
        notesMode == .edit ? notesTextView.string : notesSource
    }

    /// Ticks or unticks a checklist item clicked in View and saves the notes
    /// right away, like a completion; other unsaved fields wait for ×.
    /// Internal so tests can click a box without a mouse.
    func toggleChecklistItem(atBoxLocation boxLocation: Int) {
        guard notesMode == .view, !isClosing,
              let updated = MarkdownEditing.toggleCheckbox(in: notesSource, boxLocation: boxLocation)
        else { return }
        notesSource = updated
        renderNotesView()
        let baseline = savedBaseline()
        var edited = baseline
        let notes = updated.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.notes = notes.isEmpty ? nil : notes
        ownNotes.insert(edited.notes)
        sentNotes = edited.notes
        ticksBeingSaved += 1
        Task { [weak self, appState, pane, openedListID, edited] in
            let outcome = await appState.updateTask(edited, openedAs: baseline, in: pane, openedInListID: openedListID)
            guard let self else { return }
            ticksBeingSaved -= 1
            if outcome == .saved { savedNotes = edited.notes }
        }
    }

    /// What a save compares against: the task as it was opened, but with the
    /// notes a ticked box has saved since. Otherwise typing in the notes after
    /// a tick would look like a conflict with another device.
    private func savedBaseline() -> TaskItem {
        var baseline = openedTask
        // The list still shows the notes from before a tick that Google hasn't
        // answered. Compared with those, unticking the box would be no change.
        if ticksBeingSaved > 0 {
            baseline.notes = sentNotes
            return baseline
        }
        baseline.notes = savedNotes
        // A tick may have failed or wait to be sent: then what the list shows
        // is what the next save starts from.
        if let current = liveTask, ownNotes.contains(current.notes) {
            baseline.notes = current.notes
        }
        return baseline
    }

    /// Applies a formatting button or shortcut to the notes.
    /// Internal so tests can drive it. Switches to Edit first if needed.
    func applyNotesFormat(_ format: TaskDetailNotesFormat) {
        guard formatsMarkdown else { return }
        if notesMode != .edit {
            setNotesMode(.edit, focus: true)
        }
        if view.window != nil, view.window?.firstResponder !== notesTextView {
            view.window?.makeFirstResponder(notesTextView)
        }
        let text = notesTextView.string
        let selection = notesTextView.selectedRange()
        applyNotesEdit(MarkdownEditing.edit(for: format, in: text, selection: selection))
    }

    /// Replaces text through the text view so the change is undoable and
    /// reaches the delegate like typing does.
    private func applyNotesEdit(_ edit: MarkdownTextEdit) {
        guard notesTextView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        notesTextView.textStorage?.replaceCharacters(
            in: edit.range,
            with: NSAttributedString(string: edit.replacement, attributes: plainNotesAttributes)
        )
        notesTextView.didChangeText()
        notesTextView.setSelectedRange(edit.selection)
        notesTextView.scrollRangeToVisible(edit.selection)
    }

    /// ⌘B, ⌘I, ⌘K and ⇧⌘X while typing in the notes.
    private func handleNotesShortcut(_ event: NSEvent) -> Bool {
        guard formatsMarkdown, notesMode == .edit else { return false }
        // Caps Lock is a modifier too, and must not get in the way.
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let format: TaskDetailNotesFormat
        switch (flags, key) {
        case ([.command], "b"): format = .bold
        case ([.command], "i"): format = .italic
        case ([.command], "k"): format = .link
        case ([.command, .shift], "x"): format = .strikethrough
        default: return false
        }
        applyNotesFormat(format)
        return true
    }

    private func content() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = fillsAvailableSpace ? .width : .leading
        stack.distribution = .fill
        stack.spacing = 10
        container.addSubview(stack)
        TaskMenuAppKit.pin(
            stack,
            to: container,
            insets: NSEdgeInsets(
                top: 12,
                left: TaskDetailViewMetrics.horizontalInset,
                bottom: 8,
                right: TaskDetailViewMetrics.horizontalInset
            )
        )

        configureTitleField()
        stack.addArrangedSubview(titleRow())
        stack.addArrangedSubview(notesFieldContainer())
        titleField.nextKeyView = notesTextView
        // Right after the notes, for VoiceOver's order as well.
        if formatsMarkdown {
            let formatButtons = makeFormatButtons()
            formatButtons.isHidden = true
            stack.addArrangedSubview(formatButtons)
            self.formatButtons = formatButtons
        }
        stack.addArrangedSubview(metaGroup())

        if task.parent == nil {
            let label = TaskMenuAppKit.label(
                "Subtasks",
                font: .boldSystemFont(ofSize: 11 * textScale),
                color: .secondaryLabelColor
            )
            stack.addArrangedSubview(label)
            // Close to its list: a tall title needs the height.
            stack.setCustomSpacing(6, after: label)
            stack.addArrangedSubview(subtaskSection())
        }

        // Filling, the notes take the spare height instead of a spacer.
        if !fillsAvailableSpace {
            // The spacer is empty, so a gap above it would only take height
            // the rows need.
            if let lastRow = stack.arrangedSubviews.last {
                stack.setCustomSpacing(0, after: lastRow)
            }
            stack.addArrangedSubview(detailContentSpacer())
        }
        // The hidden format buttons are not in the stack yet, and keep their
        // own width.
        stretchArrangedSubviewsIfFilling(of: stack, only: stack.arrangedSubviews.filter { $0 !== formatButtons })
        addShowMoreView(to: container)

        // Fills the editor when nothing else sets its height. In the popover
        // the pane's height wins, so a wrapped title or a strip above the
        // list never pushes the last rows out of view.
        let minimumHeight = container.heightAnchor.constraint(greaterThanOrEqualToConstant: 386)
        minimumHeight.priority = .defaultLow
        minimumHeight.isActive = true
        return container
    }

    private func configureTitleField() {
        titleField.stringValue = task.title
        titleField.placeholderString = "Title"
        titleField.font = .systemFont(ofSize: 13 * textScale, weight: .medium)
        titleField.bezelStyle = .roundedBezel
        titleField.translatesAutoresizingMaskIntoConstraints = false
        titleField.delegate = self
        // Grows with the title, so it keeps its own height over the stack's.
        titleField.setContentHuggingPriority(.required, for: .vertical)
        titleField.setContentCompressionResistancePriority(.required, for: .vertical)
        // Takes the width the circle leaves.
        titleField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    /// The task's circle and its title, as in the list.
    private func titleRow() -> NSView {
        let circle = TaskMenuActionButton { [weak self] in self?.toggleDone() }
        circle.imagePosition = .imageOnly
        circle.usesPointingHandCursor = true
        let size = circle.widthAnchor.constraint(equalToConstant: Self.circleSize * textScale)
        NSLayoutConstraint.activate([size, circle.heightAnchor.constraint(equalTo: circle.widthAnchor)])
        circleSizeConstraint = size
        doneCircle = circle
        let row = NSStackView(views: [circle, titleField])
        row.orientation = .horizontal
        // On the first line of a title that wraps.
        row.alignment = .top
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        row.setContentHuggingPriority(.required, for: .vertical)
        fixWidthUnlessFilling(row)
        renderCompletion()
        return row
    }

    private static let circleSize: CGFloat = 22
    private var circleSizeConstraint: NSLayoutConstraint?

    private var showsCompleted: Bool { tappedCompletion ?? task.isCompleted }

    private func renderCompletion() {
        guard let doneCircle else { return }
        let isDone = showsCompleted
        let label = isDone ? "Mark incomplete" : "Mark complete"
        doneCircle.image = TaskMenuAppKit.symbol(
            isDone ? "checkmark.circle.fill" : "circle", pointSize: 16 * textScale, weight: .regular,
            accessibilityDescription: label
        )
        doneCircle.contentTintColor = isDone ? .controlAccentColor : .secondaryLabelColor
        doneCircle.toolTip = label
        doneCircle.setAccessibilityLabel(label)
        circleSizeConstraint?.constant = Self.circleSize * textScale
        titleField.isCrossedOut = isDone
    }

    // MARK: - Marking the open task done

    /// Whether the editor stays although its row has left the list: ticked
    /// here, and not by its circle in the list.
    private(set) var staysWithoutRow = false

    /// The circle: saves what is typed, then ticks or unticks the task, and
    /// stays open. Unticking undoes a tick made here, with the subtasks it
    /// ticked. Internal so tests can press it.
    func toggleDone() {
        guard !isClosing else { return }
        closeCalendar()
        tappedCompletion = !showsCompleted
        staysWithoutRow = tappedCompletion == true
        tapCount += 1
        let tap = tapCount
        renderCompletion()
        saveAndStayOpen()
        Task {
            let isSaved = await savingEdits?.value ?? true
            // A later tap does what is left to do.
            guard tap == tapCount else { return }
            if isSaved, let completed = tappedCompletion { await setCompleted(completed) }
            guard tap == tapCount else { return }
            tappedCompletion = nil
            syncTaskFromAppState()
            staysWithoutRow = task.isCompleted
            renderCompletion()
        }
    }

    private func setCompleted(_ completed: Bool) async {
        let task = liveTask ?? task
        guard task.isCompleted != completed else { return }
        let subtasks = liveListTasks.filter { $0.parent == task.id }
        var changed = [task]
        if completed {
            tickedWithTask = subtasks.filter { !$0.isCompleted }.map(\.id)
        } else {
            let ticked = Set(tickedWithTask.map { appState.syncedTaskIDs[$0] ?? $0 })
            changed += subtasks.filter { $0.isCompleted && ticked.contains($0.id) }
            tickedWithTask = []
        }
        let toggles = changed.map { task in
            Task { [appState, pane, listID = liveListID] in
                await appState.toggleTask(task, in: pane, listID: listID)
            }
        }
        for toggle in toggles { await toggle.value }
    }

    /// The open task's list, also where a view no longer shows the task.
    private var liveListID: String? { openedListID.map { appState.syncedListIDs[$0] ?? $0 } }
    private var liveListTasks: [TaskItem] { liveListID.map { appState.tasks(in: $0) } ?? pane.tasks }
    /// All of the task's subtasks, those a view leaves out included.
    private var subtasks: [TaskItem] {
        let id = appState.syncedTaskIDs[task.id] ?? task.id
        return tasksSortedByGooglePosition(liveListTasks.filter { $0.parent == id })
    }
    private var liveTask: TaskItem? {
        let id = appState.syncedTaskIDs[task.id] ?? task.id
        return liveListTasks.first { $0.id == id }
    }

    /// Saves what is typed, for a tap on the circle or before closing. From
    /// here on it counts as saved, so what is typed next is told apart. If Google refuses the
    /// save, nothing is saved and the fields count as unsaved again.
    private func saveAndStayOpen(evenIfUnchanged: Bool = false) {
        guard evenIfUnchanged || hasUnsavedChanges else { return }
        let edited = editedTaskFromFields()
        let changesDeadline = changesDeadline
        let baseline = savedBaseline()
        let unsaved = (task: openedTask, notes: savedNotes, sentNotes: sentNotes, ownNotes: ownNotes, deadline: originalDeadline)
        openedTask = edited
        ownNotes.insert(edited.notes)
        savedNotes = edited.notes
        sentNotes = edited.notes
        originalDeadline = deadlineField.date
        savingEdits = Task { [earlier = savingEdits] in
            // The fields went back to unsaved with the earlier edit.
            guard await earlier?.value ?? true else { return false }
            let outcome = await appState.updateTask(
                edited, openedAs: baseline, changesDeadline: changesDeadline, in: pane, openedInListID: openedListID
            )
            guard isRefused(outcome) else { return true }
            guard !hasLeft else {
                if outcome == .deadlineRefused { await saveWithoutDeadline(edited, openedAs: baseline) }
                return true
            }
            savingEdits = nil
            (openedTask, savedNotes, sentNotes, ownNotes, originalDeadline) = (
                unsaved.task, unsaved.notes, unsaved.sentNotes, unsaved.ownNotes, unsaved.deadline
            )
            return false
        }
    }

    private func addShowMoreView(to container: NSView) {
        guard let notes = notesScrollView else { return }
        showMoreView.textScale = textScale
        showMoreView.isHidden = true
        showMoreView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(showMoreView)
        // Inside the notes' border.
        NSLayoutConstraint.activate([
            showMoreView.leadingAnchor.constraint(equalTo: notes.leadingAnchor, constant: 1),
            showMoreView.trailingAnchor.constraint(equalTo: notes.trailingAnchor, constant: -1),
            showMoreView.bottomAnchor.constraint(equalTo: notes.bottomAnchor, constant: -1)
        ])
    }

    private func notesFieldContainer() -> NSView {
        let scrollView = TaskDetailNotesScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .bezelBorder
        scrollView.drawsBackground = false

        defaultLinkTextAttributes = notesTextView.linkTextAttributes ?? [:]
        notesTextView.onKeyEquivalent = { [weak self] event in
            self?.handleNotesShortcut(event) ?? false
        }
        notesTextView.onFocusChange = { [weak self] in self?.notesFocusChanged($0) }
        notesTextView.string = task.notes ?? ""
        notesTextView.font = .systemFont(ofSize: 13 * textScale)
        notesPlaceholderLabel.font = .systemFont(ofSize: 13 * textScale)
        notesTextView.textColor = .labelColor
        notesTextView.isRichText = false
        notesTextView.allowsUndo = true
        notesTextView.delegate = self
        notesTextView.textContainerInset = NSSize(width: 6, height: 5)
        notesTextView.backgroundColor = .textBackgroundColor
        notesTextView.setAccessibilityLabel("Notes")
        TaskLinkText.applyLinks(to: notesTextView, appResolver: linkOpener.appResolver)
        if fillsAvailableSpace {
            notesTextView.isVerticallyResizable = true
            notesTextView.isHorizontallyResizable = false
            notesTextView.autoresizingMask = [.width]
            notesTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            notesTextView.textContainer?.widthTracksTextView = true
        }
        scrollView.documentView = notesTextView

        notesPlaceholderLabel.isHidden = !notesTextView.string.isEmpty
        notesTextView.addSubview(notesPlaceholderLabel)
        NSLayoutConstraint.activate([
            notesPlaceholderLabel.leadingAnchor.constraint(equalTo: notesTextView.leadingAnchor, constant: 11),
            notesPlaceholderLabel.topAnchor.constraint(equalTo: notesTextView.topAnchor, constant: 5)
        ])

        if fillsAvailableSpace {
            // Fills the editor whatever the notes (Markdown View too).
            // Keeps about eight lines before subtasks grow past five rows,
            // then takes whatever height is left. Under the window's
            // stay-put priority (500), so a preference never resizes it.
            let preferred = scrollView.heightAnchor.constraint(
                greaterThanOrEqualToConstant: TaskDetailViewMetrics.notesPreferredFillHeight
            )
            preferred.priority = NSLayoutConstraint.Priority(rawValue: 490)
            notesPreferredHeightConstraint = preferred
            let grow = scrollView.heightAnchor.constraint(equalToConstant: 10_000)
            grow.priority = NSLayoutConstraint.Priority(rawValue: 10)
            NSLayoutConstraint.activate([
                scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: TaskDetailViewMetrics.notesMinimumHeight),
                preferred,
                grow
            ])
        } else {
            // View mode grows the box to fit the formatted notes, up to
            // `notesMaxHeight`; it gives way before Delete Task does but after
            // the subtask list's preferred height (740).
            let height = scrollView.heightAnchor.constraint(equalToConstant: TaskDetailViewMetrics.notesMinHeight)
            height.priority = NSLayoutConstraint.Priority(rawValue: 745)
            NSLayoutConstraint.activate([
                scrollView.widthAnchor.constraint(equalToConstant: TaskDetailViewMetrics.contentWidth),
                scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: TaskDetailViewMetrics.notesMinHeight),
                scrollView.heightAnchor.constraint(lessThanOrEqualToConstant: TaskDetailViewMetrics.notesMaxHeight),
                height
            ])
            notesHeightConstraint = height
        }
        return scrollView
    }

    private func metaGroup() -> NSView {
        let group = TaskDetailGroupBoxView()
        group.orientation = .vertical
        group.alignment = .width
        group.spacing = 0
        group.setContentHuggingPriority(.required, for: .vertical)
        group.setContentCompressionResistancePriority(.required, for: .vertical)
        fixWidthUnlessFilling(group)

        group.addArrangedSubview(metaRow(label: "Scheduled", control: dueDateField.controls))
        group.addArrangedSubview(TaskMenuAppKit.separator())
        group.addArrangedSubview(metaRow(label: "Deadline", control: deadlineField.controls))
        group.addArrangedSubview(TaskMenuAppKit.separator())
        group.addArrangedSubview(metaRow(label: "List", control: configuredListPopup()))
        return group
    }

    private func metaRow(label: String, control: NSView) -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(TaskMenuAppKit.label(label, font: .systemFont(ofSize: 13 * textScale)))
        stack.addArrangedSubview(TaskMenuAppKit.spacer())
        stack.addArrangedSubview(control)

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        TaskMenuAppKit.pin(
            stack,
            to: container,
            insets: NSEdgeInsets(top: 3, left: 10, bottom: 3, right: 10)
        )
        container.heightAnchor.constraint(
            equalToConstant: (TaskDetailViewMetrics.metaRowHeight * textScale).rounded()
        ).isActive = true
        return container
    }

    private func detailContentSpacer() -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .vertical)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.widthAnchor.constraint(equalToConstant: TaskDetailViewMetrics.contentWidth).isActive = true
        // Short of height, the subtask list gives way, not this (it would go negative).
        spacer.heightAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        return spacer
    }

    /// The List row: every task list keyed by ID (two lists may share a
    /// title), built once at load like the rest of the meta rows. Enabled for
    /// top-level tasks when there is somewhere else to go; subtasks travel
    /// with their parent, so theirs stays disabled.
    private func configuredListPopup() -> NSPopUpButton {
        let menu = NSMenu()
        menu.autoenablesItems = false
        // The task's own list plus the lists it can move to, which are those
        // of the same Google account.
        let ownListID = appState.listID(ofTaskID: task.id, in: pane)
        let destinationIDs = Set(appState.moveDestinationLists(for: task, in: pane).map(\.id))
        let lists = appState.taskLists.filter { $0.id == ownListID || destinationIDs.contains($0.id) }
        for list in lists {
            let item = NSMenuItem(title: list.title, action: nil, keyEquivalent: "")
            item.representedObject = list.id
            menu.addItem(item)
        }
        listPopup.menu = menu
        if let index = lists.firstIndex(where: { $0.id == ownListID }) {
            listPopup.selectItem(at: index)
        }
        listPopup.controlSize = .small
        listPopup.target = self
        listPopup.action = #selector(listPopupChanged(_:))
        listPopup.setAccessibilityLabel("List")
        let isTopLevel = task.parent == nil
        listPopup.isEnabled = isTopLevel && lists.count > 1
        listPopup.toolTip = isTopLevel ? "Move to another list" : "Subtasks move with their parent task"
        return listPopup
    }

    @objc private func listPopupChanged(_ sender: NSPopUpButton) {
        guard let listID = sender.selectedItem?.representedObject as? String,
              listID != appState.listID(ofTaskID: task.id, in: pane)
        else { return }
        moveTask(toList: listID)
    }

    /// Saves pending edits the way × does, then moves the task and pops
    /// back to the list. Internal so tests can drive it without a menu.
    func moveTask(toList destinationListID: String) {
        closeCalendar()
        let edited = editedTaskFromFields()
        let baseline = savedBaseline()
        let hasUnsavedEdits = !PendingEditQueue.hasSameFields(edited, baseline)
        let addingSubtask = addSubtask()
        isClosing = true
        Task { [appState, pane, changesDeadline, baseline] in
            // The move takes the task and its subtasks as they are by then.
            await addingSubtask?.value
            guard await savingEdits?.value ?? true else {
                keepEditingAfterRefusal()
                return
            }
            if hasUnsavedEdits {
                let outcome = await appState.updateTask(
                    edited,
                    openedAs: baseline,
                    changesDeadline: changesDeadline,
                    in: pane
                )
                if isRefused(outcome) {
                    keepEditingAfterRefusal()
                    return
                }
            }
            await appState.moveTask(edited, toList: destinationListID, from: pane)
            onDismiss()
        }
    }

    private func subtaskSection() -> NSView {
        subtaskScrollView.translatesAutoresizingMaskIntoConstraints = false
        subtaskScrollView.borderType = .noBorder
        subtaskScrollView.drawsBackground = false
        subtaskScrollView.hasHorizontalScroller = false
        TaskMenuAppKit.configureTaskListScrollIndicators(subtaskScrollView)

        subtaskDocumentView.frame = NSRect(
            x: 0,
            y: 0,
            width: TaskDetailViewMetrics.contentWidth,
            height: subtaskRowHeight
        )
        subtaskListStack.orientation = .vertical
        subtaskListStack.alignment = fillsAvailableSpace ? .width : .leading
        subtaskListStack.spacing = 0
        subtaskDocumentView.addSubview(subtaskListStack)
        TaskMenuAppKit.pin(subtaskListStack, to: subtaskDocumentView)
        subtaskScrollView.documentView = subtaskDocumentView

        if fillsAvailableSpace {
            // Never under the popover's five-row box, every row when there
            // is room (after the notes' eight lines), never taller than the rows.
            // The five-row box gives way below the buttons' compression
            // resistance, down to a required two rows that scroll, so a
            // wrapped title never squashes Delete Task out of the popover.
            let box = subtaskScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: subtaskRowHeight)
            box.priority = TaskDetailViewMetrics.subtaskPreferredHeightPriority
            let floor = subtaskScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: subtaskRowHeight)
            let preferred = subtaskScrollView.heightAnchor.constraint(equalToConstant: subtaskRowHeight)
            // Below the notes' eight lines and the window's stay-put priority.
            preferred.priority = NSLayoutConstraint.Priority(rawValue: 480)
            let ceiling = subtaskScrollView.heightAnchor.constraint(lessThanOrEqualToConstant: subtaskRowHeight)
            subtaskScrollHeightConstraint = box
            subtaskScrollMinHeightConstraint = floor
            subtaskPreferredHeightConstraint = preferred
            subtaskMaximumHeightConstraint = ceiling
            NSLayoutConstraint.activate([box, floor, preferred, ceiling])
            return subtaskScrollView
        }
        // Up to five rows when there is room. The title grows to three lines
        // and the panes can lose a strip's height, so the list may shrink to
        // two rows and scroll, keeping the editor inside the popover.
        let rowHeight = subtaskRowHeight
        let heightConstraint = subtaskScrollView.heightAnchor.constraint(equalToConstant: rowHeight)
        heightConstraint.priority = TaskDetailViewMetrics.subtaskPreferredHeightPriority
        let minHeightConstraint = subtaskScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: rowHeight)
        let maxHeightConstraint = subtaskScrollView.heightAnchor.constraint(lessThanOrEqualToConstant: rowHeight)
        subtaskScrollHeightConstraint = heightConstraint
        subtaskScrollMinHeightConstraint = minHeightConstraint
        subtaskScrollMaxHeightConstraint = maxHeightConstraint
        NSLayoutConstraint.activate([
            subtaskScrollView.widthAnchor.constraint(equalToConstant: TaskDetailViewMetrics.contentWidth),
            heightConstraint,
            minHeightConstraint,
            maxHeightConstraint
        ])
        return subtaskScrollView
    }

    func renderSubtasks() {
        // The add-subtask row is kept alive across renders so an open field's
        // typing and focus survive background task mutations.
        let addRow = currentAddSubtaskRow()
        for view in subtaskListStack.arrangedSubviews where view !== addRow {
            subtaskListStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if addRow.superview == nil {
            subtaskListStack.insertArrangedSubview(addRow, at: 0)
        }

        // The add row leads the section, so existing subtasks start below it.
        var index = 1
        for child in subtasksWithCompletedLast(subtasks) {
            subtaskListStack.insertArrangedSubview(subtaskRow(for: child), at: index)
            index += 1
        }
        updateSubtaskScrollMetrics()
    }

    private func updateSubtaskScrollMetrics() {
        let rowCount = max(subtaskListStack.arrangedSubviews.count, 1)
        let documentHeight = CGFloat(rowCount) * subtaskRowHeight
        let fixedVisibleHeight = min(documentHeight, subtaskScrollMaxHeight)
        let minimumHeight = min(
            documentHeight,
            subtaskRowHeight * TaskDetailViewMetrics.minVisibleSubtaskRows
        )
        // Filling, the visible height is only known after layout.
        let visibleHeight = fillsAvailableSpace
            ? max(subtaskScrollView.contentSize.height, fixedVisibleHeight)
            : fixedVisibleHeight

        let previousOffset = subtaskScrollView.contentView.bounds.origin.y
        // The list may be laid out shorter than it wants (see `subtaskSection`).
        let shownHeight = subtaskScrollView.contentView.bounds.height
        let clampHeight = shownHeight > 0 ? min(shownHeight, visibleHeight) : visibleHeight

        // Opened notes get the room past the first rows, which scroll.
        subtaskScrollHeightConstraint?.constant = notesAreOpen ? minimumHeight : fixedVisibleHeight
        subtaskPreferredHeightConstraint?.constant = notesAreOpen ? fixedVisibleHeight : documentHeight
        subtaskMaximumHeightConstraint?.constant = notesAreOpen ? fixedVisibleHeight : documentHeight
        subtaskScrollMinHeightConstraint?.constant = minimumHeight
        subtaskScrollMaxHeightConstraint?.constant = fixedVisibleHeight
        subtaskDocumentView.frame = NSRect(
            x: 0,
            y: 0,
            width: subtaskDocumentWidth,
            height: documentHeight
        )
        // The overlay scroller hides itself (`autohidesScrollers`) whenever
        // the rows fit the height the list was actually given.
        subtaskScrollView.hasVerticalScroller = true

        let restoredOffset = TaskDetailEditing.clampedScrollOffset(
            previousOffset,
            documentHeight: documentHeight,
            visibleHeight: clampHeight
        )
        subtaskScrollView.contentView.scroll(to: NSPoint(x: 0, y: restoredOffset))
        subtaskScrollView.reflectScrolledClipView(subtaskScrollView.contentView)
    }

    /// The popover's content width, or the scroll view's width when filling.
    private var subtaskDocumentWidth: CGFloat {
        let width = subtaskScrollView.contentSize.width
        return fillsAvailableSpace && width > 0 ? width : TaskDetailViewMetrics.contentWidth
    }

    private func subtaskRow(for child: TaskItem) -> NSView {
        let row = TaskDetailSubtaskRow(
            task: child,
            fixedWidth: !fillsAvailableSpace,
            rowHeight: subtaskRowHeight,
            textScale: textScale
        ) { [weak self] in
            Task {
                guard let self else { return }
                await self.appState.toggleTask(child, in: self.pane)
            }
        } onOpen: { [weak self] in
            self?.openSubtask(child)
        }
        return row
    }

    /// Opens a subtask's own editor, as clicking it in the task list does.
    /// This editor stays alive underneath, so unsaved edits here survive the
    /// round trip.
    func openSubtask(_ child: TaskItem) {
        guard !isClosing else { return }
        closeCalendar()
        onOpenSubtask?(child)
    }

    private func currentAddSubtaskRow() -> NSView {
        if let addSubtaskRowView {
            return addSubtaskRowView
        }
        let row = makeAddSubtaskRow()
        addSubtaskRowView = row
        return row
    }

    private func makeAddSubtaskRow() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8

        if let addSubtaskField {
            stack.addArrangedSubview(addSubtaskPlusIcon(onPress: nil))
            stack.addArrangedSubview(addSubtaskField)
            addSubtaskField.onCommit = { [weak self] _ in
                self?.addSubtask()
            }
            addSubtaskField.onEscape = { [weak self] in
                guard let self else { return }
                guard hasTypedSubtask else {
                    closeAddSubtaskField()
                    return
                }
                alerts.confirmDiscard(.discardSubtask) { [weak self] in
                    self?.closeAddSubtaskField()
                }
            }
            focusAddSubtaskFieldIfNeeded()
            return paddedRow(stack)
        }

        let button = TaskMenuActionButton(title: "Add subtask") { [weak self] in
            self?.openAddSubtaskField()
        }
        button.alignment = .left
        button.contentTintColor = .tertiaryLabelColor
        button.toolTip = "Add subtask"
        stack.addArrangedSubview(addSubtaskPlusIcon { [weak self] in
            self?.openAddSubtaskField()
        })
        stack.addArrangedSubview(button)
        stack.addArrangedSubview(TaskMenuAppKit.spacer())
        return paddedRow(stack)
    }

    /// Leading icon column for the add-subtask row. It matches the 22pt toggle
    /// slot in `TaskDetailSubtaskRow` so the plus lines up with the subtask
    /// circles and the title lines up with the subtask labels. The icon is
    /// hidden from accessibility because the row's button already carries the
    /// "Add subtask" label.
    private func addSubtaskPlusIcon(onPress: (() -> Void)?) -> NSView {
        let icon = TaskMenuActionButton(
            symbolName: "plus",
            pointSize: 13,
            weight: .medium,
            accessibilityDescription: "Add subtask",
            onPress: onPress
        )
        icon.contentTintColor = .tertiaryLabelColor
        icon.setAccessibilityElement(false)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 22),
            icon.heightAnchor.constraint(equalToConstant: 22)
        ])
        return icon
    }

    func openAddSubtaskField() {
        addSubtaskField = TaskMenuTextField(placeholder: "Add subtask")
        addSubtaskField?.setAccessibilityLabel("Add subtask")
        addSubtaskFieldNeedsInitialFocus = true
        rebuildAddSubtaskRow()
    }

    private func closeAddSubtaskField() {
        addSubtaskField = nil
        addSubtaskFieldNeedsInitialFocus = false
        rebuildAddSubtaskRow()
    }

    private func rebuildAddSubtaskRow() {
        if let row = addSubtaskRowView {
            subtaskListStack.removeArrangedSubview(row)
            row.removeFromSuperview()
        }
        addSubtaskRowView = nil
        renderSubtasks()
    }

    /// Focus is requested only when the field was just opened, never from a
    /// re-render, so background task updates cannot steal first responder or
    /// restart (and select-all) an in-progress editing session.
    private func focusAddSubtaskFieldIfNeeded() {
        guard addSubtaskFieldNeedsInitialFocus, let field = addSubtaskField else { return }
        addSubtaskFieldNeedsInitialFocus = false
        DispatchQueue.main.async { [weak field] in
            guard let field, let window = field.window else { return }
            if let editor = field.currentEditor(), window.firstResponder === editor {
                return
            }
            window.makeFirstResponder(field)
        }
    }

    private func paddedRow(_ child: NSView) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(child)
        TaskMenuAppKit.pin(
            child,
            to: container,
            insets: NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8)
        )
        container.heightAnchor.constraint(equalToConstant: subtaskRowHeight).isActive = true
        fixWidthUnlessFilling(container)
        return container
    }

    private func observeAppState() {
        appStateObserver.observe { [weak self, pane] in
            _ = pane.tasks
            _ = self?.subtasks
        } onChange: { [weak self] in
            self?.syncTaskFromAppState()
            self?.renderSubtasks()
        }
    }

    private func syncTaskFromAppState() {
        guard let updated = pane.tasks.first(where: { $0.id == task.id }) ?? liveTask else { return }
        task = updated
        renderCompletion()
    }

    private func configureDateFields() {
        deadlineField.defaultDate = { [weak self] in
            TaskDetailDeadline.defaultDate(dueDate: self?.dueDateField.date)
        }
        for field in [dueDateField, deadlineField] {
            field.onToggleCalendar = { [weak self] field in
                guard let self else { return }
                if isCalendarOpen {
                    closeCalendar()
                } else {
                    openCalendar(for: field)
                }
            }
            field.onRebuild = { [weak self] in
                self?.closeCalendar()
            }
        }
    }

    /// Shows the graphical calendar inside the detail view rather than in an
    /// `NSPopover`. A nested popover would live in its own window, which both
    /// the status item's `.transient` popover and its outside-click monitors
    /// treat as a click elsewhere, closing the whole task detail mid-edit.
    func openCalendar(for field: TaskDetailDateField) {
        guard !isCalendarOpen, let date = field.date, let anchor = field.calendarButton else { return }

        calendarOverlay = TaskCalendarOverlay(
            date: date,
            anchor: anchor,
            host: view,
            horizontalInset: TaskDetailViewMetrics.horizontalInset
        ) { [weak field] date in
            field?.choose(date)
        } onClose: { [weak self] in
            self?.calendarOverlay = nil
        }
    }

    func closeCalendar() {
        calendarOverlay?.close()
    }

    /// Whether the user set, moved or cleared the deadline. An untouched one
    /// is not saved, so a change made elsewhere meanwhile survives.
    private var changesDeadline: Bool {
        TaskDetailDeadline.isChanged(from: originalDeadline, to: deadlineField.date)
    }

    /// Whether Google turned the save down, so that closing would lose it. Not
    /// for a task that is gone, or after signing out.
    private func isRefused(_ outcome: TaskSaveOutcome) -> Bool {
        switch outcome {
        case .saved: false
        case .deadlineRefused: true
        case .failed: appState.isSignedIn && liveTask != nil
        }
    }

    /// Google refused the save, and the error strip says why: nothing was
    /// saved, so the editor stays open with every edit in it.
    private func keepEditingAfterRefusal() {
        isClosing = false
        isClosingFromReturn = false
        // A move that was waiting for the save did not happen.
        if let index = listPopup.itemArray.firstIndex(where: {
            $0.representedObject as? String == appState.listID(ofTaskID: task.id, in: pane)
        }) {
            listPopup.selectItem(at: index)
        }
    }

    /// The task as × would save it: as it was opened, with the title,
    /// notes, and dates in the fields. Shared by save and move so the two
    /// cannot drift.
    private func editedTaskFromFields() -> TaskItem {
        var edited = openedTask
        edited.title = TaskDetailEditing.effectiveTitle(
            fieldText: titleField.stringValue,
            existingTitle: openedTask.title
        )
        let notes = currentNotesText.trimmingCharacters(in: .whitespacesAndNewlines)
        if notes != (openedTask.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines) {
            edited.notes = notes.isEmpty ? nil : notes
        }
        if dueDateField.date != openedTask.dueDate {
            edited = TaskDetailDueDateState(date: dueDateField.date).applying(to: edited)
        }
        if changesDeadline {
            edited.deadlineDate = deadlineField.date
        }
        return edited
    }

    /// The title stays one paragraph (#33): Return saves and closes, and the
    /// line-break commands that would put a newline in it do nothing.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === titleField else { return false }
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            // A second Return (or a held key's repeat) while the save is in
            // flight is swallowed rather than sent as a second save.
            if !isClosing {
                isClosingFromReturn = true
                saveTask()
            }
            return true
        case #selector(NSResponder.insertLineBreak(_:)),
             #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
             #selector(NSResponder.insertParagraphSeparator(_:)):
            return true
        default:
            return false
        }
    }

    /// Internal so tests can save without clicking ×. Does nothing once
    /// ×, Return, Delete or a move has started closing the editor, so a
    /// second press never sends a second, out-of-order save.
    @objc func saveTask() {
        guard !isClosing else { return }
        addSubtask()
        isClosing = true
        saveAndStayOpen(evenIfUnchanged: true)
        Task {
            while true {
                guard await savingEdits?.value ?? true else {
                    if hasLeft { onDismiss() } else { keepEditingAfterRefusal() }
                    return
                }
                // Typed while that was being saved.
                guard !hasLeft, hasUnsavedChanges || hasTypedSubtask else { break }
                guard alerts.current != TaskDetailEditing.discardAlert() else {
                    // Escape is asking about it: the answer decides.
                    isClosing = false
                    isClosingFromReturn = false
                    return
                }
                addSubtask()
                saveAndStayOpen()
            }
            onDismiss()
        }
    }

    /// The trash button: asks on the popover's question card, because a
    /// deleted task can't be brought back.
    private func askToDeleteTask() {
        guard !isClosing else { return }
        closeCalendar()
        let listID = pane.selectedListId
        let alert = TaskDetailEditing.deleteAlert(
            title: TaskDetailEditing.effectiveTitle(fieldText: titleField.stringValue, existingTitle: task.title),
            subtaskCount: subtasks.count
        )
        alerts.present(alert) { [weak self] button in
            // A refresh can move the pane to another list meanwhile, where
            // this task isn't.
            guard let self, button.role == .destructive, pane.selectedListId == listID else { return }
            deleteTask()
        }
    }

    /// Deletes without asking: Delete was pressed on the card. Internal so
    /// tests can start a delete directly.
    func deleteTask() {
        guard !isClosing else { return }
        closeCalendar()
        isClosing = true
        isDeleting = true
        Task { [appState, pane, task] in
            await appState.deleteTask(task, in: pane)
            onDismiss()
        }
    }

    @discardableResult
    private func addSubtask() -> Task<Void, Never>? {
        guard let field = addSubtaskField else { return nil }
        let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        field.stringValue = ""
        return Task { [appState, pane, task] in
            _ = await appState.addSubtask(title: title, parentId: task.id, in: pane)
        }
    }
}

/// The controls of one date row in the editor: Set, or a typed date with a
/// calendar button and Clear. The due date and the deadline each have one.
@MainActor
final class TaskDetailDateField: NSObject {
    let controls = NSStackView()
    private(set) weak var picker: NSDatePicker?
    private(set) weak var calendarButton: NSButton?
    private(set) weak var clearButton: NSButton?
    /// The day Set starts from.
    var defaultDate: () -> Date = { Date() }
    var onToggleCalendar: ((TaskDetailDateField) -> Void)?
    /// Called before the controls are replaced, which an open calendar is
    /// anchored to.
    var onRebuild: (() -> Void)?

    private var state: TaskDetailDueDateState
    private let calendarLabel: String

    /// The chosen day, including one typed but not committed yet. Nil when unset.
    var date: Date? {
        guard state.isEnabled else { return nil }
        return picker?.dateValue ?? state.selection
    }

    init(date: Date?, calendarLabel: String) {
        state = TaskDetailDueDateState(date: date)
        self.calendarLabel = calendarLabel
        super.init()
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 6
        render()
    }

    /// Writes into the existing picker instead of rebuilding the row, so the
    /// picker instance and first-responder status survive.
    func choose(_ date: Date) {
        state.selection = date
        picker?.dateValue = date
    }

    /// Rebuilt only at load and when the user sets or clears the date. Task
    /// updates must not reach these controls so the picker instance,
    /// in-progress typing, and first-responder status survive background
    /// refreshes.
    private func render() {
        onRebuild?()
        controls.arrangedSubviews.forEach { view in
            controls.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        guard state.isEnabled else {
            picker = nil
            calendarButton = nil
            clearButton = nil
            let setButton = NSButton(title: "Set", target: self, action: #selector(setDate))
            setButton.controlSize = .small
            setButton.bezelStyle = .rounded
            controls.addArrangedSubview(setButton)
            return
        }

        let picker = NSDatePicker()
        picker.datePickerElements = .yearMonthDay
        picker.datePickerStyle = .textFieldAndStepper
        picker.controlSize = .small
        picker.dateValue = state.selection
        picker.target = self
        picker.action = #selector(pickerChanged(_:))
        controls.addArrangedSubview(picker)
        self.picker = picker

        let calendarButton = NSButton(
            image: NSImage(systemSymbolName: "calendar", accessibilityDescription: calendarLabel) ?? NSImage(),
            target: self,
            action: #selector(toggleCalendar)
        )
        calendarButton.bezelStyle = .texturedRounded
        calendarButton.controlSize = .small
        calendarButton.imagePosition = .imageOnly
        calendarButton.setAccessibilityLabel(calendarLabel)
        calendarButton.toolTip = calendarLabel
        controls.addArrangedSubview(calendarButton)
        self.calendarButton = calendarButton

        let clearButton = NSButton(title: "Clear", target: self, action: #selector(clearDate))
        clearButton.isBordered = false
        clearButton.controlSize = .small
        clearButton.contentTintColor = .controlAccentColor
        controls.addArrangedSubview(clearButton)
        self.clearButton = clearButton
    }

    /// Internal so tests can press Set.
    @objc func setDate() {
        state.enable(defaultDate: defaultDate())
        render()
    }

    @objc private func clearDate() {
        state.clear()
        render()
    }

    @objc private func pickerChanged(_ sender: NSDatePicker) {
        state.selection = sender.dateValue
    }

    @objc private func toggleCalendar() {
        onToggleCalendar?(self)
    }
}

/// One subtask in the editor. The circle toggles completion; a click
/// anywhere else on the row opens the subtask's own editor (#15).
@MainActor
final class TaskDetailSubtaskRow: NSView {
    let taskID: String
    let title: String
    private let onOpen: () -> Void
    private weak var toggle: NSButton?

    private let rowHeight: CGFloat
    private let textScale: CGFloat

    init(
        task: TaskItem,
        fixedWidth: Bool = true,
        rowHeight: CGFloat = 32,
        textScale: CGFloat = 1,
        onToggle: @escaping () -> Void,
        onOpen: @escaping () -> Void
    ) {
        self.taskID = task.id
        self.title = task.title
        self.onOpen = onOpen
        self.rowHeight = rowHeight
        self.textScale = textScale
        super.init(frame: .zero)
        setup(task: task, onToggle: onToggle)
        if fixedWidth {
            widthAnchor.constraint(equalToConstant: TaskDetailViewMetrics.contentWidth).isActive = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func performOpen() {
        onOpen()
    }

    /// VoiceOver's press (VO+Space) opens the subtask, like a click. The row
    /// stays a group so VoiceOver still reaches its completion toggle.
    override func accessibilityPerformPress() -> Bool {
        performOpen()
        return true
    }

    /// Clicks on the title or the empty space land on the row itself rather
    /// than the label, so the whole row reads as one target. The toggle keeps
    /// its own clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if let toggle, hit === toggle || hit.isDescendant(of: toggle) {
            return hit
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        // Handled on mouse up so a press dragged off the row cancels.
    }

    override func mouseUp(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        guard bounds.contains(location) else { return }
        performOpen()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    private func setup(task: TaskItem, onToggle: @escaping () -> Void) {
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = "Edit subtask"
        // A group, so VoiceOver still reaches the toggle; opening the editor
        // is offered as a custom action on the row.
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(task.title)
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "Edit subtask") { [weak self] in
                self?.performOpen()
                return self != nil
            }
        ])
        heightAnchor.constraint(equalToConstant: rowHeight).isActive = true

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        addSubview(stack)
        TaskMenuAppKit.pin(
            stack,
            to: self,
            insets: NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8)
        )

        let toggle = TaskMenuActionButton(
            symbolName: task.isCompleted ? "checkmark.circle.fill" : "circle",
            pointSize: 16 * textScale,
            accessibilityDescription: task.isCompleted ? "Mark incomplete" : "Mark complete",
            onPress: onToggle
        )
        self.toggle = toggle
        toggle.contentTintColor = task.isCompleted ? .controlAccentColor : .secondaryLabelColor
        toggle.usesPointingHandCursor = true
        NSLayoutConstraint.activate([
            toggle.widthAnchor.constraint(equalToConstant: 22 * textScale),
            toggle.heightAnchor.constraint(equalToConstant: 22 * textScale)
        ])
        stack.addArrangedSubview(toggle)

        let label = TaskMenuAppKit.label(
            task.title,
            font: .systemFont(ofSize: 12.5 * textScale),
            color: task.isCompleted ? .tertiaryLabelColor : .labelColor
        )
        if task.isCompleted {
            let attributed = NSMutableAttributedString(string: task.title)
            attributed.addAttribute(
                .strikethroughStyle,
                value: NSUnderlineStyle.single.rawValue,
                range: NSRange(location: 0, length: attributed.length)
            )
            attributed.addAttribute(
                .foregroundColor,
                value: NSColor.tertiaryLabelColor,
                range: NSRange(location: 0, length: attributed.length)
            )
            label.attributedStringValue = attributed
        }
        // The row's label already names the subtask; don't read it twice.
        label.setAccessibilityElement(false)
        stack.addArrangedSubview(label)
        stack.addArrangedSubview(TaskMenuAppKit.spacer())

        let chevron = NSImageView()
        chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        chevron.contentTintColor = .tertiaryLabelColor
        chevron.setAccessibilityElement(false)
        stack.addArrangedSubview(chevron)
    }
}

@MainActor
private final class TaskDetailFlippedDocumentView: NSView {
    override var isFlipped: Bool {
        true
    }
}

/// Rounded inset background for the detail meta rows; reapplies its
/// layer colors on appearance changes so light/dark switches stay correct.
@MainActor
final class TaskDetailGroupBoxView: NSStackView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        applyBackgroundColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyBackgroundColors()
    }

    /// Layer colors are resolved CGColors; reapply them when the effective
    /// appearance changes so light/dark switches don't leave stale colors.
    private func applyBackgroundColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.cgColor
            layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.42).cgColor
        }
    }
}

enum TaskDetailEditing {
    /// The question asked before deleting a task. Google deletes its subtasks
    /// with it, so it says how many there are, completed ones included.
    static func deleteAlert(title: String, subtaskCount: Int) -> InAppAlert {
        let noUndo = "This can't be undone."
        let subtasks = switch subtaskCount {
        case 0: ""
        case 1: "Its subtask will be deleted too. "
        default: "Its \(subtaskCount) subtasks will be deleted too. "
        }
        return InAppAlert(
            icon: .warning,
            title: title.isEmpty ? "Delete this task?" : "Delete “\(title)”?",
            message: subtasks + noUndo,
            buttons: [.cancel, InAppAlert.Button(title: "Delete", role: .destructive)]
        )
    }

    static func discardAlert() -> InAppAlert {
        .discard(
            title: "Discard your changes?",
            message: "What you changed in this task since it was last saved will be lost."
        )
    }

    /// Returns the title to save: the trimmed field text, or the existing title
    /// when the field trims to empty (matching the quick-add field's no-empty rule).
    static func effectiveTitle(fieldText: String, existingTitle: String) -> String {
        let trimmed = fieldText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? existingTitle : trimmed
    }

    /// Clamps a scroll offset to the valid range for the current document,
    /// where the max offset is `documentHeight - visibleHeight` with a floor of 0.
    static func clampedScrollOffset(
        _ offset: CGFloat,
        documentHeight: CGFloat,
        visibleHeight: CGFloat
    ) -> CGFloat {
        let maxOffset = max(documentHeight - visibleHeight, 0)
        return min(max(offset, 0), maxOffset)
    }
}

/// The editor's root view. A click on empty space takes focus here, off any
/// field, so Escape still reaches the editor (its controller follows this
/// view in the responder chain) and goes back.
@MainActor
final class TaskDetailRootView: NSStackView {
    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }
}

/// How the editor shows the notes (#42).
enum TaskDetailNotesMode: Equatable, Sendable {
    case view
    case edit
}

/// Hears of the app's clicks before the views do, for as long as it exists.
@MainActor
private final class TaskDetailClickMonitor {
    private nonisolated(unsafe) var token: Any?

    init(onMouseDown: @escaping @MainActor (NSEvent) -> Void) {
        token = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated { onMouseDown(event) }
            return event
        }
    }

    deinit {
        if let token { NSEvent.removeMonitor(token) }
    }
}

/// The notes text view: formatting shortcuts reach it before the menu bar,
/// and a plain click on the formatted notes starts editing them.
@MainActor
final class MarkdownNotesTextView: NSTextView {
    var onKeyEquivalent: ((NSEvent) -> Bool)?
    var onFocusChange: ((Bool) -> Void)?
    /// Set while the notes show formatted. Gets the character clicked, or nil
    /// when editing starts without the mouse.
    var onStartEditing: ((Int?) -> Void)? {
        didSet {
            setAccessibilityHelp(onStartEditing == nil ? nil : "Press Return to edit the notes")
            setAccessibilityCustomActions(onStartEditing == nil ? nil : [
                NSAccessibilityCustomAction(name: "Edit Notes") { [weak self] in
                    self?.startEditing() ?? false
                }
            ])
        }
    }
    private var clickFollowedALink = false

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, isEditable, onKeyEquivalent?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Tab skips text that can't be edited; the formatted notes take it.
    override var canBecomeKeyView: Bool {
        super.canBecomeKeyView || (onStartEditing != nil && !isHiddenOrHasHiddenAncestor)
    }

    override func becomeFirstResponder() -> Bool {
        let didBecome = super.becomeFirstResponder()
        if didBecome { onFocusChange?(true) }
        return didBecome
    }

    override func resignFirstResponder() -> Bool {
        let didResign = super.resignFirstResponder()
        if didResign { onFocusChange?(false) }
        return didResign
    }

    /// Dragging still selects text to copy, and links and checkboxes only do
    /// their own job.
    override func mouseDown(with event: NSEvent) {
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control])
        var event = event
        if onStartEditing != nil, isPlain, event.clickCount > 1, isOnCheckbox(event) {
            event = Self.singleClick(event)
        }
        guard onStartEditing != nil, isPlain, event.clickCount == 1 else {
            super.mouseDown(with: event)
            return
        }
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        clickFollowedALink = false
        // Returns once the button is up.
        super.mouseDown(with: event)
        let end = NSApp.currentEvent.flatMap { $0.type == .leftMouseUp ? $0.locationInWindow : nil }
            ?? event.locationInWindow
        let distance = hypot(end.x - event.locationInWindow.x, end.y - event.locationInWindow.y)
        finishClick(at: index, distance: distance)
    }

    private func isOnCheckbox(_ event: NSEvent) -> Bool {
        guard let window, let storage = textStorage else { return false }
        let index = characterIndex(for: window.convertPoint(toScreen: event.locationInWindow))
        guard index < storage.length, let link = storage.attribute(.link, at: index, effectiveRange: nil) else {
            return false
        }
        return MarkdownNotesRenderer.checkboxLocation(from: link) != nil
    }

    /// A box ticked and unticked quickly gets a double-click, which would
    /// select the box. As two single clicks, both count.
    private static func singleClick(_ event: NSEvent) -> NSEvent {
        NSEvent.mouseEvent(
            with: event.type, location: event.locationInWindow, modifierFlags: event.modifierFlags,
            timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
            eventNumber: event.eventNumber, clickCount: 1, pressure: event.pressure
        ) ?? event
    }

    /// Internal so tests can click without a mouse.
    func finishClick(at index: Int, distance: CGFloat) {
        guard !clickFollowedALink, distance < 4, selectedRange().length == 0 else { return }
        onStartEditing?(index)
    }

    override func clicked(onLink link: Any, at charIndex: Int) {
        clickFollowedALink = true
        super.clicked(onLink: link, at: charIndex)
    }

    /// Return and Space start editing the formatted notes.
    override func keyDown(with event: NSEvent) {
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control])
        if isPlain, [36, 49, 76].contains(event.keyCode), startEditing() { return }
        super.keyDown(with: event)
    }

    override func accessibilityPerformPress() -> Bool {
        if startEditing() { return true }
        return super.accessibilityPerformPress()
    }

    private func startEditing() -> Bool {
        guard let onStartEditing else { return false }
        onStartEditing(nil)
        return true
    }
}

/// The notes' box. Cut notes don't scroll; Show More opens them.
final class TaskDetailNotesScrollView: NSScrollView {
    var isCut = false

    override func scrollWheel(with event: NSEvent) {
        if isCut { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}

/// Fades out the end of cut notes, over a button that opens them.
@MainActor
final class TaskDetailShowMoreView: NSView {
    let button: TaskMenuActionButton
    var textScale: CGFloat = 1 {
        didSet { button.font = .systemFont(ofSize: 12 * textScale) }
    }

    init(onShowMore: @escaping () -> Void) {
        button = TaskMenuActionButton(title: "Show More", symbolName: "chevron.down", pointSize: 10, onPress: onShowMore)
        super.init(frame: .zero)
        button.contentTintColor = .controlAccentColor
        button.font = .systemFont(ofSize: 12)
        button.usesPointingHandCursor = true
        button.setAccessibilityLabel("Show all of the notes")
        addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            button.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            button.topAnchor.constraint(equalTo: topAnchor, constant: 18)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let color = NSColor.textBackgroundColor
        NSGradient(colors: [color.withAlphaComponent(0), color, color], atLocations: [0, 0.5, 1], colorSpace: .sRGB)?
            .draw(in: bounds, angle: -90)
    }

    /// The text under the fade still gets its clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}
