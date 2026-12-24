import AppKit
import XCTest
@testable import TaskMenu

/// The question before one task is deleted: from a row's menu, from the
/// editor, and as a sheet on the real menu bar popover.
@MainActor
final class TaskDeleteConfirmationTests: XCTestCase {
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

    private func show(_ controller: NSViewController) async {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 560),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        windows.append(window)
        window.layoutIfNeeded()
        await WindowTestSupport.settle()
    }

    private func isListed(_ id: String, in state: AppState) -> Bool {
        state.primaryPane.tasks.contains { $0.id == id }
    }

    func testWords() throws {
        func task(_ title: String) -> TaskItem {
            TaskItem(
                id: title, title: title, notes: nil, status: .needsAction,
                due: nil, selfLink: nil, parent: nil, position: nil, updated: nil
            )
        }
        XCTAssertEqual(TaskDeleteConfirmation.message(for: [task("Renew passport")]), "Delete “Renew passport”?")
        XCTAssertEqual(TaskDeleteConfirmation.message(for: [task(" ")]), "Delete this task?")
        XCTAssertEqual(TaskDeleteConfirmation.message(for: [task("a"), task("b")]), "Delete 2 tasks?")
        let alert = TaskDeleteConfirmation.alert(for: [task("a")])
        XCTAssertEqual(alert.informativeText, "The task and its subtasks will be deleted.")
        XCTAssertEqual(alert.buttons.map(\.title), ["Delete", "Cancel"])
        XCTAssertEqual(alert.buttons.map(\.keyEquivalent), ["\r", "\u{1b}"])
    }

    func testDeleteInTheRowMenuAsksFirst() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = TaskListAppKitViewController(
            appState: state, pane: state.primaryPane, onOpenSettings: {}, onRequestClose: {}
        )
        var asked: [String] = []
        var answer = false
        list.confirmDeletion = { tasks, completion in
            asked += tasks.map(\.id)
            completion(answer)
        }
        await show(list)
        let content = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListContentView.self, in: list.view).first)
        let delete = try XCTUnwrap(content.contextMenu(forRow: 0)?.items.last as? ClosureMenuItem)
        XCTAssertEqual(delete.title, "Delete")
        let press = { _ = NSApp.sendAction(delete.action!, to: delete.target, from: delete) }

        press()
        await WindowTestSupport.settle()
        let id = try XCTUnwrap(asked.first)
        XCTAssertTrue(isListed(id, in: state), "Cancel keeps it")

        answer = true
        press()
        await WindowTestSupport.settle()
        XCTAssertEqual(asked, [id, id])
        XCTAssertFalse(isListed(id, in: state))
    }

    func testTheEditorAsksAndCancelKeepsWhatWasTyped() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let task = try XCTUnwrap(state.primaryPane.tasks.first)
        var dismissals = 0
        let editor = TaskDetailAppKitViewController(appState: state, pane: state.primaryPane, task: task) {
            dismissals += 1
        }
        var asked: [String] = []
        var answer = false
        editor.confirmDeletion = { tasks, completion in
            asked += tasks.map(\.title)
            completion(answer)
        }
        await show(editor)
        editor.titleField.stringValue = "Typed title"

        editor.deleteTask()
        await WindowTestSupport.settle()
        XCTAssertEqual(asked, ["Typed title"])
        XCTAssertEqual(dismissals, 0)
        XCTAssertEqual(editor.titleField.stringValue, "Typed title")
        XCTAssertTrue(isListed(task.id, in: state))

        answer = true
        editor.deleteTask()
        editor.deleteTask()
        await WindowTestSupport.settle()
        XCTAssertEqual(asked.count, 2, "a second press while it closes asks nothing")
        XCTAssertEqual(dismissals, 1)
        XCTAssertFalse(isListed(task.id, in: state))
    }

    // MARK: - On the menu bar popover

    private func click(_ button: NSButton) throws {
        let window = try XCTUnwrap(button.window)
        let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )), atStart: false)
        }
    }

    private func sheet(on window: NSWindow) async throws -> NSWindow {
        for _ in 0..<40 where window.attachedSheet == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .milliseconds(400))
        return try XCTUnwrap(window.attachedSheet, "the question is a sheet on the popover")
    }

    private func button(_ title: String, in window: NSWindow) throws -> NSButton {
        let root = try XCTUnwrap(window.contentView)
        return try XCTUnwrap(WindowTestSupport.descendants(of: NSButton.self, in: root).first { $0.title == title })
    }

    func testTheQuestionWorksOnThePopover() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = StatusBarController(appState: state)
        // The status item needs a moment to get its place in the menu bar.
        for _ in 0..<40 where controller.popoverWindow == nil {
            NSApp.activate(ignoringOtherApps: true)
            controller.showPopover()
            try await Task.sleep(for: .milliseconds(100))
        }
        try await Task.sleep(for: .milliseconds(500))
        let popover = try XCTUnwrap(controller.popoverWindow, "the popover opened")
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: controller.taskViewController).first)
        let content = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListContentView.self, in: list.view).first)
        let task = try XCTUnwrap(state.primaryPane.tasks.first { !$0.isCompleted && $0.parent == nil })

        content.onDeleteTask?(task)
        try click(button("Cancel", in: try await sheet(on: popover)))
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertNil(popover.attachedSheet, "Cancel closed the question")
        XCTAssertNotNil(controller.popoverWindow, "and the popover stayed")
        XCTAssertTrue(isListed(task.id, in: state))

        content.onDeleteTask?(task)
        try click(button("Delete", in: try await sheet(on: popover)))
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertNotNil(controller.popoverWindow, "the popover stayed after Delete")
        XCTAssertFalse(isListed(task.id, in: state))

        // Closing the popover with a question open deletes nothing, and it
        // opens again as usual.
        let next = try XCTUnwrap(state.primaryPane.tasks.first { !$0.isCompleted && $0.parent == nil })
        content.onDeleteTask?(next)
        _ = try await sheet(on: popover)
        controller.closePopover()
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertNil(controller.popoverWindow, "the popover closed")
        XCTAssertTrue(isListed(next.id, in: state))
        controller.showPopover()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNotNil(controller.popoverWindow)
        XCTAssertNil(controller.popoverWindow?.attachedSheet)
        controller.closePopover()
    }
}
