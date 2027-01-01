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

/// Clicks on every day of the calendar.
@MainActor
final class TaskCalendarPickerTests: XCTestCase {
    private var window: NSWindow!
    private var chosen: [Date] = []

    override func setUp() async throws {
        window = NSWindow(
            contentRect: NSRect(x: 200, y: 200, width: 320, height: 480), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        chosen = []
        // The calendar ignores clicks while its window isn't in front.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        for _ in 0..<40 where !(NSApp.isActive && window.isKeyWindow) {
            try await Task.sleep(for: .milliseconds(50))
        }
        try XCTSkipUnless(NSApp.isActive && window.isKeyWindow, "another app is in front")
        // The first clicks in a window just opened can be lost.
        let target = ClickTarget(frame: try XCTUnwrap(window.contentView).bounds)
        window.contentView?.addSubview(target)
        for _ in 0..<50 where !target.isClicked { try await click(at: NSPoint(x: 160, y: 240)) }
        target.removeFromSuperview()
        XCTAssertTrue(target.isClicked)
    }

    override func tearDown() async throws {
        window.close()
        window = nil
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: year, month: month, day: day)))
    }

    private func open(on date: Date) throws -> TaskCalendarOverlay {
        let host = try XCTUnwrap(window.contentView)
        let anchor = NSView(frame: NSRect(x: 280, y: 20, width: 20, height: 20))
        host.addSubview(anchor)
        let overlay = TaskCalendarOverlay(date: date, anchor: anchor, host: host, opensAbove: true) { [weak self] in
            self?.chosen.append($0)
        } onClose: {}
        host.layoutSubtreeIfNeeded()
        return overlay
    }

    /// `x` and `top` are parts of the calendar's width and height.
    private func click(_ picker: NSDatePicker, x: CGFloat, top: CGFloat) async throws {
        let bounds = picker.bounds
        let y = picker.isFlipped ? bounds.height * top : bounds.height * (1 - top)
        let point = picker.convert(NSPoint(x: bounds.width * x, y: y), to: nil)
        try await click(at: point)
    }

    /// Returns once the click has been handled, however slow the Mac is.
    private func click(at point: NSPoint) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )), atStart: false)
        }
        var isHandled = false
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .applicationDefined) { event in
            isHandled = true
            return event
        }
        defer { monitor.map(NSEvent.removeMonitor) }
        NSApp.postEvent(try XCTUnwrap(NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, subtype: 0, data1: 0, data2: 0
        )), atStart: false)
        for _ in 0..<1000 where !isHandled { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(isHandled)
    }

    /// Clicks day `index` of the 42 shown.
    private func click(_ picker: NSDatePicker, index: Int) async throws {
        try await click(picker, x: (CGFloat(index % 7) + 0.5) / 7, top: 0.32 + 0.121 * CGFloat(index / 7))
    }

    /// The first of the 42 days shown for a month.
    private func firstShown(_ year: Int, _ month: Int) throws -> Date {
        let calendar = Calendar.current
        let first = try date(year, month, 1)
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        return try XCTUnwrap(calendar.date(byAdding: .day, value: -lead, to: first))
    }

    func testEveryDayShownIsTheDayChosen() async throws {
        // Also four weeks from a Sunday, and a month that starts late.
        for (year, month, day) in [(2026, 12, 31), (2026, 2, 10), (2026, 8, 1)] {
            let firstShown = try firstShown(year, month)
            for index in 0..<42 {
                chosen = []
                let overlay = try open(on: date(year, month, day))
                try await click(overlay.picker, index: index)
                let expected = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: index, to: firstShown))
                XCTAssertEqual(chosen.map(Calendar.current.startOfDay(for:)), [expected], "\(month), day \(index)")
                overlay.close()
            }
        }
    }

    /// Which month is shown is not known then, so a grey day only turns to
    /// its month, as macOS does it. It never chooses another day.
    func testAfterTurningThePage() async throws {
        let calendar = Calendar.current
        for (selected, arrow, year, month) in [
            (try date(2026, 12, 31), 0.93, 2027, 1), (try date(2027, 1, 29), 0.72, 2026, 12)
        ] {
            let firstShown = try firstShown(year, month)
            for index in 0..<42 {
                chosen = []
                let overlay = try open(on: selected)
                try await click(overlay.picker, x: arrow, top: 0.075)
                XCTAssertEqual(chosen, [], "turning the page chooses nothing")
                try await click(overlay.picker, index: index)
                let day = try XCTUnwrap(calendar.date(byAdding: .day, value: index, to: firstShown))
                let isGrey = calendar.component(.month, from: day) != month
                XCTAssertEqual(chosen.map(calendar.startOfDay(for:)), isGrey ? [] : [day], "\(month), day \(index)")
                XCTAssertEqual(overlay.picker.window == nil, !isGrey)
                overlay.close()
            }
        }
    }
}

private final class ClickTarget: NSView {
    private(set) var isClicked = false

    override func mouseDown(with event: NSEvent) {
        isClicked = true
    }
}
