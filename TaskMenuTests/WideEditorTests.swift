import AppKit
import XCTest
@testable import TaskMenu

/// The wide tier: the list on the left and the task editor beside it,
/// following the selection, with a quiet placeholder when no single task is
/// selected. Switching tasks keeps what was typed.
@MainActor
final class WideEditorTests: XCTestCase {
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

    private func makeWideList(state: AppState) async -> TaskListAppKitViewController {
        let list = TaskListAppKitViewController(
            appState: state,
            pane: state.primaryPane,
            onOpenSettings: {},
            onRequestClose: {}
        )
        list.isInResizableWindow = true
        list.showsEditorBeside = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 500),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = list
        window.setContentSize(NSSize(width: 700, height: 500))
        self.window = window
        list.loadViewIfNeeded()
        window.layoutIfNeeded()
        await WindowTestSupport.settle()
        return list
    }

    private func placeholder(in list: TaskListAppKitViewController) -> NSView? {
        WindowTestSupport.view(identifier: "editorPlaceholder", in: list.view)
    }

    private func isShown(_ view: NSView?) -> Bool {
        guard let view else { return false }
        return !view.isHiddenOrHasHiddenAncestor
    }

    func testThePlaceholderShowsUntilATaskIsSelected() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        XCTAssertTrue(isShown(placeholder(in: list)))
        XCTAssertNil(list.embeddedDetail)

        list.selectTasks(withIDs: ["today-review"])
        await WindowTestSupport.settle()
        let detail = try XCTUnwrap(list.embeddedDetail)
        XCTAssertEqual(detail.titleField.stringValue, "Review the pull request queue")
        XCTAssertFalse(isShown(placeholder(in: list)))
        XCTAssertEqual(list.selectedTaskIDs, ["today-review"], "the row stays selected")
    }

    func testTheEditorSitsBesideTheListAtItsUsualWidth() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        list.selectTasks(withIDs: ["today-review"])
        await WindowTestSupport.settle()
        window?.layoutIfNeeded()
        let detailView = try XCTUnwrap(list.embeddedDetail?.view)
        let listContent = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListContentView.self, in: list.view).first)
        let detailFrame = detailView.convert(detailView.bounds, to: list.view)
        let listFrame = listContent.convert(listContent.bounds, to: list.view)
        XCTAssertEqual(detailFrame.width, TaskMenuMetrics.popoverWidth, accuracy: 0.5)
        XCTAssertEqual(detailFrame.maxX, 700, accuracy: 0.5)
        XCTAssertEqual(listFrame.minX, 0, accuracy: 0.5)
        XCTAssertLessThanOrEqual(listFrame.maxX, detailFrame.minX)
        XCTAssertEqual(listFrame.width, 700 - TaskMenuMetrics.popoverWidth - 1, accuracy: 0.5)
    }

    func testSwitchingTasksSavesWhatWasTyped() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        list.selectTasks(withIDs: ["today-review"])
        await WindowTestSupport.settle()
        try XCTUnwrap(list.embeddedDetail).titleField.stringValue = "Review PRs"

        list.selectTasks(withIDs: ["today-walk"])
        await WindowTestSupport.settle()
        XCTAssertEqual(state.primaryPane.tasks.first { $0.id == "today-review" }?.title, "Review PRs")
        XCTAssertEqual(list.embeddedDetail?.titleField.stringValue, "Afternoon walk")
    }

    func testSeveralSelectedShowThePlaceholderWithTheCount() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        list.selectTasks(withIDs: ["today-walk", "today-invoice"])
        await WindowTestSupport.settle()
        XCTAssertNil(list.embeddedDetail)
        let placeholder = try XCTUnwrap(placeholder(in: list))
        XCTAssertTrue(isShown(placeholder))
        let texts = WindowTestSupport.descendants(of: NSTextField.self, in: placeholder).map(\.stringValue)
        XCTAssertTrue(texts.contains("2 tasks selected"), "\(texts)")
    }

    func testDoneSavesAndReturnsToThePlaceholder() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        list.selectTasks(withIDs: ["today-walk"])
        await WindowTestSupport.settle()
        let detail = try XCTUnwrap(list.embeddedDetail)
        detail.titleField.stringValue = "Evening walk"
        try XCTUnwrap(WindowTestSupport.descendants(of: NSButton.self, in: detail.view).first { $0.title == "Done" }).performClick(nil)
        await WindowTestSupport.settle()
        XCTAssertEqual(state.primaryPane.tasks.first { $0.id == "today-walk" }?.title, "Evening walk")
        XCTAssertNil(list.embeddedDetail)
        XCTAssertEqual(list.selectedTaskIDs, [])
        XCTAssertTrue(isShown(placeholder(in: list)))
    }

    func testReturnFocusesTheEditorTitle() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        list.selectTasks(withIDs: ["today-walk"])
        await WindowTestSupport.settle()
        let outline = try XCTUnwrap(WindowTestSupport.descendants(of: NSOutlineView.self, in: list.view).first)
        window?.makeFirstResponder(outline)
        let returnKey = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        outline.keyDown(with: returnKey)
        await WindowTestSupport.settle()
        let detail = try XCTUnwrap(list.embeddedDetail)
        let editor = window?.firstResponder as? NSTextView
        XCTAssertTrue(editor?.delegate === detail.titleField, "first responder: \(String(describing: window?.firstResponder))")
        XCTAssertEqual(list.selectedTaskIDs, ["today-walk"])
    }

    func testLeavingWideTakesTheEditorAway() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        list.selectTasks(withIDs: ["today-walk"])
        await WindowTestSupport.settle()
        list.showsEditorBeside = false
        await WindowTestSupport.settle()
        XCTAssertNil(list.embeddedDetail)
        XCTAssertFalse(isShown(placeholder(in: list)))
        let listContent = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListContentView.self, in: list.view).first)
        window?.layoutIfNeeded()
        XCTAssertEqual(listContent.frame.width, 700, accuracy: 0.5)
    }
}
