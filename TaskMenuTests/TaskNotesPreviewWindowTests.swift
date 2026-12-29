import AppKit
import XCTest
@testable import TaskMenu

/// Notes previews in the resizable window: more lines as the window grows
/// (none in tiny, one in compact, two in wide, three in two lists), rows only
/// as tall as their text needs, and heights that follow the width.
@MainActor
final class TaskNotesPreviewWindowTests: XCTestCase {
    private var isolated: IsolatedDefaults!
    private var controllers: [TaskWindowController] = []

    private let longNotes = String(
        repeating: "Photos from the pharmacy, the old passport and the form printed double-sided. ",
        count: 6
    )

    override func setUp() async throws {
        isolated = IsolatedDefaults()
    }

    override func tearDown() async throws {
        controllers.forEach { $0.window?.orderOut(nil) }
        controllers = []
        isolated.tearDown()
        isolated = nil
    }

    // MARK: - Lines per tier

    func testEachTierHasItsPreviewLineLimit() {
        XCTAssertEqual(TaskLayoutTier.tiny.notesPreviewLines, 0)
        XCTAssertEqual(TaskLayoutTier.compact.notesPreviewLines, 1)
        XCTAssertEqual(TaskLayoutTier.wide.notesPreviewLines, 2)
        XCTAssertEqual(TaskLayoutTier.twoLists.notesPreviewLines, 3)
    }

    func testWindowTiersReachTheLists() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = makeController(state: state)
        controller.show()
        let content = try XCTUnwrap(controller.window?.contentViewController)

        await resize(controller, to: NSSize(width: 200, height: 300))
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.notesPreviewLineLimit), [0])

        await resize(controller, to: NSSize(width: 520, height: 500))
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.notesPreviewLineLimit), [1])

        await resize(controller, to: NSSize(width: 700, height: 500))
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.notesPreviewLineLimit), [2])

        // Panes: each list pane by its own width (two lists of 600 pt).
        state.windowPaneLayout = WindowPaneLayout(root: .split(WindowPaneSplit(
            axis: .horizontal,
            children: [
                .leaf(WindowPaneLeaf(paneID: .primary, role: .list)),
                .leaf(WindowPaneLeaf(paneID: .secondary, role: .list))
            ],
            fractions: [0.5, 0.5]
        )))
        await resize(controller, to: NSSize(width: 1201, height: 500))
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.notesPreviewLineLimit), [3, 3])
    }

    // MARK: - Questions

    /// The card is 280 pt wide; it must fit the window, never widen it.
    func testAQuestionDoesNotGrowTheTinyWindow() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = makeController(state: state)
        controller.show()
        let window = try XCTUnwrap(controller.window)
        let alerts = try XCTUnwrap(window.contentViewController as? TaskPopoverViewController).alerts
        for size in [NSSize(width: 200, height: 300), TaskWindowController.minimumContentSize] {
            await resize(controller, to: size)
            let before = window.frame.size
            alerts.present(InAppAlert(
                icon: .warning,
                title: "Delete “Everything for the trip to the mountains”?",
                message: "Its 14 tasks will be deleted.",
                buttons: [.cancel, .init(title: "Delete", role: .destructive)]
            )) { _ in }
            // The window grows in its next display pass, not in layoutIfNeeded.
            try await Task.sleep(for: .milliseconds(300))
            window.layoutIfNeeded()
            XCTAssertNotNil(alerts.current)
            XCTAssertEqual(window.frame.size, before)
            alerts.dismissCurrent()
        }
    }

    // MARK: - Measured lines

    func testShortNotesTakeOneLineWhateverTheLimit() {
        let task = makeTask(id: "1", notes: "Bring the form")
        XCTAssertEqual(TaskRowNotesPreviewLayout.lineCount(for: task, maxLines: 3, availableWidth: 300), 1)
    }

    func testLongNotesStopAtTheLimit() {
        let task = makeTask(id: "1", notes: longNotes)
        XCTAssertEqual(TaskRowNotesPreviewLayout.lineCount(for: task, maxLines: 3, availableWidth: 200), 3)
        XCTAssertEqual(TaskRowNotesPreviewLayout.lineCount(for: task, maxLines: 2, availableWidth: 200), 2)
    }

    func testWideRowsNeedFewerLines() {
        let task = makeTask(id: "1", notes: "Photos from the pharmacy, the old passport and the form.")
        XCTAssertEqual(TaskRowNotesPreviewLayout.lineCount(for: task, maxLines: 3, availableWidth: 120), 3)
        XCTAssertEqual(TaskRowNotesPreviewLayout.lineCount(for: task, maxLines: 3, availableWidth: 2000), 1)
    }

    func testWithoutAWidthTheLimitIsUsed() {
        let task = makeTask(id: "1", notes: "Bring the form")
        XCTAssertEqual(TaskRowNotesPreviewLayout.lineCount(for: task, maxLines: 2), 2)
    }

    // MARK: - Rendered rows

    func testRowHeightsFollowTheirTextAndTheWidth() throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        state.tasks = [
            makeTask(id: "long", notes: longNotes, position: "1"),
            makeTask(id: "short", notes: "Bring the form", position: "2")
        ]
        let (content, window) = makeHostedContentView(width: 360)
        content.notesPreviewLineLimit = 3
        content.render(appState: state, showCompleted: false, expandedCompletedSubtaskParentIDs: [])
        let outline = try XCTUnwrap(WindowTestSupport.descendants(of: NSOutlineView.self, in: content).first)

        XCTAssertEqual(outline.rect(ofRow: 0).height, TaskRowNotesPreviewLayout.rowHeight(previewLines: 3))
        XCTAssertEqual(outline.rect(ofRow: 1).height, TaskRowNotesPreviewLayout.rowHeight(previewLines: 1))

        window.setContentSize(NSSize(width: 3000, height: 400))
        content.frame = NSRect(x: 0, y: 0, width: 3000, height: 400)
        content.layoutSubtreeIfNeeded()

        XCTAssertLessThan(outline.rect(ofRow: 0).height, TaskRowNotesPreviewLayout.rowHeight(previewLines: 3))
    }

    func testTinyRowsShowNoPreview() throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        state.tasks = [makeTask(id: "long", notes: longNotes, position: "1")]
        let (content, _) = makeHostedContentView(width: 200)
        content.notesPreviewLineLimit = 0
        content.isTiny = true
        content.render(appState: state, showCompleted: false, expandedCompletedSubtaskParentIDs: [])
        let outline = try XCTUnwrap(WindowTestSupport.descendants(of: NSOutlineView.self, in: content).first)
        let cell = try XCTUnwrap(outline.view(atColumn: 0, row: 0, makeIfNecessary: true))

        let texts = WindowTestSupport.descendants(of: NSTextField.self, in: cell).map(\.stringValue)
        XCTAssertFalse(texts.contains { $0.hasPrefix("Photos from the pharmacy") })
    }

    // MARK: - Helpers

    private func makeController(state: AppState) -> TaskWindowController {
        let controller = TaskWindowController(
            appState: state,
            frameAutosaveName: nil,
            contentSize: NSSize(width: 320, height: 480)
        )
        controllers.append(controller)
        return controller
    }

    private func resize(_ controller: TaskWindowController, to size: NSSize) async {
        controller.window?.setContentSize(size)
        controller.window?.layoutIfNeeded()
        await WindowTestSupport.settle()
        controller.window?.layoutIfNeeded()
    }

    private func makeHostedContentView(width: CGFloat) -> (TaskListContentView, NSWindow) {
        let content = TaskListContentView()
        // The view turns its autoresizing mask off for its popover constraints;
        // here it is placed by frame, so turn it back on or the frame is lost.
        content.translatesAutoresizingMaskIntoConstraints = true
        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 400),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        host.contentView?.addSubview(content)
        content.frame = NSRect(x: 0, y: 0, width: width, height: 400)
        content.layoutSubtreeIfNeeded()
        return (content, host)
    }

    private func makeTask(id: String, notes: String?, position: String? = nil) -> TaskItem {
        TaskItem(
            id: id,
            title: "Task \(id)",
            notes: notes,
            status: .needsAction,
            due: nil,
            selfLink: nil,
            parent: nil,
            position: position,
            updated: nil
        )
    }
}
