import AppKit
import XCTest
@testable import TaskMenu

/// The resizable window's panes on screen: split, close, the editor pane
/// following the selection, role changes, the stored layout, and the one
/// list shown when the window is too small for the layout.
@MainActor
final class WindowPanesWindowTests: XCTestCase {
    private var isolated: IsolatedDefaults!
    private var controllers: [TaskWindowController] = []

    override func setUp() async throws {
        isolated = IsolatedDefaults()
    }

    override func tearDown() async throws {
        controllers.forEach { $0.window?.orderOut(nil) }
        controllers = []
        isolated.tearDown()
        isolated = nil
    }

    private func showWindow(state: AppState, size: NSSize) async throws -> NSViewController {
        let controller = TaskWindowController(
            appState: state,
            frameAutosaveName: nil,
            contentSize: NSSize(width: 320, height: 480)
        )
        controllers.append(controller)
        controller.show()
        controller.window?.setContentSize(size)
        controller.window?.layoutIfNeeded()
        await WindowTestSupport.settle()
        controller.window?.layoutIfNeeded()
        return try XCTUnwrap(controller.window?.contentViewController)
    }

    private func editorPane(in content: NSViewController) -> WindowEditorPaneViewController? {
        content.children.lazy.compactMap { $0 as? WindowEditorPaneViewController }.first
    }

    private func settle(_ content: NSViewController) async {
        content.view.window?.layoutIfNeeded()
        await WindowTestSupport.settle()
        content.view.window?.layoutIfNeeded()
    }

    func testSplitRightAddsAListPaneOnTheNextList() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let content = try await showWindow(state: state, size: NSSize(width: 1000, height: 600))
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).count, 1)

        let newID = try XCTUnwrap(state.splitWindowPane(.primary, toward: .right))
        await settle(content)

        let lists = WindowTestSupport.listControllers(in: content)
        XCTAssertEqual(lists.map(\.paneID), [.primary, newID])
        let newPane = state.listPane(for: newID)
        XCTAssertNotNil(newPane.selectedListId)
        XCTAssertNotEqual(newPane.selectedListId, state.primaryPane.selectedListId, "the list after the first one")
        XCTAssertEqual(state.activeWindowListPaneID, newID)
        XCTAssertNotNil(editorPane(in: content), "the editor stays")
    }

    func testClosingAPaneRemovesItAndForgetsItsList() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let content = try await showWindow(state: state, size: NSSize(width: 1000, height: 600))
        let newID = try XCTUnwrap(state.splitWindowPane(.primary, toward: .down))
        await settle(content)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).count, 2)

        XCTAssertTrue(state.closeWindowPane(newID))
        await settle(content)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.paneID), [.primary])
        XCTAssertNil(isolated.defaults.string(forKey: "windowPaneSelectedListId.\(newID.rawValue)"))
        XCTAssertFalse(state.closeWindowPane(.primary), "the last list stays")
    }

    func testSelectingATaskShowsItInTheEditorPane() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let content = try await showWindow(state: state, size: NSSize(width: 800, height: 600))
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        let editor = try XCTUnwrap(editorPane(in: content))
        XCTAssertNil(editor.taskID)

        let task = try XCTUnwrap(state.primaryPane.tasks.first { !$0.isCompleted && $0.parent == nil })
        list.selectTasks(withIDs: [task.id])
        await settle(content)
        XCTAssertEqual(editor.taskID, task.id)
        XCTAssertNil(list.detailController, "no editor slides over the list")
    }

    /// One header row (#42): the editor pane's own row shows View / Edit,
    /// the formatting buttons and Done in place of "Editor", and the editor
    /// adds no header of its own under it.
    func testTheEditorPaneHeaderHoldsTheEditorControls() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let content = try await showWindow(state: state, size: NSSize(width: 800, height: 600))
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        let editor = try XCTUnwrap(editorPane(in: content))
        let paneHeader = try XCTUnwrap(editor.view.firstDescendant(of: WindowEditorPaneHeaderView.self))
        XCTAssertNil(paneHeader.editorControls)

        let task = try XCTUnwrap(state.primaryPane.tasks.first { !$0.isCompleted && $0.parent == nil })
        list.selectTasks(withIDs: [task.id])
        await settle(content)
        let detail = try XCTUnwrap(editor.detail)
        let controls = try XCTUnwrap(paneHeader.editorControls)
        XCTAssertTrue(controls === detail.headerView)
        XCTAssertFalse(controls.isDescendant(of: detail.view), "no second header row in the editor")
        let modeControl = try XCTUnwrap(detail.notesModeControl)
        XCTAssertTrue(modeControl.isDescendant(of: paneHeader))
        XCTAssertTrue(try XCTUnwrap(detail.formatButtons).isDescendant(of: paneHeader))
        XCTAssertNotNil(paneHeader.firstDescendant(of: NSButton.self) { $0.title == "Done" })
        XCTAssertLessThanOrEqual(modeControl.frame.height, paneHeader.bounds.height)

        list.selectTasks(withIDs: [])
        await settle(content)
        XCTAssertNil(paneHeader.editorControls, "\"Editor\" comes back with the placeholder")
    }

    func testWithoutAnEditorPaneTheListOpensTheEditorItself() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.splitWindowPane(.primary, toward: .right)
        XCTAssertTrue(state.setWindowPaneRole(WindowPaneLayout.editorPaneID, to: .list))
        XCTAssertNil(state.windowPaneLayout.editorLeaf)
        let content = try await showWindow(state: state, size: NSSize(width: 1000, height: 600))
        XCTAssertNil(editorPane(in: content))
        let lists = WindowTestSupport.listControllers(in: content)
        XCTAssertEqual(lists.count, 3)
        XCTAssertTrue(lists.allSatisfy { $0.editorPane == nil })
    }

    func testTheLayoutIsStoredAndRestored() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let newID = try XCTUnwrap(state.splitWindowPane(.primary, toward: .down))
        state.moveWindowPane(newID, toward: .up)
        let restored = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        XCTAssertEqual(restored.windowPaneLayout, state.windowPaneLayout)
        XCTAssertEqual(restored.windowPaneLayout.leaves.first?.paneID, newID)
    }

    func testATooSmallWindowShowsOnlyTheActiveList() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let newID = try XCTUnwrap(state.splitWindowPane(.primary, toward: .right))
        let content = try await showWindow(state: state, size: NSSize(width: 500, height: 500))
        let lists = WindowTestSupport.listControllers(in: content)
        XCTAssertEqual(lists.map(\.paneID), [newID], "the pane used last")
        XCTAssertNil(editorPane(in: content))

        content.view.window?.setContentSize(NSSize(width: 1000, height: 600))
        await settle(content)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).count, 2, "the layout comes back")
        XCTAssertNotNil(editorPane(in: content))
    }

    func testThePaneMenuOffersSplitMoveRoleAndClose() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let content = try await showWindow(state: state, size: NSSize(width: 1000, height: 600))
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        let titles = list.windowMenuExtraItems().map(\.title)
        for title in ["Text Size", "Split Right", "Split Down", "Move Pane", "Show as Editor", "Close Pane"] {
            XCTAssertTrue(titles.contains(title), "missing \(title)")
        }
    }
}

private extension NSView {
    func firstDescendant<T: NSView>(of type: T.Type, where matches: (T) -> Bool = { _ in true }) -> T? {
        for subview in subviews {
            if let match = subview as? T, matches(match) { return match }
            if let match = subview.firstDescendant(of: type, where: matches) { return match }
        }
        return nil
    }
}
