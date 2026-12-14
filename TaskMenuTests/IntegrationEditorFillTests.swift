import AppKit
import XCTest
@testable import TaskMenu

/// A subtask's editor (opened from its parent's editor) fills its pane like
/// the parent's: in the window the width too, in the popover the spare
/// height goes to the notes.
@MainActor
final class IntegrationEditorFillTests: XCTestCase {
    private var isolated: IsolatedDefaults!
    private var window: NSWindow?

    override func setUp() async throws {
        isolated = IsolatedDefaults()
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
        isolated.tearDown()
        isolated = nil
    }

    private func makeList(state: AppState, inWindow: Bool) async -> TaskListAppKitViewController {
        let list = TaskListAppKitViewController(
            appState: state, pane: state.primaryPane, onOpenSettings: {}, onRequestClose: {}
        )
        list.isInResizableWindow = inWindow
        if inWindow { list.showsEditorBeside = false }
        let size = NSSize(width: inWindow ? 480 : TaskMenuMetrics.popoverWidth, height: 600)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = list
        window.setContentSize(size)
        self.window = window
        list.loadViewIfNeeded()
        window.layoutIfNeeded()
        await WindowTestSupport.settle()
        window.layoutIfNeeded()
        return list
    }

    private func openSubtask(in list: TaskListAppKitViewController, state: AppState) async throws -> TaskDetailAppKitViewController {
        let parent = try XCTUnwrap(state.primaryPane.tasks.first { $0.id == "today-review" })
        let child = try XCTUnwrap(state.primaryPane.tasks.first { $0.id == "today-review-api" })
        list.presentTaskDetail(for: parent)
        // Let the push animation finish; a second page waits for it.
        try await Task.sleep(nanoseconds: 700_000_000)
        let parentEditor = try XCTUnwrap(list.detailController, "the task editor opens")
        parentEditor.openSubtask(child)
        try await Task.sleep(nanoseconds: 700_000_000)
        window?.layoutIfNeeded()
        return try XCTUnwrap(list.subtaskDetailController)
    }

    func testASubtaskEditorFillsTheWindow() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state, inWindow: true)
        let subtask = try await openSubtask(in: list, state: state)
        XCTAssertTrue(subtask.fillsAvailableSpace)
        XCTAssertEqual(subtask.titleField.frame.width, 480 - 24, accuracy: 0.5)
    }

    func testThePopoverSubtaskEditorFillsLikeItsParent() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state, inWindow: false)
        let subtask = try await openSubtask(in: list, state: state)
        XCTAssertTrue(subtask.fillsAvailableSpace, "matches the popover's task editor")
        XCTAssertEqual(subtask.fillsAvailableSpace, list.detailController?.fillsAvailableSpace)
    }
}
