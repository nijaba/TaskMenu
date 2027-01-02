import AppKit
import XCTest
@testable import TaskMenu

/// What the popover's panes show: split, close, the editor pane following the
/// selection, role changes and the stored layout. `PopoverPanesTests` has the
/// popover's size and the panes that hide.
@MainActor
final class PopoverPaneContentTests: XCTestCase {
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

    private func showPanes(state: AppState, size: NSSize) async throws -> NSViewController {
        state.setPopoverPanesSize(size)
        state.popoverShowsPanes = true
        let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
        let window = NSWindow(contentViewController: popover)
        window.isReleasedWhenClosed = false
        windows.append(window)
        await WindowTestSupport.settle()
        window.setContentSize(popover.preferredContentSize)
        window.layoutIfNeeded()
        await WindowTestSupport.settle()
        XCTAssertEqual(popover.preferredContentSize, size)
        return popover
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
        let content = try await showPanes(state: state, size: NSSize(width: 1000, height: 600))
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
        let content = try await showPanes(state: state, size: NSSize(width: 1000, height: 600))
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
        let content = try await showPanes(state: state, size: NSSize(width: 800, height: 600))
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        let editor = try XCTUnwrap(editorPane(in: content))
        XCTAssertNil(editor.taskID)

        let task = try XCTUnwrap(state.primaryPane.tasks.first { !$0.isCompleted && $0.parent == nil })
        list.selectTasks(withIDs: [task.id])
        await settle(content)
        XCTAssertEqual(editor.taskID, task.id)
        XCTAssertNil(list.detailController, "no editor slides over the list")
    }

    /// One header row (#42): the editor pane's own row shows ×, "Edit
    /// Task" and the trash in place of "Editor", and the editor adds no header
    /// of its own under it.
    func testTheEditorPaneHeaderHoldsTheEditorControls() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let content = try await showPanes(state: state, size: NSSize(width: 800, height: 600))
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
        let title = try XCTUnwrap(
            WindowTestSupport.descendants(of: NSTextField.self, in: paneHeader).first { $0.stringValue == "Edit Task" }
        )
        XCTAssertTrue(try XCTUnwrap(detail.formatButtons).isDescendant(of: detail.view), "under the notes")
        XCTAssertTrue(try XCTUnwrap(detail.backButton).isDescendant(of: paneHeader))
        XCTAssertEqual(detail.backButton?.toolTip, "Save and close")
        XCTAssertLessThanOrEqual(title.frame.height, paneHeader.bounds.height)

        list.selectTasks(withIDs: [])
        await settle(content)
        XCTAssertNil(paneHeader.editorControls, "\"Editor\" comes back with the placeholder")
    }

    func testUndoingATickInTheEditorPaneSelectsTheRowAgain() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let content = try await showPanes(state: state, size: NSSize(width: 800, height: 600))
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        let editor = try XCTUnwrap(editorPane(in: content))
        list.selectTasks(withIDs: ["today-walk"])
        await settle(content)
        let detail = try XCTUnwrap(editor.detail)
        await WindowTestSupport.assertUndoneTickSelectsTheRow(of: detail, in: list)
        XCTAssertTrue(editor.detail === detail, "the same editor stays open")
    }

    /// × on one task, then typing in the next before the save lands.
    func testALateSaveLeavesTheNextTasksTextAlone() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let content = try await showPanes(state: state, size: NSSize(width: 800, height: 600))
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        let editor = try XCTUnwrap(editorPane(in: content))
        let open = state.primaryPane.tasks.filter { !$0.isCompleted && $0.parent == nil }
        let (first, next) = (try XCTUnwrap(open.first), try XCTUnwrap(open.dropFirst().first))
        list.selectTasks(withIDs: [first.id])
        await settle(content)
        let firstDetail = try XCTUnwrap(editor.detail)
        firstDetail.titleField.stringValue = "Saved late"

        // The save only starts once this test waits.
        firstDetail.saveAndClose()
        list.selectTasks(withIDs: [next.id])
        XCTAssertEqual(editor.taskID, next.id)
        let nextDetail = try XCTUnwrap(editor.detail)
        nextDetail.titleField.stringValue = "Half typed"
        await settle(content)

        XCTAssertEqual(state.primaryPane.tasks.first { $0.id == first.id }?.title, "Saved late")
        XCTAssertTrue(editor.detail === nextDetail, "the next task stays open")
        XCTAssertEqual(nextDetail.titleField.stringValue, "Half typed")
        XCTAssertEqual(list.selectedTaskIDs, [next.id])
    }

    func testWithoutAnEditorPaneTheListOpensTheEditorItself() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.splitWindowPane(.primary, toward: .right)
        XCTAssertTrue(state.setWindowPaneRole(WindowPaneLayout.editorPaneID, to: .list))
        XCTAssertNil(state.windowPaneLayout.editorLeaf)
        let content = try await showPanes(state: state, size: NSSize(width: 1000, height: 600))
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

    func testPickingAnotherListSavesTheEditorToItsOwnList() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let otherListID = try XCTUnwrap(state.taskLists.last?.id)
        let firstListID = try XCTUnwrap(state.primaryPane.selectedListId)
        let content = try await showPanes(state: state, size: NSSize(width: 800, height: 600))
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        let editor = try XCTUnwrap(editorPane(in: content))
        let edited = try XCTUnwrap(state.tasks.first { !$0.isCompleted && $0.parent == nil })
        list.selectTasks(withIDs: [edited.id])
        await settle(content)
        editor.detail?.titleField.stringValue = "Typed, then another list"

        await state.selectList(otherListID)
        await settle(content)
        XCTAssertNil(state.errorMessage)
        await state.selectList(firstListID)
        XCTAssertEqual(state.tasks.first { $0.id == edited.id }?.title, "Typed, then another list")
    }

    /// Someone with two lists side by side starts with list | list | editor.
    func testSideBySideBecomesTwoListPanesAndTheEditor() async throws {
        isolated.defaults.set(true, forKey: Constants.UserDefaults.sideBySideListsEnabledKey)
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        XCTAssertEqual(state.windowPaneLayout.leaves.map(\.role), [.list, .list, .editor])
    }

    func testNotesPreviewsFollowEachPanesWidth() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.windowPaneLayout = WindowPaneLayout(root: .split(WindowPaneSplit(
            axis: .horizontal,
            children: [
                .leaf(WindowPaneLeaf(paneID: .primary, role: .list)),
                .leaf(WindowPaneLeaf(paneID: .secondary, role: .list))
            ],
            fractions: [0.5, 0.5]
        )))
        let content = try await showPanes(state: state, size: NSSize(width: 1201, height: 500))
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.notesPreviewLineLimit), [3, 3])
    }

    func testThePaneMenuOffersSplitMoveRoleAndClose() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let content = try await showPanes(state: state, size: NSSize(width: 1000, height: 600))
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        let titles = list.windowMenuExtraItems().map(\.title)
        for title in ["Text Size", "Split Right", "Split Down", "Move Pane", "Show as Editor", "Close Pane"] {
            XCTAssertTrue(titles.contains(title), "missing \(title)")
        }
    }

    /// Only the role item differs: it names the other kind of pane.
    func testEveryPaneHasTheSameMenu() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let content = try await showPanes(state: state, size: NSSize(width: 1000, height: 600))
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        let header = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListHeaderView.self, in: list.view).first)
        let editor = try XCTUnwrap(content.children.compactMap { $0 as? WindowEditorPaneViewController }.first)

        let listTitles = header.overflowMenu().items.map(\.title)
        let editorTitles = editor.overflowMenu().items.map(\.title)
        XCTAssertTrue(listTitles.contains("Settings…"))
        XCTAssertTrue(listTitles.contains("Show as Editor"))
        XCTAssertEqual(editorTitles, listTitles.map { $0 == "Show as Editor" ? "Show as List" : $0 })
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
