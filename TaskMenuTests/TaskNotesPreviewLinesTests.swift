import AppKit
import XCTest
@testable import TaskMenu

/// Notes previews of several lines: rows only as tall as their text needs, and
/// heights that follow the width.
@MainActor
final class TaskNotesPreviewLinesTests: XCTestCase {
    private var isolated: IsolatedDefaults!

    private let longNotes = String(
        repeating: "Photos from the pharmacy, the old passport and the form printed double-sided. ",
        count: 6
    )

    override func setUp() async throws {
        isolated = IsolatedDefaults()
    }

    override func tearDown() async throws {
        isolated.tearDown()
        isolated = nil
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

    // MARK: - Helpers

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
