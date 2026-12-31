import AppKit
import XCTest
@testable import TaskMenu

/// Notes and a due date in the add field.
@MainActor
final class TaskQuickAddDetailsTests: XCTestCase {
    private var isolated: IsolatedDefaults!
    private var window: NSWindow?

    override func setUp() async throws {
        isolated = IsolatedDefaults()
    }

    override func tearDown() async throws {
        window?.orderOut(nil)
        window = nil
        isolated.tearDown()
        isolated = nil
    }

    private func hosted(_ view: NSView, width: CGFloat = 360) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 300),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 300))
        window.contentView = host
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        window.layoutIfNeeded()
        self.window = window
        return window
    }

    private func titleField(in view: NSView) throws -> TaskMenuTextField {
        try XCTUnwrap(WindowTestSupport.descendants(of: TaskMenuTextField.self, in: view)
            .first { $0.accessibilityLabel() == "Add a task" })
    }

    private func type(_ text: String, in view: NSView) throws {
        let field = try titleField(in: view)
        field.stringValue = text
        field.onChange?(text)
    }

    private func pressReturn(in view: NSView) throws {
        let field = try titleField(in: view)
        field.sendAction(field.action, to: field.target)
    }

    func testTheButtonsAppearOnceSomethingIsTyped() throws {
        let quickAdd = TaskQuickAddView()
        _ = hosted(quickAdd)
        XCTAssertTrue(quickAdd.dateButton.isHidden)
        XCTAssertTrue(quickAdd.notesButton.isHidden)

        try type("Pick up the parcel", in: quickAdd)
        XCTAssertFalse(quickAdd.dateButton.isHidden)
        XCTAssertFalse(quickAdd.notesButton.isHidden)

        try type("", in: quickAdd)
        XCTAssertTrue(quickAdd.dateButton.isHidden)
    }

    func testReturnAddsTheTitleAloneAsBefore() throws {
        let quickAdd = TaskQuickAddView()
        _ = hosted(quickAdd)
        var added: [TaskQuickAddDraft] = []
        quickAdd.onCommit = { added.append($0) }
        try type("  Buy stamps ", in: quickAdd)
        try pressReturn(in: quickAdd)
        XCTAssertEqual(added, [TaskQuickAddDraft(title: "Buy stamps")])
    }

    func testTheMenuSetsADateAndTheTaskCarriesIt() throws {
        let quickAdd = TaskQuickAddView()
        _ = hosted(quickAdd)
        var added: [TaskQuickAddDraft] = []
        quickAdd.onCommit = { added.append($0) }
        try type("Pick up the parcel", in: quickAdd)

        let now = Date()
        let menu = quickAdd.dateMenu(now: now)
        XCTAssertEqual(menu.items.map(\.title), ["Today", "Tomorrow", "Next Week", "", "Pick a Date…"])
        menu.performActionForItem(at: 1)
        XCTAssertEqual(quickAdd.dueDate, DueDateChoice.tomorrow.date(from: now))
        XCTAssertEqual(quickAdd.dateMenu(now: now).items.map(\.state), [.off, .on, .off, .off, .off])
        XCTAssertTrue(quickAdd.dateButton.isHidden, "the date takes its place")

        quickAdd.notesTextView.string = "Bring an ID\n"
        try pressReturn(in: quickAdd)
        XCTAssertEqual(added, [TaskQuickAddDraft(
            title: "Pick up the parcel", notes: "Bring an ID", dueDate: DueDateChoice.tomorrow.date(from: now)
        )])
        XCTAssertTrue(quickAdd.isEmpty, "the next task starts without them")
        XCTAssertFalse(quickAdd.isShowingNotes)
    }

    func testTheDateCanBeRemoved() throws {
        let quickAdd = TaskQuickAddView()
        _ = hosted(quickAdd)
        try type("Buy stamps", in: quickAdd)
        quickAdd.setDueDate(Date())
        let chip = try XCTUnwrap(WindowTestSupport.descendants(of: TaskQuickAddDateChip.self, in: quickAdd).first)
        XCTAssertEqual(chip.title, "Today")
        chip.removeButton.performClick(nil)
        XCTAssertNil(quickAdd.dueDate)
        XCTAssertTrue(chip.isHidden)
        XCTAssertFalse(quickAdd.dateButton.isHidden)
    }

    /// Going from the title to the notes must not add the task.
    func testOpeningNotesDoesNotAddTheTask() throws {
        let quickAdd = TaskQuickAddView()
        let window = hosted(quickAdd)
        quickAdd.onCommit = { _ in XCTFail("added too early") }
        window.makeFirstResponder(try titleField(in: quickAdd))
        try type("Pick up the parcel", in: quickAdd)
        quickAdd.toggleNotes()
        XCTAssertTrue(quickAdd.isShowingNotes)
        XCTAssertTrue(window.firstResponder === quickAdd.notesTextView)
    }

    func testCommandReturnInTheNotesAddsTheTask() throws {
        let quickAdd = TaskQuickAddView()
        let window = hosted(quickAdd)
        var added: [TaskQuickAddDraft] = []
        quickAdd.onCommit = { added.append($0) }
        try type("Pick up the parcel", in: quickAdd)
        quickAdd.toggleNotes()
        quickAdd.notesTextView.string = "One\nTwo"
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        XCTAssertTrue(quickAdd.notesTextView.performKeyEquivalent(with: event))
        XCTAssertEqual(added, [TaskQuickAddDraft(title: "Pick up the parcel", notes: "One\nTwo")])
    }

    func testEscapeClearsEverythingBeforeItCloses() throws {
        let quickAdd = TaskQuickAddView()
        _ = hosted(quickAdd)
        var closes = 0
        quickAdd.onEscapeWithEmptyField = { closes += 1 }
        quickAdd.setDueDate(Date())
        let field = try titleField(in: quickAdd)
        field.onEscape?()
        XCTAssertNil(quickAdd.dueDate)
        XCTAssertEqual(closes, 0)
        field.onEscape?()
        XCTAssertEqual(closes, 1)
    }

    func testTheCalendarSetsADate() throws {
        let quickAdd = TaskQuickAddView()
        let window = hosted(quickAdd)
        quickAdd.calendarHost = { window.contentView }
        try type("Pay rent", in: quickAdd)
        quickAdd.openCalendar()
        window.layoutIfNeeded()
        let picker = try XCTUnwrap(quickAdd.calendarOverlay?.picker)
        let host = try XCTUnwrap(window.contentView)
        XCTAssertTrue(host.bounds.contains(picker.convert(picker.bounds, to: host)), "fits the page")

        let day = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 40, to: Calendar.current.startOfDay(for: Date())))
        picker.dateValue = day
        picker.sendAction(picker.action, to: picker.target)
        XCTAssertEqual(quickAdd.dueDate, day)
        XCTAssertNil(quickAdd.calendarOverlay)
    }

    func testInANarrowPaneTheDateLeavesTheTitleItsRoom() throws {
        for width in [CGFloat(240), 360] {
            let quickAdd = TaskQuickAddView()
            let window = hosted(quickAdd, width: width)
            try type("Pick up the parcel", in: quickAdd)
            quickAdd.setDueDate(Date().addingTimeInterval(86400))
            window.layoutIfNeeded()
            XCTAssertGreaterThan(try titleField(in: quickAdd).frame.width, 130, "\(width)")
            XCTAssertEqual(quickAdd.frame.width, width)
            let chip = try XCTUnwrap(WindowTestSupport.descendants(of: TaskQuickAddDateChip.self, in: quickAdd).first)
            XCTAssertLessThan(chip.frame.width, 110, "no wider than its date")
        }
    }

    func testAFailedAddPutsTheTaskBack() throws {
        let quickAdd = TaskQuickAddView()
        _ = hosted(quickAdd)
        let draft = TaskQuickAddDraft(title: "Pay rent", notes: "By bank", dueDate: Calendar.current.startOfDay(for: Date()))
        quickAdd.restore(draft)
        XCTAssertTrue(quickAdd.isShowingNotes)
        var added: [TaskQuickAddDraft] = []
        quickAdd.onCommit = { added.append($0) }
        try pressReturn(in: quickAdd)
        XCTAssertEqual(added, [draft])

        try type("Something new", in: quickAdd)
        quickAdd.restore(draft)
        XCTAssertEqual(try titleField(in: quickAdd).stringValue, "Something new")
    }

    func testUndoDoesNotReachIntoTheNotesOfAnAddedTask() throws {
        let quickAdd = TaskQuickAddView()
        let window = hosted(quickAdd)
        try type("Pick up the parcel", in: quickAdd)
        quickAdd.toggleNotes()
        let notes = quickAdd.notesTextView
        XCTAssertTrue(window.firstResponder === notes)
        notes.insertText("Bring an ID", replacementRange: notes.selectedRange())
        let undo = try XCTUnwrap(notes.undoManager)
        XCTAssertTrue(undo.canUndo, "while typing, undo works")

        try pressReturn(in: quickAdd)

        XCTAssertFalse(undo.canUndo)
        XCTAssertFalse(window.undoManager === undo, "other fields keep their own steps")
        quickAdd.toggleNotes()
        notes.insertText("By bank", replacementRange: notes.selectedRange())
        XCTAssertTrue(undo.canUndo, "and works again for the next task")
        undo.undo()
        XCTAssertEqual(notes.string, "")
    }

    func testTheTaskReachesTheListWithItsNotesAndDate() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = TaskListAppKitViewController(appState: state, pane: state.primaryPane, onOpenSettings: {}, onRequestClose: {})
        list.loadViewIfNeeded()
        await WindowTestSupport.settle()
        let quickAdd = try XCTUnwrap(WindowTestSupport.descendants(of: TaskQuickAddView.self, in: list.view).first)
        try type("Pick up the parcel", in: quickAdd)
        quickAdd.setDueDate(DueDateChoice.tomorrow.date())
        quickAdd.notesTextView.string = "Bring an ID"
        try pressReturn(in: quickAdd)
        for _ in 0..<100 where !state.primaryPane.tasks.contains(where: { $0.title == "Pick up the parcel" }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let task = try XCTUnwrap(state.primaryPane.tasks.first { $0.title == "Pick up the parcel" })
        XCTAssertEqual(task.notes, "Bring an ID")
        XCTAssertEqual(task.dueDate(in: .current), DueDateChoice.tomorrow.date())
    }

    /// The draft waits while the popover is closed, also overnight.
    func testTheChosenDayKeepsUpWithTheCalendar() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = TaskListAppKitViewController(appState: state, pane: state.primaryPane, onOpenSettings: {}, onRequestClose: {})
        list.loadViewIfNeeded()
        await WindowTestSupport.settle()
        let quickAdd = try XCTUnwrap(WindowTestSupport.descendants(of: TaskQuickAddView.self, in: list.view).first)
        try type("Pay rent", in: quickAdd)
        quickAdd.setDueDate(DueDateChoice.today.date())
        let chip = try XCTUnwrap(WindowTestSupport.descendants(of: TaskQuickAddDateChip.self, in: quickAdd).first)
        chip.title = "Tomorrow"

        NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
        for _ in 0..<100 where chip.title != "Today" {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(chip.title, "Today")
        withExtendedLifetime(list) {}
    }

    func testClosingThePopoverClosesTheCalendar() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = TaskListAppKitViewController(appState: state, pane: state.primaryPane, onOpenSettings: {}, onRequestClose: {})
        let window = hosted(list.view)
        await WindowTestSupport.settle()
        let quickAdd = try XCTUnwrap(WindowTestSupport.descendants(of: TaskQuickAddView.self, in: list.view).first)
        try type("Pay rent", in: quickAdd)
        quickAdd.openCalendar()
        XCTAssertNotNil(quickAdd.calendarOverlay)

        list.viewDidDisappear()

        XCTAssertNil(quickAdd.calendarOverlay)
        let editor = try XCTUnwrap(titleField(in: quickAdd).currentEditor(), "reopening types in the field")
        XCTAssertEqual(editor.string, "Pay rent")
        XCTAssertEqual(editor.selectedRange, NSRange(location: 8, length: 0), "the next key replaces nothing")
        withExtendedLifetime(window) {}
    }

    // MARK: Counts in the list picker

    func testThePickerCountsOpenTasksAsItOpens() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = TaskListAppKitViewController(appState: state, pane: state.primaryPane, onOpenSettings: {}, onRequestClose: {})
        list.loadViewIfNeeded()
        await WindowTestSupport.settle()
        let header = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListHeaderView.self, in: list.view).first)
        let popup = try XCTUnwrap(WindowTestSupport.descendants(of: NSPopUpButton.self, in: header)
            .first { $0.accessibilityLabel() == "Task list" })
        let menu = try XCTUnwrap(popup.menu)
        XCTAssertTrue(menu.delegate === header)
        header.menuNeedsUpdate(menu)
        let shown = try XCTUnwrap(state.primaryPane.selectedListId)
        let open = try XCTUnwrap(state.openTaskCount(ofListID: shown))
        XCTAssertGreaterThan(open, 0)
        XCTAssertEqual(open, state.primaryPane.tasks.filter { !$0.isCompleted }.count)
        for item in menu.items {
            let expected = (item.representedObject as? String).flatMap { state.openTaskCount(ofListID: $0) } ?? 0
            XCTAssertEqual(item.badge?.itemCount ?? 0, expected, item.title)
        }

        header.openTaskCountOfList = { _ in 0 }
        header.menuNeedsUpdate(menu)
        XCTAssertTrue(menu.items.allSatisfy { $0.badge == nil }, "nothing open shows no number")
    }
}

/// A new task Google refuses while another list is on screen.
@MainActor
final class TaskQuickAddRefusalTests: OfflineEditTestCase {
    func testARefusedTaskWaitsForItsOwnList() async throws {
        let state = makeState()
        await state.loadTaskLists()
        let list = TaskListAppKitViewController(appState: state, pane: state.primaryPane, onOpenSettings: {}, onRequestClose: {})
        list.loadViewIfNeeded()
        await WindowTestSupport.settle()
        let quickAdd = try XCTUnwrap(WindowTestSupport.descendants(of: TaskQuickAddView.self, in: list.view).first)
        let field = try XCTUnwrap(WindowTestSupport.descendants(of: TaskMenuTextField.self, in: quickAdd)
            .first { $0.accessibilityLabel() == "Add a task" })
        let tomorrow = DueDateChoice.tomorrow.date()
        await api.failWrite(startingWith: "create list1", with: APIError.serverError(400, "Refused"))
        await api.pause(beforeWrite: 1)
        field.stringValue = "Pay rent"
        field.onChange?("Pay rent")
        quickAdd.setDueDate(tomorrow)

        field.sendAction(field.action, to: field.target)
        await waitUntil { [api] in await api!.isPaused }
        list.showList("list2")
        await WindowTestSupport.settle()
        await api.resume()
        await waitUntil { await MainActor.run { state.errorMessage != nil } }
        await WindowTestSupport.settle()
        XCTAssertTrue(quickAdd.isEmpty, "Return would add it to the other list")

        list.showList("list1")
        await waitUntil { await MainActor.run { !quickAdd.isEmpty } }
        XCTAssertEqual(field.stringValue, "Pay rent")
        XCTAssertEqual(quickAdd.dueDate, tomorrow)
    }
}
