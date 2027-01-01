import AppKit
import XCTest
@testable import TaskMenu

/// A wide popover: the list on the left and the open task beside it, following
/// the selection. With no task open the list has the whole width. Switching
/// tasks keeps what was typed.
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

    private func column(in list: TaskListAppKitViewController) -> NSView? {
        WindowTestSupport.view(identifier: "editorColumn", in: list.view)
    }

    private func listWidth(_ list: TaskListAppKitViewController) throws -> CGFloat {
        window?.layoutIfNeeded()
        return try XCTUnwrap(WindowTestSupport.descendants(of: TaskListContentView.self, in: list.view).first).frame.width
    }

    private func isShown(_ view: NSView?) -> Bool {
        guard let view else { return false }
        return !view.isHiddenOrHasHiddenAncestor
    }

    func testTheListHasTheWholeWidthUntilATaskIsOpen() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        XCTAssertFalse(isShown(column(in: list)))
        XCTAssertNil(list.embeddedDetail)
        XCTAssertEqual(try listWidth(list), 700, accuracy: 0.5)

        list.selectTasks(withIDs: ["today-review"])
        await WindowTestSupport.settle()
        let detail = try XCTUnwrap(list.embeddedDetail)
        XCTAssertEqual(detail.titleField.stringValue, "Review pull requests")
        XCTAssertTrue(isShown(column(in: list)))
        XCTAssertEqual(try listWidth(list), 350, accuracy: 0.5)
        XCTAssertEqual(list.selectedTaskIDs, ["today-review"], "the row stays selected")

        list.selectTasks(withIDs: [])
        XCTAssertFalse(isShown(column(in: list)))
        XCTAssertEqual(try listWidth(list), 700, accuracy: 0.5)
    }

    func testTheEditorSitsBesideTheListAndTakesHalfTheWidth() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        list.selectTasks(withIDs: ["today-review"])
        await WindowTestSupport.settle()
        window?.layoutIfNeeded()
        let detailView = try XCTUnwrap(list.embeddedDetail?.view)
        let listContent = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListContentView.self, in: list.view).first)
        let detailFrame = detailView.convert(detailView.bounds, to: list.view)
        let listFrame = listContent.convert(listContent.bounds, to: list.view)
        XCTAssertEqual(detailFrame.width, 350 - TaskMenuMetrics.paneDividerWidth, accuracy: 0.5)
        XCTAssertEqual(detailFrame.maxX, 700, accuracy: 0.5)
        XCTAssertEqual(listFrame.minX, 0, accuracy: 0.5)
        XCTAssertLessThanOrEqual(listFrame.maxX, detailFrame.minX)
        XCTAssertEqual(listFrame.width, 350, accuracy: 0.5)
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

    func testSeveralSelectedShowNoEditor() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        list.selectTasks(withIDs: ["today-walk", "today-invoice"])
        await WindowTestSupport.settle()
        XCTAssertNil(list.embeddedDetail)
        XCTAssertFalse(isShown(column(in: list)))
        XCTAssertEqual(try listWidth(list), 700, accuracy: 0.5)
    }

    func testCloseSavesAndGivesTheWidthBack() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        list.selectTasks(withIDs: ["today-walk"])
        await WindowTestSupport.settle()
        let detail = try XCTUnwrap(list.embeddedDetail)
        detail.titleField.stringValue = "Evening walk"
        try XCTUnwrap(detail.backButton).performClick(nil)
        await WindowTestSupport.settle()
        XCTAssertEqual(state.primaryPane.tasks.first { $0.id == "today-walk" }?.title, "Evening walk")
        XCTAssertNil(list.embeddedDetail)
        XCTAssertEqual(list.selectedTaskIDs, [])
        XCTAssertEqual(try listWidth(list), 700, accuracy: 0.5)
    }

    func testUndoingATickSelectsTheRowAgain() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        list.selectTasks(withIDs: ["today-walk"])
        await WindowTestSupport.settle()
        let detail = try XCTUnwrap(list.embeddedDetail)
        await WindowTestSupport.assertUndoneTickSelectsTheRow(of: detail, in: list)
        XCTAssertTrue(list.embeddedDetail === detail, "the same editor stays open")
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

    func testLeavingWidePutsTheEditorOverTheList() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeWideList(state: state)
        list.selectTasks(withIDs: ["today-walk"])
        await WindowTestSupport.settle()
        let editor = try XCTUnwrap(list.embeddedDetail)
        XCTAssertEqual(editor.backButton?.toolTip, "Save and close")
        list.showsEditorBeside = false
        window?.layoutIfNeeded()
        XCTAssertNil(list.embeddedDetail)
        XCTAssertTrue(list.detailController === editor)
        XCTAssertEqual(editor.backButton?.toolTip, "Save and close")
        XCTAssertEqual(editor.view.frame.width, 700, accuracy: 0.5)
        XCTAssertFalse(isShown(column(in: list)))
        XCTAssertEqual(list.selectedTaskIDs, [], "no row stays lit under the editor")
    }
}
