import AppKit

/// What the add field holds when it adds a task.
struct TaskQuickAddDraft: Equatable {
    var title: String
    var notes: String?
    var dueDate: Date?
}

/// The field at the bottom of a list that adds a task. Once something is
/// typed it offers a due date and notes.
@MainActor
final class TaskQuickAddView: NSView, NSTextViewDelegate {
    var onCommit: ((TaskQuickAddDraft) -> Void)?
    var onEscapeWithEmptyField: (() -> Void)?
    /// Asks before something typed is dropped; unset, it is dropped at once.
    var confirmDiscard: AlertService.ConfirmDiscard = { _, discard in discard() }
    /// The view the calendar opens in: the whole list page, not this row.
    var calendarHost: (() -> NSView?)?

    private let container = NSView()
    private let field = TaskMenuTextField(placeholder: "")
    private let accountIcon = NSImageView()
    /// In a view: picks another of its lists for the next task only.
    private let targetButton = TaskMenuActionButton(
        symbolName: "list.bullet",
        pointSize: 12,
        weight: .medium,
        accessibilityDescription: "Add to another list"
    )
    /// The title, the date and the buttons.
    private let row = NSStackView()
    /// Title row, the date when there is no room beside the title, notes.
    private let column = NSStackView()
    let dateButton = TaskMenuActionButton(
        symbolName: "calendar",
        pointSize: 12,
        weight: .medium,
        accessibilityDescription: "Scheduled date"
    )
    let notesButton = TaskMenuActionButton(
        symbolName: "text.alignleft",
        pointSize: 12,
        weight: .medium,
        accessibilityDescription: "Notes"
    )
    /// The chosen date, in place of the calendar button: a click changes it,
    /// its ✕ removes it.
    private let dateChip = TaskQuickAddDateChip()
    private let notesScrollView = NSScrollView()
    let notesTextView = MarkdownNotesTextView(frame: .zero)
    /// Its own, so that emptying the notes can empty it too without touching
    /// the undo steps of the window's other fields.
    private let notesUndoManager = UndoManager()
    private(set) var dueDate: Date?
    private(set) var calendarOverlay: TaskCalendarOverlay?
    private var isNarrow = false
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

    /// The account `titleForTarget` names, whose icon goes before the field.
    var accountForTarget: ((String?) -> AccountSummary?)?

    /// For tests: the icon before the field; nil while none shows.
    var targetAccountIcon: NSImage? { accountIcon.isHidden ? nil : accountIcon.image }

    /// The field's placeholder, for tests.
    var placeholder: String { field.placeholderString ?? "" }

    /// Whether the button that picks another list shows.
    var isTargetButtonShown: Bool { !targetButton.isHidden }

    /// Refreshes the placeholder, e.g. when the selection changes.
    func refreshPlaceholder() {
        updatePlaceholder()
    }

    private var accounts: [AccountSummary] = []

    /// `accounts` groups the list menu under account headers when the lists
    /// span two or more of them.
    func render(listTitle: String, targetLists: [TaskList] = [], accounts: [AccountSummary] = []) {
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
        let account = accountForTarget?(targetListID)
        accountIcon.image = account.flatMap { AccountBadge.icon(of: $0) }
        accountIcon.isHidden = accountIcon.image == nil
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
            // Already typing here: focusing again would select the title.
            guard self.field.currentEditor() == nil else { return }
            self.focusFieldNow()
        }
    }

    private func focusFieldNow() {
        guard !isHidden else { return }
        window?.makeFirstResponder(field)
        // The cursor after what is typed, so the next key does not replace it.
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
    }

    // MARK: Date and notes

    var isShowingNotes: Bool { !notesScrollView.isHidden }

    /// Whether anything is typed or chosen for the next task.
    var isEmpty: Bool {
        field.stringValue.isEmpty && dueDate == nil && notesTextView.string.isEmpty
    }

    /// Built separately so tests can read it.
    func dateMenu(now: Date = Date()) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for choice in DueDateChoice.allCases {
            let date = choice.date(from: now)
            let item = ClosureMenuItem(title: choice.title) { [weak self] in
                self?.setDueDate(date)
                self?.focusField()
            }
            item.state = date == dueDate ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "Pick a Date…") { [weak self] in
            self?.openCalendar()
        })
        return menu
    }

    func setDueDate(_ date: Date?) {
        dueDate = date
        refreshDateTitle()
        updateDetails()
    }

    /// Also called when the day changes: "Tomorrow" is then "Today".
    func refreshDateTitle() {
        dateChip.title = dueDate.map { DateFormatting.relativeString(from: $0) } ?? ""
    }

    private func popUpDateMenu(from anchor: NSView) {
        dateMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 4), in: anchor)
    }

    func openCalendar() {
        guard calendarOverlay == nil, let host = calendarHost?() else { return }
        calendarOverlay = TaskCalendarOverlay(
            date: dueDate ?? Calendar.current.startOfDay(for: Date()),
            anchor: dueDate == nil ? dateButton : dateChip,
            host: host,
            opensAbove: true
        ) { [weak self] date in
            self?.setDueDate(Calendar.current.startOfDay(for: date))
        } onClose: { [weak self] in
            guard let self, calendarOverlay != nil else { return }
            calendarOverlay = nil
            focusField()
        }
    }

    func closeCalendar() {
        calendarOverlay?.close()
    }

    /// For when the window or panel closes. The field takes the focus before the
    /// calendar goes: after a calendar removed with the focus, reopening would
    /// leave no field to type in.
    func dismissCalendar() {
        let overlay = calendarOverlay
        calendarOverlay = nil
        if overlay != nil {
            focusFieldNow()
        }
        overlay?.close()
    }

    func toggleNotes() {
        if isShowingNotes, notesTextView.string.isEmpty {
            notesScrollView.isHidden = true
            focusField()
        } else {
            notesScrollView.isHidden = false
            window?.makeFirstResponder(notesTextView)
        }
    }

    /// Puts back a task Google did not take, unless the next one is started.
    /// `targetListID` is the list picked for it, if one was.
    func restore(_ draft: TaskQuickAddDraft, targetListID: String? = nil) {
        guard isEmpty else { return }
        field.stringValue = draft.title
        setNotes(draft.notes)
        if let targetListID, targetLists.contains(where: { $0.id == targetListID }) {
            self.targetListID = targetListID
            updatePlaceholder()
        }
        setDueDate(draft.dueDate)
    }

    /// Undo steps are tied to the text they were made in, so they go with it:
    /// ⌘Z would apply them to a text that is no longer there.
    private func setNotes(_ notes: String?) {
        notesTextView.string = notes ?? ""
        notesScrollView.isHidden = notes == nil
        notesUndoManager.removeAllActions()
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
        notesUndoManager
    }

    private func clear() {
        field.stringValue = ""
        setNotes(nil)
        setDueDate(nil)
    }

    private func updateDetails() {
        let isOffered = !isEmpty || isShowingNotes
        dateButton.isHidden = !isOffered || dueDate != nil
        notesButton.isHidden = !isOffered
        dateChip.isHidden = dueDate == nil
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let narrow = newSize.width < 300
        guard narrow != isNarrow else { return }
        isNarrow = narrow
        placeDateChip()
    }

    /// Beside the title, or on a line of its own where the title would have
    /// no room left.
    private func placeDateChip() {
        dateChip.removeFromSuperview()
        if isNarrow {
            column.insertArrangedSubview(dateChip, at: 1)
        } else if let index = row.arrangedSubviews.firstIndex(of: dateButton) {
            row.insertArrangedSubview(dateChip, at: index)
        }
    }

    private func setUpDetails() {
        for button in [dateButton, notesButton] {
            button.contentTintColor = .secondaryLabelColor
            button.refusesFirstResponder = true
            row.addArrangedSubview(button)
        }
        dateButton.onPress = { [weak self] in
            guard let self else { return }
            popUpDateMenu(from: dateButton)
        }
        dateChip.onPress = { [weak self] in
            guard let self else { return }
            popUpDateMenu(from: dateChip)
        }
        dateChip.onRemove = { [weak self] in
            self?.setDueDate(nil)
            self?.focusField()
        }
        notesButton.onPress = { [weak self] in
            self?.toggleNotes()
        }

        notesTextView.font = .systemFont(ofSize: 12)
        notesTextView.textColor = .labelColor
        notesTextView.isRichText = false
        notesTextView.allowsUndo = true
        notesTextView.drawsBackground = false
        // Under the title, which starts after the plus.
        notesTextView.textContainerInset = NSSize(width: 14, height: 2)
        notesTextView.isVerticallyResizable = true
        notesTextView.isHorizontallyResizable = false
        notesTextView.autoresizingMask = [.width]
        notesTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        notesTextView.textContainer?.widthTracksTextView = true
        notesTextView.delegate = self
        notesTextView.setAccessibilityLabel("Notes for the new task")
        // ⌘Return adds, since Return starts a new line here.
        notesTextView.onKeyEquivalent = { [weak self] event in
            guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                  event.keyCode == 36 || event.keyCode == 76
            else { return false }
            self?.commit()
            return true
        }
        notesScrollView.documentView = notesTextView
        notesScrollView.drawsBackground = false
        notesScrollView.borderType = .noBorder
        notesScrollView.hasVerticalScroller = true
        notesScrollView.autohidesScrollers = true
        notesScrollView.translatesAutoresizingMaskIntoConstraints = false
        notesScrollView.heightAnchor.constraint(equalToConstant: 50).isActive = true
        notesScrollView.isHidden = true
        column.addArrangedSubview(notesScrollView)
        notesScrollView.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        placeDateChip()
        updateDetails()
    }

    func textDidChange(_ notification: Notification) {
        updateDetails()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)),
             #selector(NSResponder.insertTab(_:)),
             #selector(NSResponder.insertBacktab(_:)):
            focusField()
            return true
        default:
            return false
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
            container.layer?.borderColor = NSColor.separatorColor.cgColor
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

        let stack = row
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 7
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 5
        column.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        container.addSubview(column)
        TaskMenuAppKit.pin(
            column,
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
        field.onChange = { [weak self] _ in
            self?.updateDetails()
        }
        field.onEscape = { [weak self] in
            self?.handleEscape()
        }
        accountIcon.isHidden = true
        // The placeholder, read out with the field, names the account.
        accountIcon.setAccessibilityElement(false)
        accountIcon.setContentHuggingPriority(.required, for: .horizontal)
        stack.addArrangedSubview(accountIcon)
        stack.addArrangedSubview(field)
        targetButton.isHidden = true
        targetButton.toolTip = "Add the next task to another list of this view"
        targetButton.onPress = { [weak self] in
            guard let self else { return }
            targetMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: targetButton.bounds.height + 4), in: targetButton)
        }
        stack.addArrangedSubview(targetButton)
        setUpDetails()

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
        let notes = notesTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = TaskQuickAddDraft(title: title, notes: notes.isEmpty ? nil : notes, dueDate: dueDate)
        clear()
        onCommit?(draft)
        focusField()
    }

    private func handleEscape() {
        if isEmpty {
            onEscapeWithEmptyField?()
        } else if dueDate == nil, (field.stringValue + notesTextView.string).allSatisfy(\.isWhitespace) {
            clear()
        } else {
            confirmDiscard(.discardNewTask) { [weak self] in self?.clear() }
        }
    }
}

/// The date chosen for the next task, with a ✕ that removes it.
@MainActor
final class TaskQuickAddDateChip: NSView {
    var onPress: (() -> Void)?
    var onRemove: (() -> Void)?

    let button = TaskMenuActionButton()
    let removeButton = TaskMenuActionButton(
        symbolName: "xmark",
        pointSize: 8,
        weight: .semibold,
        accessibilityDescription: "Remove scheduled date"
    )

    var title: String {
        get { button.title }
        set {
            button.title = newValue
            button.setAccessibilityLabel("Scheduled \(newValue)")
        }
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8

        button.font = .systemFont(ofSize: 11)
        button.toolTip = "Change the scheduled date"
        button.onPress = { [weak self] in self?.onPress?() }
        removeButton.contentTintColor = .secondaryLabelColor
        removeButton.onPress = { [weak self] in self?.onRemove?() }
        for button in [button, removeButton] {
            button.refusesFirstResponder = true
        }
        let stack = NSStackView(views: [button, removeButton])
        stack.spacing = 4
        addSubview(stack)
        TaskMenuAppKit.pin(stack, to: self, insets: NSEdgeInsets(top: 1, left: 7, bottom: 1, right: 6))
        // As wide as the date: the title takes the rest, and gives way first.
        stack.setHuggingPriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        applyBackgroundColor()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyBackgroundColor()
    }

    private func applyBackgroundColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        }
    }
}
