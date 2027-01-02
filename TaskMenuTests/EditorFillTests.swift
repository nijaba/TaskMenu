import AppKit
import XCTest
@testable import TaskMenu

/// The task editor fills its space: fields span the width, subtasks show every
/// row that fits once notes have about eight lines, and notes take the rest.
/// Beside the list, a draggable divider splits list and editor, half by
/// default, and the split is remembered.
@MainActor
final class EditorFillTests: XCTestCase {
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

    private func task(_ id: String, notes: String? = nil, parent: String? = nil, position: Int = 0) -> TaskItem {
        TaskItem(
            id: id,
            title: "Task \(id)",
            notes: notes,
            status: .needsAction,
            due: nil,
            selfLink: nil,
            parent: parent,
            position: parent == nil ? nil : String(format: "%020d", position),
            updated: nil
        )
    }

    /// A parent with `subtaskCount` subtasks, edited in a window of `size`.
    private func hostEditor(
        subtaskCount: Int,
        size: NSSize,
        fills: Bool,
        notes: String? = nil
    ) async -> TaskDetailAppKitViewController {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        let parent = task("parent", notes: notes)
        state.tasks = [parent] + (0..<subtaskCount).map { task("child-\($0)", parent: "parent", position: $0) }
        let controller = TaskDetailAppKitViewController(appState: state, task: parent, onDismiss: {})
        controller.fillsAvailableSpace = fills
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = controller
        window.setContentSize(size)
        self.window = window
        window.layoutIfNeeded()
        await WindowTestSupport.settle()
        window.layoutIfNeeded()
        return controller
    }

    private let rowHeight: CGFloat = 32

    // MARK: - The editor's own layout

    func testTheFixedEditorKeepsThePopoverLayout() async throws {
        let detail = await hostEditor(subtaskCount: 2, size: NSSize(width: 600, height: 800), fills: false)
        try WindowTestSupport.assertTitleRow(of: detail, spans: TaskMenuMetrics.popoverWidth - 24)
        let notes = try XCTUnwrap(detail.notesScrollView)
        XCTAssertEqual(notes.frame.height, 62, accuracy: 0.5)
    }

    func testTheWindowEditorSpansTheWidth() async throws {
        let detail = await hostEditor(subtaskCount: 2, size: NSSize(width: 600, height: 700), fills: true)
        XCTAssertEqual(detail.view.frame.width, 600, accuracy: 0.5)
        try WindowTestSupport.assertTitleRow(of: detail, spans: 600 - 24)
        let notes = try XCTUnwrap(detail.notesScrollView)
        XCTAssertEqual(notes.frame.width, 600 - 24, accuracy: 0.5)
        XCTAssertEqual(detail.subtaskScrollView.frame.width, 600 - 24, accuracy: 0.5)
        let firstRow = try XCTUnwrap(detail.subtaskListStack.arrangedSubviews.first)
        XCTAssertEqual(firstRow.frame.width, detail.subtaskScrollView.contentSize.width, accuracy: 0.5)
    }

    func testNotesTakeTheSpareHeight() async throws {
        let short = await hostEditor(subtaskCount: 2, size: NSSize(width: 500, height: 600), fills: true)
        let shortNotes = try XCTUnwrap(short.notesScrollView).frame.height
        window?.orderOut(nil)
        let tall = await hostEditor(subtaskCount: 2, size: NSSize(width: 500, height: 900), fills: true)
        let tallNotes = try XCTUnwrap(tall.notesScrollView).frame.height
        XCTAssertGreaterThan(shortNotes, 140)
        XCTAssertEqual(tallNotes - shortNotes, 300, accuracy: 1, "every extra point of height goes to the notes")
        // The add row plus both subtasks, no scrolling.
        XCTAssertEqual(tall.subtaskScrollView.frame.height, 3 * rowHeight, accuracy: 0.5)
    }

    func testSubtasksShowEveryRowWhenThereIsRoom() async throws {
        let detail = await hostEditor(subtaskCount: 10, size: NSSize(width: 500, height: 1000), fills: true)
        XCTAssertEqual(detail.subtaskScrollView.frame.height, 11 * rowHeight, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(detail.notesScrollView).frame.height, 140 - 0.5)
    }

    func testNotesKeepEightLinesBeforeSubtasksGrowPastFiveRows() async throws {
        let detail = await hostEditor(subtaskCount: 10, size: NSSize(width: 500, height: 640), fills: true)
        let notes = try XCTUnwrap(detail.notesScrollView).frame.height
        let subtasks = detail.subtaskScrollView.frame.height
        XCTAssertEqual(notes, 140, accuracy: 1, "notes stop at eight lines while subtasks still want room")
        XCTAssertGreaterThan(subtasks, 5 * rowHeight)
        XCTAssertLessThan(subtasks, 11 * rowHeight)
    }

    // MARK: - Long notes

    private let longNotes = (1...30).map { "Line \($0)" }.joined(separator: "\n")

    private func hostLongNotes(subtaskCount: Int) async -> TaskDetailAppKitViewController {
        await hostEditor(
            subtaskCount: subtaskCount, size: NSSize(width: 500, height: 720), fills: true, notes: longNotes
        )
    }

    func testShowMoreGivesLongNotesTheSubtasksRoom() async throws {
        let detail = await hostLongNotes(subtaskCount: 12)
        let notes = try XCTUnwrap(detail.notesScrollView)
        XCTAssertTrue(detail.notesAreCut)
        XCTAssertEqual(notes.frame.height, 140, accuracy: 1)
        XCTAssertFalse(notes.hasVerticalScroller)

        detail.showMoreView.button.performClick(nil)
        window?.layoutIfNeeded()

        XCTAssertFalse(detail.notesAreCut)
        XCTAssertTrue(notes.hasVerticalScroller)
        XCTAssertEqual(detail.notesMode, .view, "still formatted")
        XCTAssertEqual(detail.subtaskScrollView.frame.height, 6 * rowHeight, accuracy: 0.5)
        XCTAssertGreaterThan(notes.frame.height, 200)
        XCTAssertEqual(detail.view.frame.height, 720, accuracy: 0.5)
    }

    func testAClickInCutNotesOpensThemForTyping() async throws {
        let detail = await hostLongNotes(subtaskCount: 12)
        detail.notesTextView.finishClick(at: 0, distance: 0)
        window?.layoutIfNeeded()
        XCTAssertEqual(detail.notesMode, .edit)
        XCTAssertFalse(detail.notesAreCut)
        XCTAssertTrue(detail.notesAreOpen)
        XCTAssertTrue(window?.firstResponder === detail.notesTextView)

        detail.setNotesMode(.view, focus: false)
        window?.layoutIfNeeded()
        XCTAssertFalse(detail.notesAreCut, "open until the editor closes")
    }

    func testNotesAreOnlyCutForManySubtasks() async throws {
        let few = await hostLongNotes(subtaskCount: 5)
        XCTAssertFalse(few.notesAreCut)
        window?.orderOut(nil)
        let short = await hostEditor(
            subtaskCount: 12, size: NSSize(width: 500, height: 720), fills: true, notes: "One line"
        )
        XCTAssertFalse(short.notesAreCut)
        short.setNotesMode(.edit, focus: true)
        XCTAssertFalse(short.notesAreOpen, "short notes take no room from the subtasks")
    }

    // MARK: - Hosted by the list

    private func makeList(
        state: AppState,
        size: NSSize,
        wide: Bool
    ) async -> TaskListAppKitViewController {
        let list = TaskListAppKitViewController(
            appState: state,
            pane: state.primaryPane,
            onOpenSettings: {},
            onRequestClose: {}
        )
        list.showsEditorBeside = wide
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = list
        window.setContentSize(size)
        self.window = window
        list.loadViewIfNeeded()
        window.layoutIfNeeded()
        await WindowTestSupport.settle()
        window.layoutIfNeeded()
        return list
    }

    func testThePushedEditorFillsACompactWindow() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state, size: NSSize(width: 480, height: 600), wide: false)
        let review = try XCTUnwrap(state.primaryPane.tasks.first { $0.id == "today-review" })
        list.presentTaskDetail(for: review)
        await WindowTestSupport.settle()
        window?.layoutIfNeeded()
        let detail = try XCTUnwrap(list.detailController)
        XCTAssertTrue(detail.fillsAvailableSpace)
        try WindowTestSupport.assertTitleRow(of: detail, spans: 480 - 24)
        XCTAssertGreaterThan(try XCTUnwrap(detail.notesScrollView).frame.height, 62)
    }

    func testThePopoverListPushesAFillingEditor() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = TaskListAppKitViewController(
            appState: state,
            pane: state.primaryPane,
            onOpenSettings: {},
            onRequestClose: {}
        )
        list.loadViewIfNeeded()
        let review = try XCTUnwrap(state.primaryPane.tasks.first { $0.id == "today-review" })
        list.presentTaskDetail(for: review)
        XCTAssertEqual(list.detailController?.fillsAvailableSpace, true, "the popover's spare height goes to the notes too")
    }

    func testInThePopoverTheNotesTakeTheSpareHeight() async throws {
        // The popover's width and a typical popover height.
        let detail = await hostEditor(subtaskCount: 0, size: NSSize(width: TaskMenuMetrics.popoverWidth, height: 520), fills: true)
        try WindowTestSupport.assertTitleRow(of: detail, spans: TaskMenuMetrics.popoverWidth - 24)
        XCTAssertEqual(detail.view.frame.height, 520, accuracy: 0.5, "the editor never resizes the popover")
        XCTAssertGreaterThan(try XCTUnwrap(detail.notesScrollView).frame.height, 140)
    }

    func testTheWideEditorTakesHalfTheWindowByDefault() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state, size: NSSize(width: 1000, height: 600), wide: true)
        list.selectTasks(withIDs: ["today-review"])
        await WindowTestSupport.settle()
        window?.layoutIfNeeded()
        let detail = try XCTUnwrap(list.embeddedDetail)
        let detailFrame = detail.view.convert(detail.view.bounds, to: list.view)
        XCTAssertEqual(detailFrame.maxX, 1000, accuracy: 0.5)
        XCTAssertEqual(detailFrame.width, 500 - TaskMenuMetrics.paneDividerWidth, accuracy: 0.5)
        try WindowTestSupport.assertTitleRow(of: detail, spans: detailFrame.width - 24)
        let listContent = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListContentView.self, in: list.view).first)
        XCTAssertEqual(listContent.convert(listContent.bounds, to: list.view).width, 500, accuracy: 0.5)
    }

    func testTheWideEditorNeverGoesUnderThePopoverWidth() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state, size: NSSize(width: 580, height: 600), wide: true)
        list.selectTasks(withIDs: ["today-review"])
        await WindowTestSupport.settle()
        XCTAssertEqual(list.editorColumnWidth, TaskMenuMetrics.popoverWidth + TaskMenuMetrics.paneDividerWidth, accuracy: 0.5)
    }

    func testDraggingTheDividerResizesAndIsRemembered() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state, size: NSSize(width: 1000, height: 600), wide: true)
        list.selectTasks(withIDs: ["today-review"])
        await WindowTestSupport.settle()
        list.setEditorFraction(0.7)
        window?.layoutIfNeeded()
        XCTAssertEqual(list.editorColumnWidth, 700, accuracy: 0.5)
        let listContent = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListContentView.self, in: list.view).first)
        XCTAssertEqual(listContent.frame.width, 300, accuracy: 0.5)

        let relaunched = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        XCTAssertEqual(relaunched.windowEditorFraction, 0.7, accuracy: 0.001)
    }

    func testTheDividerLeavesTheListAUsableWidth() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state, size: NSSize(width: 1000, height: 600), wide: true)
        list.selectTasks(withIDs: ["today-review"])
        await WindowTestSupport.settle()
        list.setEditorFraction(0.95)
        window?.layoutIfNeeded()
        XCTAssertEqual(list.editorColumnWidth, 1000 - 240, accuracy: 0.5)
        XCTAssertEqual(state.windowEditorFraction, 0.76, accuracy: 0.001, "the stored split is the one shown")
    }

    func testTheSplitFollowsTheWindowWidth() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state, size: NSSize(width: 1000, height: 600), wide: true)
        list.selectTasks(withIDs: ["today-review"])
        await WindowTestSupport.settle()
        window?.setContentSize(NSSize(width: 1200, height: 600))
        window?.layoutIfNeeded()
        await WindowTestSupport.settle()
        window?.layoutIfNeeded()
        XCTAssertEqual(list.editorColumnWidth, 600, accuracy: 0.5)
    }

    func testEditorColumnWidthClamps() {
        typealias List = TaskListAppKitViewController
        XCTAssertEqual(List.editorColumnWidth(forContainerWidth: 1000, fraction: 0.5), 500)
        XCTAssertEqual(List.editorColumnWidth(forContainerWidth: 600, fraction: 0.5), List.minimumEditorColumnWidth)
        XCTAssertEqual(List.editorColumnWidth(forContainerWidth: 1000, fraction: 0.1), List.minimumEditorColumnWidth)
        XCTAssertEqual(List.editorColumnWidth(forContainerWidth: 1000, fraction: 0.9), 760)
        // Narrower than both minimums: the editor keeps its width.
        XCTAssertEqual(List.editorColumnWidth(forContainerWidth: 500, fraction: 0.5), List.minimumEditorColumnWidth)
    }

    func testTheDividerIsOnlyShownBesideTheEditor() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let list = await makeList(state: state, size: NSSize(width: 1000, height: 600), wide: true)
        let divider = try XCTUnwrap(WindowTestSupport.view(identifier: "editorDivider", in: list.view))
        XCTAssertTrue(divider.isHidden, "no task is open")
        list.selectTasks(withIDs: ["today-review"])
        await WindowTestSupport.settle()
        XCTAssertFalse(divider.isHidden)
        list.showsEditorBeside = false
        XCTAssertTrue(divider.isHidden)
    }
}
