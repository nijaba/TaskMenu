import AppKit
import XCTest
@testable import TaskMenu

/// Panes in the menu bar popover: turned on and off in the "…" menu, with their
/// commands, and a popover that grows to fit them.
@MainActor
final class PopoverPanesTests: XCTestCase {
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

    private func makePopover(_ state: AppState, screen: NSSize? = nil) async -> TaskPopoverViewController {
        let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
        if let screen {
            popover.resizeSurroundings = { (anchorX: screen.width / 2, screen: NSRect(origin: .zero, size: screen)) }
        }
        let window = NSWindow(contentViewController: popover)
        windows.append(window)
        await settle(popover)
        return popover
    }

    private func settle(_ popover: TaskPopoverViewController) async {
        await WindowTestSupport.settle()
        popover.view.window?.setContentSize(popover.preferredContentSize)
        popover.view.window?.layoutIfNeeded()
        await WindowTestSupport.settle()
    }

    private func lists(in popover: TaskPopoverViewController) -> [TaskListAppKitViewController] {
        WindowTestSupport.listControllers(in: popover)
    }

    private func editorPane(in popover: TaskPopoverViewController) -> WindowEditorPaneViewController? {
        popover.children.lazy.compactMap { $0 as? WindowEditorPaneViewController }.first
    }

    private func menuItem(_ title: String, in list: TaskListAppKitViewController) throws -> NSMenuItem {
        try XCTUnwrap(list.windowMenuExtraItems().first { $0.title == title }, title)
    }

    private func press(_ item: NSMenuItem) throws {
        let menu = try XCTUnwrap(item.menu ?? {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menu.addItem(item)
            return menu
        }())
        menu.performActionForItem(at: menu.index(of: item))
    }

    func testThePopoverIsAsBeforeUntilPanesAreShown() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let popover = await makePopover(state)

        XCTAssertFalse(state.popoverShowsPanes)
        XCTAssertEqual(popover.preferredContentSize, NSSize(width: 320, height: 480))
        let list = try XCTUnwrap(lists(in: popover).first)
        XCTAssertEqual(list.windowMenuExtraItems().map(\.title), ["Text Size", "Show Panes"])
        XCTAssertTrue(list.showsLayoutButton)
        XCTAssertNil(editorPane(in: popover))
    }

    func testShowPanesBringsThePanesAndGrowsThePopover() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let popover = await makePopover(state)
        try press(menuItem("Show Panes", in: XCTUnwrap(lists(in: popover).first)))
        await settle(popover)

        XCTAssertNotNil(editorPane(in: popover))
        XCTAssertEqual(popover.preferredContentSize, NSSize(width: 521, height: 480))
        let list = try XCTUnwrap(lists(in: popover).first)
        XCTAssertFalse(list.showsLayoutButton)
        XCTAssertFalse(list.showsEditorBeside, "the editor pane has the task")
        XCTAssertEqual(try menuItem("Show Panes", in: list).state, .on)
        XCTAssertTrue(list.windowMenuExtraItems().contains { $0.title == "Text Size" })
        XCTAssertTrue(AppState(api: nil, userDefaults: isolated.defaults).popoverShowsPanes, "remembered")

        try press(menuItem("Show Panes", in: list))
        await settle(popover)
        XCTAssertNil(editorPane(in: popover))
        XCTAssertEqual(popover.preferredContentSize, NSSize(width: 320, height: 480))
    }

    func testMoreThanTwoListsSideBySideAndStacked() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.popoverShowsPanes = true
        let popover = await makePopover(state)
        try press(menuItem("Split Right", in: XCTUnwrap(lists(in: popover).first)))
        await settle(popover)
        XCTAssertEqual(popover.preferredContentSize.width, 762, "two lists and the editor")

        try press(menuItem("Split Down", in: XCTUnwrap(lists(in: popover).first)))
        await settle(popover)
        XCTAssertEqual(lists(in: popover).count, 3)
        XCTAssertNotNil(editorPane(in: popover))
        XCTAssertEqual(popover.preferredContentSize.width, 762)
        for list in lists(in: popover) {
            XCTAssertGreaterThanOrEqual(list.view.frame.width, 239)
            XCTAssertGreaterThanOrEqual(list.view.frame.height, 159)
        }

        let last = try XCTUnwrap(lists(in: popover).last)
        try press(menuItem("Close Pane", in: last))
        await settle(popover)
        XCTAssertEqual(lists(in: popover).count, 2)
    }

    func testASmallShareNeverSqueezesAPaneUnderItsMinimum() {
        func lengths(_ available: CGFloat) -> [CGFloat] {
            WindowPaneSplitView.lengths(of: available, shares: [0.25, 0.25, 0.5], minimums: [240, 240, 280])
        }
        XCTAssertEqual(lengths(760), [240, 240, 280])
        XCTAssertEqual(lengths(900), [240, 240, 420], "the editor gives up what the lists need")
        XCTAssertEqual(lengths(1200), [300, 300, 600], "by the shares once they fit")
        XCTAssertEqual(lengths(400), [100, 100, 200], "by the shares too when the minimums don't fit")
    }

    func testTheEditorPaneFollowsTheSelectedTask() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.windowPaneLayout = .initial(sideBySide: true)
        state.popoverShowsPanes = true
        let popover = await makePopover(state)
        let editor = try XCTUnwrap(editorPane(in: popover))

        let task = try XCTUnwrap(state.primaryPane.tasks.first { !$0.isCompleted && $0.parent == nil })
        try XCTUnwrap(lists(in: popover).first).selectTasks(withIDs: [task.id])
        await settle(popover)
        XCTAssertEqual(editor.taskID, task.id)
        XCTAssertEqual(state.activeWindowListPaneID, .primary)
    }

    func testAScreenTooSmallForThePanesHidesTheEditorFirst() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.windowPaneLayout = .initial(sideBySide: true)
        state.popoverShowsPanes = true
        let popover = await makePopover(state, screen: NSSize(width: 700, height: 700))
        XCTAssertEqual(popover.preferredContentSize.width, 700)
        XCTAssertEqual(lists(in: popover).count, 2)
        XCTAssertNil(editorPane(in: popover))

        popover.resizeSurroundings = { (anchorX: 600, screen: NSRect(x: 0, y: 0, width: 1200, height: 700)) }
        popover.fitToScreen()
        await settle(popover)
        XCTAssertEqual(lists(in: popover).count, 2)
        XCTAssertNotNil(editorPane(in: popover))
        XCTAssertTrue(try menuItem("Split Right", in: XCTUnwrap(lists(in: popover).first)).isEnabled)

        popover.resizeSurroundings = { (anchorX: 500, screen: NSRect(x: 0, y: 0, width: 1000, height: 700)) }
        XCTAssertFalse(
            try menuItem("Split Right", in: XCTUnwrap(lists(in: popover).first)).isEnabled,
            "1,003 points don't fit"
        )
    }

    func testPanesHideAsThePopoverShrinksAndComeBack() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.windowPaneLayout = .initial(sideBySide: true)
        state.popoverShowsPanes = true
        let layout = state.windowPaneLayout
        let popover = await makePopover(state)
        XCTAssertEqual(popover.preferredContentSize.width, 762)
        let first = try XCTUnwrap(lists(in: popover).first)
        let second = try XCTUnwrap(lists(in: popover).last)
        let task = try XCTUnwrap(state.primaryPane.tasks.first { !$0.isCompleted && $0.parent == nil })
        first.selectTasks(withIDs: [task.id])
        await settle(popover)

        func drag(to width: CGFloat) async {
            state.setPopoverPanesSize(CGSize(width: width, height: 480))
            popover.fitToScreen()
            await settle(popover)
        }
        await drag(to: 600)
        XCTAssertEqual(popover.preferredContentSize.width, 600, "the panes don't hold it back")
        XCTAssertNil(editorPane(in: popover))
        XCTAssertEqual(lists(in: popover).map(\.paneID), [.primary, .secondary])

        await drag(to: 320)
        XCTAssertEqual(lists(in: popover).map(\.paneID), [.primary], "the list used last stays")
        XCTAssertTrue(lists(in: popover).first === first)
        XCTAssertEqual(first.selectedTaskIDs, [task.id])
        XCTAssertEqual(state.windowPaneLayout, layout)

        await drag(to: 762)
        XCTAssertTrue(lists(in: popover).first === first)
        XCTAssertTrue(lists(in: popover).last === second, "with what is typed in its add field")
        XCTAssertEqual(editorPane(in: popover)?.taskID, task.id)
        XCTAssertEqual(state.windowPaneLayout, layout)

        // The other list is in use, with nothing selected.
        state.activateWindowListPane(.secondary)
        await drag(to: 600)
        await drag(to: 762)
        XCTAssertEqual(editorPane(in: popover)?.taskID, task.id)
    }

    func testASplitGrowsADraggedPopoverForThePanesItShows() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.windowPaneLayout = .initial(sideBySide: true)
        state.setPopoverPanesSize(CGSize(width: 320, height: 480))
        state.popoverShowsPanes = true
        let popover = await makePopover(state)
        XCTAssertEqual(lists(in: popover).count, 1)

        try press(menuItem("Split Right", in: XCTUnwrap(lists(in: popover).first)))
        await settle(popover)
        XCTAssertEqual(popover.preferredContentSize.width, 481)
        XCTAssertEqual(lists(in: popover).count, 2)
        XCTAssertEqual(state.windowPaneLayout.listLeaves.count, 3)
        XCTAssertTrue(lists(in: popover).contains { $0.paneID == state.activeWindowListPaneID }, "the new one")
    }

    func testNotesPreviewsGrowWithThePopover() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let popover = await makePopover(state)
        XCTAssertEqual(lists(in: popover).map(\.notesPreviewLineLimit), [1])

        XCTAssertEqual(
            [320, 399, 400, 559, 560].map { TaskPopoverViewController.notesPreviewLines(forPopoverListWidth: $0) },
            [1, 1, 2, 2, 3]
        )

        // Wide enough for a task beside the list, which has the whole width
        // until one is open.
        state.setPopoverSize(CGSize(width: 700, height: 480), sideBySide: false)
        await settle(popover)
        let list = try XCTUnwrap(lists(in: popover).first)
        XCTAssertTrue(list.showsEditorBeside)
        XCTAssertEqual(list.notesPreviewLineLimit, 3)
        let task = try XCTUnwrap(state.primaryPane.tasks.first { !$0.isCompleted && $0.parent == nil })
        list.selectTasks(withIDs: [task.id])
        await settle(popover)
        XCTAssertEqual(list.notesPreviewLineLimit, 1, "the task has half of it")
    }

    func testPanesKeepASizeOfTheirOwn() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.setPopoverPanesSize(CGSize(width: 900, height: 700))
        state.popoverShowsPanes = true
        let popover = await makePopover(state)
        XCTAssertEqual(popover.preferredContentSize, NSSize(width: 900, height: 700))
        XCTAssertTrue(AppState(api: nil, userDefaults: isolated.defaults).hasCustomPopoverSize)

        state.popoverShowsPanes = false
        await settle(popover)
        XCTAssertEqual(popover.preferredContentSize, NSSize(width: 320, height: 480))

        state.resetPopoverSizes()
        XCTAssertNil(state.popoverPanesSize)
        XCTAssertFalse(state.hasCustomPopoverSize)
    }
}
