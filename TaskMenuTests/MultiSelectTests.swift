import AppKit
import XCTest
@testable import TaskMenu

/// Multi-select in the window and the popover: ⌘-/⇧-click and ⌘A select several
/// tasks; with two or more, an action bar (the "…" and right-click menus in
/// tiny) offers Mark Done, Mark Not Done, Move to and Delete (confirmed).
/// Space, Delete, Return and Escape act on the selection. In the popover,
/// Escape with one task selected is left to close it.
@MainActor
final class MultiSelectTests: XCTestCase {
    private var isolated: IsolatedDefaults!
    private var windows: [NSWindow] = []

    override func setUp() async throws {
        isolated = IsolatedDefaults()
    }

    override func tearDown() async throws {
        windows.forEach { $0.orderOut(nil) }
        windows = []
        isolated.tearDown()
        isolated = nil
    }

    private func makeList(
        state: AppState,
        inWindow: Bool = true,
        size: NSSize = NSSize(width: 320, height: 480),
        configure: (TaskListAppKitViewController) -> Void = { _ in }
    ) async -> TaskListAppKitViewController {
        let list = TaskListAppKitViewController(
            appState: state,
            pane: state.primaryPane,
            onOpenSettings: {},
            onRequestClose: {}
        )
        list.isInResizableWindow = inWindow
        configure(list)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = list
        window.setContentSize(size)
        windows.append(window)
        list.loadViewIfNeeded()
        window.layoutIfNeeded()
        await WindowTestSupport.settle()
        return list
    }

    private func outline(in list: TaskListAppKitViewController) throws -> NSOutlineView {
        try XCTUnwrap(WindowTestSupport.descendants(of: NSOutlineView.self, in: list.view).first)
    }

    private func isShown(_ view: NSView?) -> Bool {
        guard let view else { return false }
        return !view.isHiddenOrHasHiddenAncestor
    }

    private func key(_ keyCode: UInt16, _ characters: String) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
    }

    private func task(_ id: String, in state: AppState) -> TaskItem? {
        state.primaryPane.tasks.first { $0.id == id }
    }

    // MARK: - Rules

    func testKeyboardCommands() {
        XCTAssertEqual(TaskListKeyboardCommands.command(forKeyCode: 36), .open)
        XCTAssertEqual(TaskListKeyboardCommands.command(forKeyCode: 76), .open)
        XCTAssertEqual(TaskListKeyboardCommands.command(forKeyCode: 49), .toggleCompletion)
        XCTAssertEqual(TaskListKeyboardCommands.command(forKeyCode: 51), .delete)
        XCTAssertEqual(TaskListKeyboardCommands.command(forKeyCode: 117), .delete)
        XCTAssertEqual(TaskListKeyboardCommands.command(forKeyCode: 53), .clearSelection)
        XCTAssertNil(TaskListKeyboardCommands.command(forKeyCode: 125))
        XCTAssertNil(TaskListKeyboardCommands.command(forKeyCode: 126))
    }

    func testOnlyAPlainClickOnOneTaskOpensIt() {
        XCTAssertTrue(TaskSelectionRules.opensOnClick(modifiers: [], selectedCount: 1))
        XCTAssertFalse(TaskSelectionRules.opensOnClick(modifiers: [.command], selectedCount: 1))
        XCTAssertFalse(TaskSelectionRules.opensOnClick(modifiers: [.shift], selectedCount: 2))
        XCTAssertFalse(TaskSelectionRules.opensOnClick(modifiers: [], selectedCount: 2))
    }

    func testToggleMarksDoneUnlessEverythingIsDone() {
        func item(_ id: String, done: Bool) -> TaskItem {
            TaskItem(id: id, title: id, notes: nil, status: done ? .completed : .needsAction, due: nil, selfLink: nil, parent: nil, position: nil, updated: nil)
        }
        XCTAssertTrue(TaskSelectionRules.completionTarget(for: [item("a", done: false), item("b", done: true)]))
        XCTAssertFalse(TaskSelectionRules.completionTarget(for: [item("a", done: true), item("b", done: true)]))
    }

    // MARK: - Selecting

    func testTheWindowAndThePopoverAllowSeveral() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let windowList = await makeList(state: state)
        XCTAssertTrue(try outline(in: windowList).allowsMultipleSelection)
        let popoverList = await makeList(state: state, inWindow: false)
        XCTAssertTrue(try outline(in: popoverList).allowsMultipleSelection)
    }

    func testSelectionIsReadInRowOrderAndSurvivesARefresh() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state)
        list.selectTasks(withIDs: ["today-walk", "today-standup"])
        XCTAssertEqual(list.selectedTaskIDs, ["today-standup", "today-walk"])
        await state.refreshTasks(in: state.primaryPane)
        await WindowTestSupport.settle()
        XCTAssertEqual(list.selectedTaskIDs, ["today-standup", "today-walk"])
    }

    func testSelectAllSelectsEveryTask() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state)
        try outline(in: list).selectAll(nil)
        XCTAssertGreaterThanOrEqual(list.selectedTaskIDs.count, 4)
    }

    func testInitialSelectionSelectsTheFirstOpenTasks() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state) { $0.initialSelectionCount = 2 }
        XCTAssertEqual(list.selectedTaskIDs, ["today-standup", "today-review"])
    }

    // MARK: - Action bar

    func testTheActionBarAppearsFromTwoSelectedTasks() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state)
        list.selectTasks(withIDs: ["today-standup"])
        await WindowTestSupport.settle()
        XCTAssertFalse(isShown(WindowTestSupport.view(identifier: "selectionActionBar", in: list.view)))

        list.selectTasks(withIDs: ["today-standup", "today-walk"])
        await WindowTestSupport.settle()
        let bar = try XCTUnwrap(WindowTestSupport.view(identifier: "selectionActionBar", in: list.view))
        XCTAssertTrue(isShown(bar))
        let count = WindowTestSupport.descendants(of: NSTextField.self, in: bar).map(\.stringValue)
        XCTAssertTrue(count.contains("2 selected"), "\(count)")
        for label in ["Mark selected done", "Mark selected not done", "Move selected to", "Delete selected"] {
            XCTAssertNotNil(WindowTestSupport.button(labeled: label, in: bar), label)
        }
    }

    func testMarkDoneAndNotDoneFromTheBar() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state)
        list.selectTasks(withIDs: ["today-standup", "today-walk"])
        await WindowTestSupport.settle()
        try XCTUnwrap(WindowTestSupport.button(labeled: "Mark selected done", in: list.view)).performClick(nil)
        await WindowTestSupport.settle()
        XCTAssertEqual(task("today-standup", in: state)?.isCompleted, true)
        XCTAssertEqual(task("today-walk", in: state)?.isCompleted, true)

        list.selectTasks(withIDs: ["today-standup", "today-walk"])
        await WindowTestSupport.settle()
        try XCTUnwrap(WindowTestSupport.button(labeled: "Mark selected not done", in: list.view)).performClick(nil)
        await WindowTestSupport.settle()
        XCTAssertEqual(task("today-standup", in: state)?.isCompleted, false)
        XCTAssertEqual(task("today-walk", in: state)?.isCompleted, false)
    }

    func testDeleteFromTheBarAsksOnceWithTheCount() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        var asked: [Int] = []
        var answer = false
        let list = await makeList(state: state) { list in
            list.confirmDeletion = { tasks, completion in
                asked.append(tasks.count)
                completion(answer)
            }
        }
        list.selectTasks(withIDs: ["today-standup", "today-walk"])
        await WindowTestSupport.settle()
        let delete = try XCTUnwrap(WindowTestSupport.button(labeled: "Delete selected", in: list.view))
        delete.performClick(nil)
        await WindowTestSupport.settle()
        XCTAssertEqual(asked, [2])
        XCTAssertNotNil(task("today-standup", in: state))

        answer = true
        delete.performClick(nil)
        await WindowTestSupport.settle()
        XCTAssertEqual(asked, [2, 2])
        XCTAssertNil(task("today-standup", in: state))
        XCTAssertNil(task("today-walk", in: state))
        XCTAssertEqual(list.selectedTaskIDs, [])
    }

    func testMoveFromTheBarOffersTheOtherLists() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state)
        list.selectTasks(withIDs: ["today-standup", "today-walk"])
        await WindowTestSupport.settle()
        let items = list.selectionMenuItems()
        let move = try XCTUnwrap(items.first { $0.title == "Move 2 to" }?.submenu)
        XCTAssertEqual(move.items.map(\.title), ["Work", "Personal"])
        move.performActionForItem(at: 0)
        await WindowTestSupport.settle()
        XCTAssertNil(task("today-standup", in: state))
        XCTAssertNil(task("today-walk", in: state))
    }

    // MARK: - Tiny and menus

    func testTinyOffersTheBulkItemsInMoreActionsInsteadOfTheBar() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state, size: NSSize(width: 200, height: 300)) { $0.isTiny = true }
        list.selectTasks(withIDs: ["today-standup", "today-walk"])
        await WindowTestSupport.settle()
        XCTAssertFalse(isShown(WindowTestSupport.view(identifier: "selectionActionBar", in: list.view)))

        let header = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListHeaderView.self, in: list.view).first)
        let titles = header.overflowMenu().items.prefix(4).map(\.title)
        XCTAssertEqual(titles, ["Mark 2 Done", "Mark 2 Not Done", "Move 2 to", "Delete 2…"])
    }

    func testRightClickOnASelectedRowActsOnTheSelection() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state)
        list.selectTasks(withIDs: ["today-standup", "today-walk"])
        await WindowTestSupport.settle()
        let content = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListContentView.self, in: list.view).first)
        let outline = try outline(in: list)
        let selectedRow = try XCTUnwrap(outline.selectedRowIndexes.first)
        let menu = try XCTUnwrap(content.contextMenu(forRow: selectedRow))
        XCTAssertEqual(menu.items.filter { !$0.isSeparatorItem }.map(\.title), ["Mark 2 Done", "Mark 2 Not Done", "Move 2 to", "Delete 2…"])
    }

    // MARK: - Keyboard

    func testSpaceTogglesTheSelection() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state)
        list.selectTasks(withIDs: ["today-standup", "today-walk"])
        try outline(in: list).keyDown(with: key(49, " "))
        await WindowTestSupport.settle()
        XCTAssertEqual(task("today-standup", in: state)?.isCompleted, true)
        XCTAssertEqual(task("today-walk", in: state)?.isCompleted, true)
    }

    func testDeleteKeyAsksFirst() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        var asked: [Int] = []
        let list = await makeList(state: state) { list in
            list.confirmDeletion = { tasks, completion in
                asked.append(tasks.count)
                completion(true)
            }
        }
        list.selectTasks(withIDs: ["today-walk"])
        try outline(in: list).keyDown(with: key(51, "\u{7f}"))
        await WindowTestSupport.settle()
        XCTAssertEqual(asked, [1])
        XCTAssertNil(task("today-walk", in: state))
    }

    func testEscapeClearsTheSelection() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state)
        list.selectTasks(withIDs: ["today-standup", "today-walk"])
        try outline(in: list).keyDown(with: key(53, "\u{1b}"))
        XCTAssertEqual(list.selectedTaskIDs, [])
    }

    func testEscapeInThePopoverClearsSeveralButNotOne() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state, inWindow: false)
        list.selectTasks(withIDs: ["today-standup"])
        try outline(in: list).keyDown(with: key(53, "\u{1b}"))
        XCTAssertEqual(list.selectedTaskIDs, ["today-standup"])

        list.selectTasks(withIDs: ["today-standup", "today-walk"])
        try outline(in: list).keyDown(with: key(53, "\u{1b}"))
        XCTAssertEqual(list.selectedTaskIDs, [])
    }

    func testReturnWithSeveralSelectedOpensNothing() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state)
        list.selectTasks(withIDs: ["today-standup", "today-walk"])
        try outline(in: list).keyDown(with: key(36, "\r"))
        await WindowTestSupport.settle()
        XCTAssertEqual(list.selectedTaskIDs, ["today-standup", "today-walk"])
        XCTAssertTrue(WindowTestSupport.descendants(of: NSView.self, in: list.view).allSatisfy {
            !($0.nextResponder is TaskDetailAppKitViewController)
        })
    }
}
