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
        // Back again within one drag, to the size it began at.
        XCTAssertEqual(size(.left, centered, dx: 0).width, 320)
        // The same from the left edge of the screen: 172 pt from it.
        let mirrored = start(anchorX: 180)
        XCTAssertEqual(size(.right, mirrored, dx: 12).width, 344)
        XCTAssertEqual(size(.right, mirrored, dx: 112).width, 444)
        // Already pushed aside when the drag begins.
        let pushed = start(anchorX: 1332, minX: 1112)
        XCTAssertEqual(size(.left, pushed, dx: -100).width, 420)
    }

    func testThePinnedSideDoesNotChangeTheWidth() {
        // Against the right edge of the screen, 800 wide.
        let pushed = start(anchorX: 1180, minX: 632, width: 800)
        for dx in [-100, 0, 100] as [CGFloat] {
            XCTAssertEqual(size(.right, pushed, dx: dx), CGSize(width: 800, height: 480))
            XCTAssertEqual(size(.bottomRight, pushed, dx: dx, dy: -60), CGSize(width: 800, height: 540))
        }
        XCTAssertEqual(size(.left, pushed, dx: 100).width, 700)
        // Against the left one.
        let mirrored = start(anchorX: 260, minX: 8, width: 800)
        XCTAssertEqual(size(.left, mirrored, dx: 100).width, 800)
        XCTAssertEqual(size(.bottomLeft, mirrored, dx: 100, dy: -60), CGSize(width: 800, height: 540))
        XCTAssertEqual(size(.right, mirrored, dx: -100).width, 700)
    }

    func testASideIsPinnedOnlyWhileThePopoverIsOffCenter() {
        func pinned(minX: CGFloat, width: CGFloat) -> [PopoverResizing.Edge] {
            PopoverResizing.Edge.allCases.filter {
                PopoverResizing.isPinned($0, frame: CGRect(x: minX, y: 0, width: width, height: 480), anchorX: 1180)
            }
        }
        XCTAssertEqual(pinned(minX: 632, width: 800), [.right, .bottomRight])
        XCTAssertEqual(pinned(minX: 1100, width: 800), [.left, .bottomLeft])
        XCTAssertEqual(pinned(minX: 1020, width: 320), [])
        // An odd width can't be centered to the point.
        XCTAssertEqual(pinned(minX: 1019, width: 321), [])
    }

    func testThePinnedSideShowsNoResizeCursor() throws {
        try withState { state, _ in
            let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
            let window = show(popover, size: NSSize(width: 320, height: 480))
            defer { window.close() }
            let handles = popover.view.subviews.compactMap { $0 as? PopoverResizeHandle }
            @MainActor func handle(_ edge: PopoverResizing.Edge) throws -> PopoverResizeHandle {
                try XCTUnwrap(handles.first { $0.edge == edge })
            }
            var anchorX = window.frame.midX
            popover.resizeSurroundings = { (anchorX, NSRect(x: 0, y: 0, width: 4000, height: 4000)) }
            XCTAssertTrue(handles.allSatisfy { $0.cursor != nil })
            anchorX = window.frame.maxX - 60
            XCTAssertNil(try handle(.right).cursor)
            XCTAssertNotNil(try handle(.left).cursor)
            XCTAssertEqual(try handle(.bottomRight).cursor, try handle(.bottom).cursor)
            XCTAssertNotEqual(try handle(.bottomLeft).cursor, try handle(.bottom).cursor)
        }
    }

    /// Thick enough to grab, and out of the way of what is near a corner.
    func testWhereTheEdgesCanBeGrabbed() throws {
        try withState { state, _ in
            let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
            let window = show(popover, size: NSSize(width: 320, height: 480))
            defer { window.close() }
            let view = popover.view
            let bounds = view.bounds
            @MainActor func edge(_ x: CGFloat, fromBottom: CGFloat) -> PopoverResizing.Edge? {
                let y = view.isFlipped ? bounds.maxY - fromBottom : fromBottom
                let point = view.convert(NSPoint(x: x, y: y), to: view.superview)
                return (view.hitTest(point) as? PopoverResizeHandle)?.edge
            }
            XCTAssertEqual(edge(7, fromBottom: 200), .left)
            XCTAssertNil(edge(9, fromBottom: 200))
            XCTAssertEqual(edge(bounds.maxX - 4, fromBottom: 200), .right)
            XCTAssertNil(edge(bounds.maxX - 6, fromBottom: 200))
            XCTAssertEqual(edge(160, fromBottom: 7), .bottom)
            XCTAssertNil(edge(160, fromBottom: 9))
            XCTAssertEqual(edge(18, fromBottom: 4), .bottomLeft)
            XCTAssertEqual(edge(4, fromBottom: 18), .bottomLeft)
            XCTAssertNil(edge(12, fromBottom: 12))
            XCTAssertEqual(edge(bounds.maxX - 18, fromBottom: 4), .bottomRight)
            XCTAssertEqual(edge(bounds.maxX - 7, fromBottom: 18), .bottomRight)
            XCTAssertNil(edge(bounds.maxX - 12, fromBottom: 12))
        }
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

    func testOneAndTwoListsShareTheHeightAndKeepTheirWidths() throws {
        try withState { state, makeState in
            XCTAssertNil(state.popoverSize(sideBySide: false))
            state.setPopoverSize(CGSize(width: 400, height: 600), sideBySide: false)
            // Never dragged with two lists: the usual width, at that height.
            XCTAssertEqual(makeState().popoverSize(sideBySide: true), CGSize(width: 641, height: 600))
            state.setPopoverSize(CGSize(width: 801, height: 500), sideBySide: true)
            XCTAssertEqual(makeState().popoverSize(sideBySide: false), CGSize(width: 400, height: 500))
            XCTAssertEqual(makeState().popoverSize(sideBySide: true), CGSize(width: 801, height: 500))
            // Back at the usual height, one list keeps its width.
            state.setPopoverSize(CGSize(width: 641, height: 480), sideBySide: true)
            XCTAssertNil(makeState().popoverSize(sideBySide: true))
            XCTAssertEqual(makeState().popoverSize(sideBySide: false), CGSize(width: 400, height: 480))
            XCTAssertTrue(makeState().hasCustomPopoverSize)
            state.setPopoverSize(CGSize(width: 320, height: 480), sideBySide: false)
            XCTAssertFalse(state.hasCustomPopoverSize)
            XCTAssertFalse(makeState().hasCustomPopoverSize)
        }
    }

    func testAStoredHeightAlsoCountsForTheLayoutWithNothingStored() throws {
        try withState { state, _ in
            state.setPopoverSize(CGSize(width: 641, height: 604), sideBySide: true)
            state.setPopoverSize(CGSize(width: 320, height: 604), sideBySide: false)
            XCTAssertEqual(state.popoverSize(sideBySide: true), CGSize(width: 641, height: 604))
            state.resetPopoverSizes()
            XCTAssertNil(state.popoverSize(sideBySide: false))
            XCTAssertNil(state.popoverSize(sideBySide: true))
        }
        // As a version that kept a height for each layout could leave it.
        try withState(stored: [Constants.UserDefaults.popoverSizeKey: [400, 604]]) { state, _ in
            XCTAssertEqual(state.popoverSize(sideBySide: true), CGSize(width: 641, height: 604))
            XCTAssertEqual(state.popoverSize(sideBySide: false), CGSize(width: 400, height: 604))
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

    func testResettingWhileOpenBringsTheUsualSizeBack() async throws {
        let (state, tearDown) = try makeState()
        defer { tearDown() }
        state.setPopoverSize(CGSize(width: 500, height: 700), sideBySide: false)
        XCTAssertTrue(state.hasCustomPopoverSize)
        let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
        _ = popover.view
        XCTAssertEqual(popover.preferredContentSize, NSSize(width: 500, height: 700))
        state.resetPopoverSizes()
        for _ in 0..<100 where popover.preferredContentSize.width != 320 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(popover.preferredContentSize, NSSize(width: 320, height: 480))
        XCTAssertFalse(state.hasCustomPopoverSize)
    }

    func testDraggingBackToTheUsualSizeLeavesNothingToReset() throws {
        try withState { state, _ in
            state.setPopoverSize(CGSize(width: 400, height: 480), sideBySide: false)
            let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
            let window = show(popover, size: NSSize(width: 400, height: 480))
            defer { window.close() }
            let side = try XCTUnwrap(popover.view.subviews.compactMap { $0 as? PopoverResizeHandle }.first { $0.edge == .right })
            side.onBegin(NSPoint(x: 700, y: 400))
            side.onDrag(NSPoint(x: 500, y: 400))
            side.onEnd()
            XCTAssertEqual(popover.preferredContentSize, NSSize(width: 320, height: 480))
            XCTAssertFalse(state.hasCustomPopoverSize)
        }
    }

    func testSwitchingLayoutsKeepsEachWidthAndTheHeight() async throws {
        let (state, tearDown) = try makeState()
        defer { tearDown() }
        state.setPopoverSize(CGSize(width: 420, height: 560), sideBySide: false)
        state.setPopoverSize(CGSize(width: 901, height: 640), sideBySide: true)
        let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
        _ = popover.view
        for (isSideBySide, size) in [
            (true, NSSize(width: 901, height: 640)), (false, NSSize(width: 420, height: 640)), (true, NSSize(width: 901, height: 640))
        ] {
            state.sideBySideListsEnabled = isSideBySide
            for _ in 0..<100 where popover.preferredContentSize != size {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertEqual(popover.preferredContentSize, size)
        }
    }

    /// The error strip and a question at a bigger size: the total stays the
    /// dragged one, and both span the whole width.
    func testTheStripAndTheQuestionFillABiggerPopover() throws {
        try withState { state, _ in
            state.setPopoverSize(CGSize(width: 520, height: 640), sideBySide: false)
            state.errorMessage = "The request timed out."
            let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
            let window = show(popover, size: NSSize(width: 520, height: 640))
            defer { window.close() }
            _ = state.alerts.present(InAppAlert(
                icon: .warning,
                title: "Delete it?", message: "", buttons: [.cancel]
            )) { _ in }
            window.layoutIfNeeded()
            let list = try XCTUnwrap(popover.children.first?.view)
            XCTAssertEqual(list.frame.width, 520, accuracy: 0.5)
            XCTAssertLessThanOrEqual(list.frame.height, 640 - TaskMenuMetrics.errorStripHeight)
            XCTAssertEqual(popover.view.frame.width, 520, accuracy: 0.5)
            XCTAssertEqual(popover.view.frame.height, 640, accuracy: 1.5)
            let overlay = try XCTUnwrap(popover.view.subviews.compactMap { $0 as? AlertOverlayView }.first)
            XCTAssertEqual(overlay.frame, popover.view.bounds)
            // On top, so no edge can be dragged from under the question.
            XCTAssertTrue(popover.view.subviews.last === overlay)
        }
    }

    func testTheRowsFollowANarrowerList() throws {
        try withState { state, _ in
            state.tasks = [TaskItem(
                id: "a", title: "Water the plants", notes: nil, status: .needsAction,
                due: nil, selfLink: nil, parent: nil, position: nil, updated: nil
            )]
            state.setPopoverSize(CGSize(width: 620, height: 480), sideBySide: false)
            let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
            let window = show(popover, size: NSSize(width: 620, height: 480))
            defer { window.close() }
            let outline = try XCTUnwrap(Self.outline(in: popover.view))
            for width in [620, 400, 320] as [CGFloat] {
                state.setPopoverSize(CGSize(width: width, height: 480), sideBySide: false)
                popover.fitToScreen()
                window.layoutIfNeeded()
                XCTAssertLessThanOrEqual(outline.frame.width, width)
                var rows = 0
                outline.enumerateAvailableRowViews { rowView, _ in
                    guard let cell = rowView.view(atColumn: 0) as? NSView else { return }
                    rows += 1
                    XCTAssertEqual(cell.frame.width, outline.bounds.width, accuracy: 0.5)
                }
                XCTAssertGreaterThan(rows, 0)
            }
        }
    }

    private static func outline(in view: NSView) -> NSOutlineView? {
        (view as? NSOutlineView) ?? view.subviews.lazy.compactMap { outline(in: $0) }.first
    }

    private func show(_ popover: TaskPopoverViewController, size: NSSize) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 300, y: 300), size: size), styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = popover
        window.layoutIfNeeded()
        return window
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
            state.setPopoverSize(CGSize(width: 550, height: 600), sideBySide: false)
            popover.fitToScreen()
            window.layoutIfNeeded()
            XCTAssertEqual(subtasks.frame.width, 550 - 24, accuracy: 0.5)
            XCTAssertEqual(editor.subtaskListStack.frame.width, subtasks.contentSize.width, accuracy: 0.5)
            XCTAssertEqual(editor.notesTextView.frame.width, notes.contentSize.width, accuracy: 0.5)
        }
    }

    // MARK: - The task beside the list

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

        // Narrow again: the same editor over its parent's, as if opened there.
        let subtask = try XCTUnwrap(list.embeddedDetail)
        subtask.titleField.stringValue = "Sync the client"
        setWidth(400, of: popover, state: state)
        XCTAssertFalse(list.showsEditorBeside)
        XCTAssertNil(list.embeddedDetail)
        XCTAssertTrue(list.subtaskDetailController === subtask)
        XCTAssertEqual(subtask.titleField.stringValue, "Sync the client")
        list.prefersReducedMotion = { true }
        subtask.cancelOperation(nil)
        XCTAssertTrue(list.subtaskDetailController === subtask, "Escape asks first")
        state.alerts.answer(try XCTUnwrap(state.alerts.current?.buttons.last))
        XCTAssertNil(list.subtaskDetailController)
        XCTAssertEqual(list.detailController?.taskID, "today-review")
    }

    /// The editor, its text, mode, focus and cursor go along both ways.
    func testTheOpenTaskCrossesTheLimitUntouched() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (popover, list) = try await makePopover(state, width: 400)
        list.prefersReducedMotion = { true }
        list.openTask(withID: "today-review")
        let editor = try XCTUnwrap(list.detailController)
        editor.setNotesMode(.edit, focus: true)
        let window = try XCTUnwrap(popover.view.window)
        editor.notesTextView.insertText("Half typed", replacementRange: NSRange(location: 0, length: 0))
        editor.notesTextView.setSelectedRange(NSRange(location: 2, length: 3))
        for width in [700, 400, 600, 500] as [CGFloat] {
            setWidth(width, of: popover, state: state)
            let beside = width > 560
            XCTAssertTrue((beside ? list.embeddedDetail : list.detailController) === editor, "\(width)")
            XCTAssertNil(beside ? list.detailController : list.embeddedDetail)
            XCTAssertEqual(list.selectedTaskIDs, beside ? ["today-review"] : [])
            XCTAssertEqual(editor.backButton?.toolTip, "Save and close")
            XCTAssertTrue(editor.notesTextView.string.hasPrefix("Half typed"))
            XCTAssertEqual(editor.notesMode, .edit)
            XCTAssertTrue(window.firstResponder === editor.notesTextView, "\(width)")
            XCTAssertEqual(editor.notesTextView.selectedRange(), NSRange(location: 2, length: 3))
        }
        // The title field too, whose typing AppKit ends with the move.
        window.makeFirstResponder(editor.titleField)
        editor.titleField.currentEditor()?.string = "Half a title"
        editor.titleField.currentEditor()?.selectedRange = NSRange(location: 4, length: 0)
        setWidth(700, of: popover, state: state)
        XCTAssertEqual(editor.titleField.stringValue, "Half a title")
        XCTAssertEqual(editor.titleField.currentEditor()?.selectedRange, NSRange(location: 4, length: 0))
        // Closing it gives the width back.
        editor.cancelOperation(nil)
        XCTAssertTrue(list.openEditor === editor, "Escape asks first")
        state.alerts.answer(try XCTUnwrap(state.alerts.current?.buttons.last))
        popover.view.layoutSubtreeIfNeeded()
        XCTAssertNil(list.openEditor)
        XCTAssertEqual(try XCTUnwrap(Self.outline(in: list.view)?.enclosingScrollView).frame.width, 700, accuracy: 0.5)
    }

    func testASubtaskOverItsParentCrossesTheLimitWithIt() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (popover, list) = try await makePopover(state, width: 400)
        list.prefersReducedMotion = { true }
        list.openTask(withID: "today-review")
        let parent = try XCTUnwrap(list.detailController)
        parent.titleField.stringValue = "Half typed"
        parent.openSubtask(try XCTUnwrap(state.primaryPane.tasks.first { $0.id == "today-review-api" }))
        let subtask = try XCTUnwrap(list.subtaskDetailController)

        setWidth(700, of: popover, state: state)
        XCTAssertTrue(list.embeddedDetail === parent)
        XCTAssertTrue(list.subtaskDetailController === subtask)
        XCTAssertEqual(list.selectedTaskIDs, ["today-review-api"])
        setWidth(400, of: popover, state: state)
        XCTAssertTrue(list.detailController === parent)
        XCTAssertTrue(list.subtaskDetailController === subtask)
        setWidth(700, of: popover, state: state)
        subtask.cancelOperation(nil)
        XCTAssertNil(list.subtaskDetailController)
        XCTAssertTrue(list.embeddedDetail === parent, "Back returns to the parent")
        XCTAssertFalse(parent.view.isHidden)
        XCTAssertEqual(parent.titleField.stringValue, "Half typed")
        XCTAssertEqual(list.selectedTaskIDs, ["today-review"])
    }

    /// All the format buttons, which fit over the list, would hold the column
    /// open beside it and cover the ends of the rows.
    func testTheEditorNeverCoversTheListBesideIt() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (popover, list) = try await makePopover(state, width: 500)
        list.prefersReducedMotion = { true }
        list.openTask(withID: "today-review")
        let editor = try XCTUnwrap(list.detailController)
        editor.setNotesMode(.edit, focus: false)
        popover.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(editor.showsAllFormatButtons)
        func check(_ width: CGFloat, line: UInt = #line) throws {
            popover.view.layoutSubtreeIfNeeded()
            let rows = try XCTUnwrap(Self.outline(in: list.view)?.enclosingScrollView)
            let rowsEnd = rows.convert(rows.bounds, to: popover.view).maxX
            let editorStart = editor.view.convert(editor.view.bounds, to: popover.view).minX
            XCTAssertLessThanOrEqual(rowsEnd, editorStart, "\(width)", line: line)
        }
        for width in [700, 500, 560, 900, 600] as [CGFloat] {
            setWidth(width, of: popover, state: state)
            if width >= 560 { try check(width) }
        }
        list.setEditorFraction(0.7)
        try check(0.7)
        list.setEditorFraction(0.5)
        try check(0.5)
    }

    func testAWidePopoverWithNoTaskOpenIsAllList() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (popover, list) = try await makePopover(state, width: 700)
        popover.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(list.showsEditorBeside)
        XCTAssertEqual(try XCTUnwrap(Self.outline(in: list.view)?.enclosingScrollView).frame.width, 700, accuracy: 0.5)
    }

    /// In a real popover, as from the menu bar: it sizes the view itself.
    private func showPopover(_ state: AppState, width: CGFloat) async throws -> (TaskPopoverViewController, TaskListAppKitViewController) {
        state.setPopoverSize(CGSize(width: width, height: 480), sideBySide: false)
        let content = TaskPopoverViewController(appState: state, onRequestClose: {})
        let visible = try XCTUnwrap(NSScreen.main).visibleFrame
        let anchor = NSWindow(
            contentRect: NSRect(x: visible.midX, y: visible.maxY - 30, width: 30, height: 20), styleMask: [.borderless], backing: .buffered, defer: false
        )
        anchor.isReleasedWhenClosed = false
        anchor.orderFrontRegardless()
        let popover = NSPopover()
        popover.animates = false
        popover.behavior = .applicationDefined
        popover.contentViewController = content
        let button = try XCTUnwrap(anchor.contentView)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        addTeardownBlock { @MainActor in
            popover.close()
            anchor.close()
        }
        await WindowTestSupport.settle()
        return (content, try XCTUnwrap(content.children.first as? TaskListAppKitViewController))
    }

    /// Drags a side by `step` at a time and lets each step be drawn.
    private func drag(_ popover: TaskPopoverViewController, by step: CGFloat, times: Int) async throws {
        let side = try XCTUnwrap(popover.view.subviews.compactMap { $0 as? PopoverResizeHandle }.first { $0.edge == .right })
        side.onBegin(NSPoint(x: 1000, y: 400))
        for count in 1...times {
            side.onDrag(NSPoint(x: 1000 + step * CGFloat(count), y: 400))
            try await Task.sleep(for: .milliseconds(30))
        }
        side.onEnd()
        await WindowTestSupport.settle()
    }

    func testDraggingASideKeepsTheHeightInDemoMode() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: isolated.defaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            widgetSnapshotPublisher: NoOpTaskWidgetSnapshotPublisher()
        )
        state.enterDemoMode()
        for _ in 0..<100 where state.taskLists.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(state.isDemoMode)
        let (popover, _) = try await showPopover(state, width: 400)
        for _ in 1...3 {
            try await drag(popover, by: 10, times: 1)
        }
        XCTAssertEqual(state.popoverSize(sideBySide: false)?.height, 480)
    }

    func testTheRowsFollowANarrowerListBesideTheEditor() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (popover, list) = try await showPopover(state, width: 640)
        XCTAssertTrue(list.showsEditorBeside)
        func checkRows(line: UInt = #line) throws {
            let outline = try XCTUnwrap(Self.outline(in: list.view), line: line)
            var dates = 0
            outline.enumerateAvailableRowViews { rowView, _ in
                guard let cell = rowView.view(atColumn: 0) as? NSView else { return }
                XCTAssertEqual(cell.frame.width, outline.bounds.width, accuracy: 0.5, line: line)
                // The title is cut off, never the date.
                for date in Self.labels(in: cell) where ["Today", "Yesterday"].contains(date.stringValue) {
                    dates += 1
                    XCTAssertGreaterThanOrEqual(date.frame.width, (date.cell?.cellSize.width ?? 0) - 1, date.stringValue, line: line)
                }
            }
            XCTAssertGreaterThan(dates, 0, line: line)
        }
        try checkRows()
        list.openTask(withID: "today-walk")
        await WindowTestSupport.settle()
        list.setEditorFraction(0.62)
        await WindowTestSupport.settle()
        try checkRows()
        // The editor goes over the list on the way, and × draws the rows again.
        list.prefersReducedMotion = { true }
        list.openTask(withID: "today-review-api")
        await WindowTestSupport.settle()
        try XCTUnwrap(list.embeddedDetail).titleField.stringValue = "Sync the client"
        try await drag(popover, by: -15, times: 12)
        XCTAssertFalse(list.showsEditorBeside)
        XCTAssertEqual(popover.preferredContentSize.width, 320)
        let editor = try XCTUnwrap(list.openEditor)
        try XCTUnwrap(editor.backButton).performClick(nil)
        await WindowTestSupport.settle()
        XCTAssertNil(list.openEditor)
        XCTAssertEqual(state.primaryPane.tasks.first { $0.id == "today-review-api" }?.title, "Sync the client")
        try checkRows()
        let outline = try XCTUnwrap(Self.outline(in: list.view))
        XCTAssertLessThanOrEqual(outline.frame.width, popover.preferredContentSize.width)
    }

    private static func labels(in view: NSView) -> [NSTextField] {
        [view as? NSTextField].compactMap { $0 } + view.subviews.flatMap { labels(in: $0) }
    }

    func testASlidingEditorGoesBesideTheListOnceItHasSettled() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (popover, list) = try await makePopover(state, width: 400)
        list.prefersReducedMotion = { false }
        var finish: (() -> Void)?
        list.runDetailSlide = { _, _, completion in finish = completion }
        list.openTask(withID: "today-review")
        let editor = try XCTUnwrap(list.detailController)
        editor.titleField.stringValue = "Half typed"
        setWidth(700, of: popover, state: state)
        XCTAssertTrue(list.detailController === editor, "not mid-slide")
        XCTAssertFalse(list.showsEditorBeside)

        try XCTUnwrap(finish)()
        XCTAssertTrue(list.showsEditorBeside)
        XCTAssertTrue(list.embeddedDetail === editor)
        XCTAssertEqual(editor.titleField.stringValue, "Half typed")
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

    /// The list that stays keeps its add field and its open editor; the
    /// second one keeps its add field until it comes back.
    func testSwitchingBetweenOneAndTwoListsKeepsWhatIsOpenAndTyped() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (popover, list) = try await makePopover(state, width: 700)
        list.prefersReducedMotion = { true }
        try addField(of: list).stringValue = "Buy milk"
        list.openTask(withID: "today-review")
        let editor = try XCTUnwrap(list.embeddedDetail)
        editor.titleField.stringValue = "Half typed"

        state.sideBySideListsEnabled = true
        await WindowTestSupport.settle()
        XCTAssertEqual(popover.children.count, 2)
        XCTAssertTrue(popover.children.first === list)
        XCTAssertTrue(list.detailController === editor, "over its list now")
        XCTAssertEqual(editor.titleField.stringValue, "Half typed")
        XCTAssertEqual(try addField(of: list).stringValue, "Buy milk")
        let second = try XCTUnwrap(popover.children.last as? TaskListAppKitViewController)
        second.prefersReducedMotion = { true }
        try addField(of: second).stringValue = "Call Sam"
        let task = try XCTUnwrap(state.secondaryPane.tasks.first)
        second.presentTaskDetail(for: task)
        try XCTUnwrap(second.detailController).titleField.stringValue = "Saved on the way"

        state.sideBySideListsEnabled = false
        await WindowTestSupport.settle()
        XCTAssertEqual(popover.children.count, 1)
        XCTAssertTrue(list.embeddedDetail === editor, "beside the list again")
        XCTAssertEqual(editor.titleField.stringValue, "Half typed")
        XCTAssertEqual(try addField(of: list).stringValue, "Buy milk")
        XCTAssertNil(second.openEditor)

        state.sideBySideListsEnabled = true
        await WindowTestSupport.settle()
        XCTAssertTrue(popover.children.last === second)
        XCTAssertEqual(try addField(of: second).stringValue, "Call Sam")
        XCTAssertEqual(state.secondaryPane.tasks.first { $0.id == task.id }?.title, "Saved on the way")
    }

    /// Opened again with a task open, the keyboard is back in its editor.
    func testReopeningWithATaskOpenPutsTheKeyboardInItsEditor() async throws {
        let isolated = IsolatedDefaults()
        defer { isolated.tearDown() }
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (popover, list) = try await makePopover(state, width: 400)
        list.prefersReducedMotion = { true }
        let window = try XCTUnwrap(popover.view.window)
        window.orderFront(nil)
        await WindowTestSupport.settle()
        func reopen() async {
            window.orderOut(nil)
            window.contentViewController = nil
            await WindowTestSupport.settle()
            window.contentViewController = popover
            window.orderFront(nil)
            await WindowTestSupport.settle()
        }
        list.openTask(withID: "today-review")
        let editor = try XCTUnwrap(list.detailController)
        editor.setNotesMode(.edit, focus: true)
        editor.notesTextView.setSelectedRange(NSRange(location: 3, length: 2))
        await reopen()
        XCTAssertTrue(window.firstResponder === editor.notesTextView)
        XCTAssertEqual(editor.notesTextView.selectedRange(), NSRange(location: 3, length: 2))

        // No field had it: the end of the title.
        window.makeFirstResponder(nil)
        await reopen()
        let length = (editor.titleField.stringValue as NSString).length
        XCTAssertEqual(editor.titleField.currentEditor()?.selectedRange, NSRange(location: length, length: 0))

        // On the list it is the add field, as before.
        editor.cancelOperation(nil)
        await reopen()
        XCTAssertNotNil(try addField(of: list).currentEditor())
    }

    private func addField(of list: TaskListAppKitViewController) throws -> NSTextField {
        let add = try XCTUnwrap(WindowTestSupport.descendants(of: TaskQuickAddView.self, in: list.view).first)
        return try XCTUnwrap(WindowTestSupport.descendants(of: TaskMenuTextField.self, in: add).first)
    }

    /// Signed in with one empty list, over defaults of its own.
    private func withState(stored: [String: [Double]] = [:], _ body: (AppState, () -> AppState) throws -> Void) throws {
        let (state, remake, tearDown) = try makeStates(stored: stored)
        defer { tearDown() }
        try body(state, remake)
    }

    private func makeState() throws -> (AppState, tearDown: () -> Void) {
        let (state, _, tearDown) = try makeStates()
        return (state, tearDown)
    }

    private func makeStates(stored: [String: [Double]] = [:]) throws -> (AppState, remake: () -> AppState, tearDown: () -> Void) {
        let suiteName = "dev.crazytan.TaskMenu.tests.popoverSize.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        stored.forEach { defaults.set($1, forKey: $0) }
        func makeState() -> AppState {
            let state = AppState(
                authService: GoogleAuthService(keychain: InMemoryKeychainService()),
                // Google's own API, without tokens, would sign out on a refresh.
                api: DemoTasksAPI(),
                userDefaults: defaults,
                dueDateNotificationService: TestDueDateNotificationService()
            )
            state.isSignedIn = true
            state.hasCompletedInitialTaskLoad = true
            state.taskLists = [TaskList(id: "one", title: "One", selfLink: nil, updated: nil)]
            state.selectedListId = "one"
            return state
        }
        return (makeState(), makeState, { defaults.removePersistentDomain(forName: suiteName) })
    }
}
