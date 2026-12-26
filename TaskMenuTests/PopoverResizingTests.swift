import AppKit
import XCTest
@testable import TaskMenu

/// Dragging the popover's edges: the size under the pointer, what is
/// remembered, and that the panes and the editor follow.
@MainActor
final class PopoverResizingTests: XCTestCase {
    private let screen = CGRect(x: 8, y: 8, width: 1424, height: 850)
    private let minimum = CGSize(width: 320, height: 480)

    /// A 320 x 480 popover under an icon at `anchorX`, its content's top at 858.
    private func start(anchorX: CGFloat, minX: CGFloat? = nil, width: CGFloat = 320) -> PopoverResizing.Start {
        PopoverResizing.Start(
            frame: CGRect(x: minX ?? anchorX - width / 2, y: 378, width: width, height: 480),
            pointer: CGPoint(x: 500, y: 378),
            anchorX: anchorX,
            screen: screen
        )
    }

    private func size(_ edge: PopoverResizing.Edge, _ start: PopoverResizing.Start, dx: CGFloat = 0, dy: CGFloat = 0) -> CGSize {
        let pointer = CGPoint(x: start.pointer.x + dx, y: start.pointer.y + dy)
        return PopoverResizing.size(dragging: edge, from: start, to: pointer, minimum: minimum)
    }

    func testASideMovesTheOtherOneTooUnderTheIcon() {
        let start = start(anchorX: 700)
        XCTAssertEqual(size(.right, start, dx: 40, dy: -50), CGSize(width: 400, height: 480))
        XCTAssertEqual(size(.left, start, dx: -40), CGSize(width: 400, height: 480))
    }

    func testTheBottomAndTheCorners() {
        let start = start(anchorX: 700)
        XCTAssertEqual(size(.bottom, start, dx: 40, dy: -100), CGSize(width: 320, height: 580))
        XCTAssertEqual(size(.bottomLeft, start, dx: -40, dy: -100), CGSize(width: 400, height: 580))
        XCTAssertEqual(size(.bottomRight, start, dx: 40, dy: -100), CGSize(width: 400, height: 580))
    }

    func testOnlyTheDraggedSideMovesOnceTheOtherMeetsTheScreen() {
        // 172 pt from the icon to the screen's right edge.
        let centered = start(anchorX: 1260)
        XCTAssertEqual(size(.left, centered, dx: -12).width, 344)
        XCTAssertEqual(size(.left, centered, dx: -112).width, 444)
        // Already pushed aside when the drag begins.
        let pushed = start(anchorX: 1332, minX: 1112)
        XCTAssertEqual(size(.left, pushed, dx: -100).width, 420)
        XCTAssertEqual(size(.right, pushed, dx: 0).width, 320)
    }

    func testStaysBetweenTheUsualSizeAndTheScreen() {
        let start = start(anchorX: 700)
        XCTAssertEqual(size(.bottomRight, start, dx: -200, dy: 200), minimum)
        XCTAssertEqual(size(.bottomRight, start, dx: 5000, dy: -5000), CGSize(width: 1424, height: 850))
        XCTAssertEqual(
            PopoverResizing.clamped(CGSize(width: 900, height: 900), minimum: minimum, maximum: CGSize(width: 300, height: 700)),
            CGSize(width: 320, height: 700)
        )
    }

    func testDragsNoTallerThanItOpensAgain() {
        var start = start(anchorX: 700)
        // The content's top is a little above where the room for it ends.
        start.screen.size.height = 845
        XCTAssertEqual(size(.bottom, start, dy: -5000).height, 845)
    }

    func testTheSizeIsRememberedApartForOneAndTwoLists() throws {
        try withState { state, makeState in
            XCTAssertNil(state.popoverSize(sideBySide: false))
            state.setPopoverSize(CGSize(width: 400, height: 600), sideBySide: false)
            state.setPopoverSize(CGSize(width: 801, height: 500), sideBySide: true)
            XCTAssertEqual(makeState().popoverSize(sideBySide: false), CGSize(width: 400, height: 600))
            XCTAssertEqual(makeState().popoverSize(sideBySide: true), CGSize(width: 801, height: 500))
        }
    }

    func testThePopoverOpensAtTheRememberedSizeAndFitsTheScreen() throws {
        try withState { state, _ in
            state.setPopoverSize(CGSize(width: 500, height: 700), sideBySide: false)
            let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
            _ = popover.view
            XCTAssertEqual(popover.preferredContentSize, NSSize(width: 500, height: 700))
            popover.view.layoutSubtreeIfNeeded()
            let pane = try XCTUnwrap(popover.children.first as? TaskListAppKitViewController)
            XCTAssertEqual(pane.view.frame.size, NSSize(width: 500, height: 700))

            popover.resizeSurroundings = { (400, NSRect(x: 0, y: 0, width: 450, height: 600)) }
            popover.fitToScreen()
            XCTAssertEqual(popover.preferredContentSize, NSSize(width: 450, height: 600))
            // Still there for a bigger screen.
            XCTAssertEqual(state.popoverSize(sideBySide: false), CGSize(width: 500, height: 700))
        }
    }

    func testTwoListsShareTheWidth() throws {
        try withState { state, _ in
            state.sideBySideListsEnabled = true
            state.setPopoverSize(CGSize(width: 801, height: 600), sideBySide: true)
            let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
            popover.view.layoutSubtreeIfNeeded()
            let widths = popover.children.map(\.view.frame.width)
            XCTAssertEqual(widths, [400, 400])
        }
    }

    func testDraggingAHandleResizesAndRemembers() throws {
        try withState { state, _ in
            let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
            var resizing: [Bool] = []
            popover.onResizingChanged = { resizing.append($0) }
            let window = NSWindow(
                contentRect: NSRect(x: 300, y: 300, width: 320, height: 480), styleMask: [.borderless], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentViewController = popover
            defer { window.close() }
            let bounds = NSRect(x: 0, y: 0, width: 4000, height: 4000)
            popover.resizeSurroundings = { [weak window] in (window?.frame.midX ?? 0, bounds) }
            // The window took the popover's size only now, and moved for it.
            window.layoutIfNeeded()
            window.setFrameOrigin(NSPoint(x: 300, y: 300))
            XCTAssertEqual(window.frame, NSRect(x: 300, y: 300, width: 320, height: 480))
            let handles = popover.view.subviews.compactMap { $0 as? PopoverResizeHandle }
            XCTAssertEqual(handles.count, 5)
            let corner = try XCTUnwrap(handles.first { $0.edge == .bottomRight })
            corner.onBegin(NSPoint(x: 620, y: 300))
            corner.onDrag(NSPoint(x: 660, y: 250))
            XCTAssertNil(state.popoverSize(sideBySide: false))
            corner.onEnd()
            XCTAssertEqual(popover.preferredContentSize, NSSize(width: 400, height: 530))
            XCTAssertEqual(state.popoverSize(sideBySide: false), CGSize(width: 400, height: 530))
            XCTAssertEqual(resizing, [true, false])
        }
    }

    func testTheSignInScreenKeepsItsSize() throws {
        try withState { state, _ in
            state.isSignedIn = false
            state.setPopoverSize(CGSize(width: 500, height: 700), sideBySide: false)
            let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
            _ = popover.view
            XCTAssertEqual(popover.preferredContentSize, NSSize(width: 320, height: 324))
            XCTAssertTrue(popover.view.subviews.compactMap { $0 as? PopoverResizeHandle }.allSatisfy(\.isHidden))
        }
    }

    func testTheEditorsFieldsFollowTheWidth() throws {
        try withState { state, _ in
            let task = TaskItem(
                id: "a", title: "Water the plants", notes: "Both rooms", status: .needsAction,
                due: nil, selfLink: nil, parent: nil, position: nil, updated: nil
            )
            state.tasks = [task]
            state.setPopoverSize(CGSize(width: 520, height: 600), sideBySide: false)
            let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.borderless], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentViewController = popover
            defer { window.close() }
            let pane = try XCTUnwrap(popover.children.first as? TaskListAppKitViewController)
            pane.presentTaskDetail(for: task)
            let editor = try XCTUnwrap(pane.detailController)
            window.layoutIfNeeded()
            XCTAssertEqual(editor.view.frame.width, 520, accuracy: 0.5)
            XCTAssertEqual(editor.titleField.frame.width, 520 - 24, accuracy: 0.5)
            let notes = try XCTUnwrap(editor.notesTextView.enclosingScrollView)
            XCTAssertEqual(notes.frame.width, 520 - 24, accuracy: 0.5)
            XCTAssertEqual(editor.notesTextView.frame.width, notes.contentSize.width, accuracy: 0.5)
            let subtasks = try XCTUnwrap(editor.subtaskListStack.enclosingScrollView)
            XCTAssertEqual(subtasks.frame.width, 520 - 24, accuracy: 0.5)

            // Wider in one step, as at the end of a drag.
            state.setPopoverSize(CGSize(width: 620, height: 600), sideBySide: false)
            popover.fitToScreen()
            window.layoutIfNeeded()
            XCTAssertEqual(subtasks.frame.width, 620 - 24, accuracy: 0.5)
            XCTAssertEqual(editor.subtaskListStack.frame.width, subtasks.contentSize.width, accuracy: 0.5)
            XCTAssertEqual(editor.notesTextView.frame.width, notes.contentSize.width, accuracy: 0.5)
        }
    }

    private func makePopover(_ state: AppState, width: CGFloat) async throws -> (TaskPopoverViewController, TaskListAppKitViewController) {
        state.setPopoverSize(CGSize(width: width, height: 600), sideBySide: false)
        let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 600), styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = popover
        addTeardownBlock { @MainActor in window.close() }
        window.layoutIfNeeded()
        await WindowTestSupport.settle()
        return (popover, try XCTUnwrap(popover.children.first as? TaskListAppKitViewController))
    }

    private func setWidth(_ width: CGFloat, of popover: TaskPopoverViewController, state: AppState) {
        state.setPopoverSize(CGSize(width: width, height: 600), sideBySide: false)
        popover.fitToScreen()
    }

    func testAWidePopoverShowsTheTaskBesideTheList() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (popover, list) = try await makePopover(state, width: 559)
        XCTAssertFalse(list.showsEditorBeside)
        setWidth(560, of: popover, state: state)
        XCTAssertTrue(list.showsEditorBeside)
        // Resting on the edge does not flip back and forth.
        setWidth(545, of: popover, state: state)
        XCTAssertTrue(list.showsEditorBeside)

        setWidth(700, of: popover, state: state)
        list.openTask(withID: "today-review")
        await WindowTestSupport.settle()
        popover.view.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(list.embeddedDetail)
        XCTAssertNil(list.detailController)
        XCTAssertEqual(editor.view.frame.width, 350 - TaskMenuMetrics.paneDividerWidth, accuracy: 0.5)

        editor.openSubtask(try XCTUnwrap(state.primaryPane.tasks.first { $0.id == "today-review-api" }))
        await WindowTestSupport.settle()
        XCTAssertEqual(list.embeddedDetail?.taskID, "today-review-api")

        // Narrow again: what was typed is saved, and the list has it all.
        try XCTUnwrap(list.embeddedDetail).titleField.stringValue = "Sync the client"
        setWidth(400, of: popover, state: state)
        await WindowTestSupport.settle()
        XCTAssertFalse(list.showsEditorBeside)
        XCTAssertNil(list.embeddedDetail)
        XCTAssertEqual(state.primaryPane.tasks.first { $0.id == "today-review-api" }?.title, "Sync the client")
    }

    func testAnEditorOverTheListStaysWhenThePopoverWidens() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (popover, list) = try await makePopover(state, width: 400)
        list.openTask(withID: "today-review")
        try await Task.sleep(for: .milliseconds(700))
        let editor = try XCTUnwrap(list.detailController)
        editor.titleField.stringValue = "Half typed"
        setWidth(700, of: popover, state: state)
        XCTAssertTrue(list.detailController === editor)
        XCTAssertEqual(editor.titleField.stringValue, "Half typed")
        XCTAssertFalse(list.showsEditorBeside)

        let left = await list.leaveOpenEditor()
        XCTAssertTrue(left)
        XCTAssertTrue(list.showsEditorBeside)
    }

    func testAnotherListTakesTheEditorBesideItAway() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (_, list) = try await makePopover(state, width: 700)
        list.openTask(withID: "today-review")
        await WindowTestSupport.settle()
        XCTAssertNotNil(list.embeddedDetail)
        let other = try XCTUnwrap(state.taskLists.first { $0.id != state.selectedListId })
        list.showList(other.id)
        await WindowTestSupport.settle()
        XCTAssertNil(list.embeddedDetail)
    }

    func testTwoListsNeverShowTheTaskBeside() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.sideBySideListsEnabled = true
        state.setPopoverSize(CGSize(width: 1200, height: 600), sideBySide: true)
        let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
        popover.view.layoutSubtreeIfNeeded()
        let lists = popover.children.compactMap { $0 as? TaskListAppKitViewController }
        XCTAssertEqual(lists.count, 2)
        XCTAssertFalse(lists.contains(where: \.showsEditorBeside))
    }

    /// Signed in with one empty list, over defaults of its own.
    private func withState(_ body: (AppState, () -> AppState) throws -> Void) throws {
        let suiteName = "dev.crazytan.TaskMenu.tests.popoverSize.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        func makeState() -> AppState {
            let state = AppState(
                authService: GoogleAuthService(keychain: InMemoryKeychainService()),
                userDefaults: defaults,
                dueDateNotificationService: TestDueDateNotificationService()
            )
            state.isSignedIn = true
            state.hasCompletedInitialTaskLoad = true
            state.taskLists = [TaskList(id: "one", title: "One", selfLink: nil, updated: nil)]
            state.selectedListId = "one"
            return state
        }
        try body(makeState(), makeState)
    }
}
