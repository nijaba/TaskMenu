import AppKit
import XCTest
@testable import TaskMenu

/// The question before tasks are deleted: its words, from a row's menu and
/// from the editor. `AlertCardViewTests` covers the card on the popover.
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
        func alert(_ titles: [String], subtasks: Int = 0) -> InAppAlert {
            TaskDeleteConfirmation.alert(for: titles.map(task), subtaskCount: subtasks)
        }
        XCTAssertEqual(alert(["Renew passport"]).title, "Delete “Renew passport”?")
        XCTAssertEqual(alert([" "]).title, "Delete this task?")
        XCTAssertEqual(alert(["a", "b"]).title, "Delete 2 tasks?")
        XCTAssertEqual(alert(["a"]).message, "This can't be undone.")
        XCTAssertEqual(alert(["a", "b"]).message, "This can't be undone.")
        XCTAssertEqual(alert(["a", "b"], subtasks: 1).message, "Their subtask will be deleted too. This can't be undone.")
        XCTAssertEqual(alert(["a", "b"], subtasks: 3).message, "Their 3 subtasks will be deleted too. This can't be undone.")
        XCTAssertEqual(alert(["a", "b"]).buttons, [.cancel, .init(title: "Delete", role: .destructive)])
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
        let alerts = AlertService()
        let editor = TaskDetailAppKitViewController(
            appState: state, pane: state.primaryPane, task: task, alerts: alerts, onDismiss: { dismissals += 1 }
        )
        await show(editor)
        editor.titleField.stringValue = "Typed title"

        try XCTUnwrap(editor.deleteButton).performClick(nil)
        XCTAssertEqual(alerts.current?.title, "Delete “Typed title”?")
        XCTAssertNil(state.alerts.current, "asked where the editor is, not in the popover")
        alerts.cancel()
        await WindowTestSupport.settle()
        XCTAssertEqual(dismissals, 0)
        XCTAssertEqual(editor.titleField.stringValue, "Typed title")
        XCTAssertTrue(isListed(task.id, in: state))

        try XCTUnwrap(editor.deleteButton).performClick(nil)
        let delete = try XCTUnwrap(alerts.current?.buttons.first { $0.role == .destructive })
        alerts.answer(delete)
        await WindowTestSupport.settle()
        XCTAssertEqual(dismissals, 1)
        XCTAssertFalse(isListed(task.id, in: state))
    }
}
