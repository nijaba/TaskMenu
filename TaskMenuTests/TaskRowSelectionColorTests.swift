import AppKit
import XCTest
@testable import TaskMenu

/// What has a color of its own in a task row, on the blue of a selected row.
@MainActor
final class TaskRowSelectionColorTests: XCTestCase {
    private var isolated: IsolatedDefaults!

    override func setUp() async throws {
        isolated = IsolatedDefaults()
    }

    override func tearDown() async throws {
        isolated.tearDown()
        isolated = nil
    }

    /// Red or orange on the blue of a selected row can't be read.
    func testDatesFlagsAndLinksTurnWhiteOnASelectedRow() throws {
        func day(_ offset: Int) throws -> Date {
            try XCTUnwrap(Calendar.current.date(byAdding: .day, value: offset, to: Date()))
        }
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        state.tasks = [
            TaskItem(
                id: "late", title: "Read https://example.com", notes: "See https://example.org", status: .needsAction,
                due: DateFormatting.formatGoogleTaskDueDate(try day(-3)), selfLink: nil, parent: nil,
                position: nil, updated: nil, deadline: TaskDeadline(date: try day(-1))
            )
        ]
        let content = TaskListContentView()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.contentView?.addSubview(content)
        content.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        content.render(appState: state, showCompleted: false, expandedCompletedSubtaskParentIDs: [])
        let outline = try XCTUnwrap(WindowTestSupport.descendants(of: NSOutlineView.self, in: content).first)
        let row = try XCTUnwrap(outline.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)
        func colors() -> [NSColor?] {
            let date = WindowTestSupport.view(identifier: "rowDate", in: row) as? NSTextField
            let flag = WindowTestSupport.view(identifier: "deadlineFlag", in: row) as? NSImageView
            let title = WindowTestSupport.descendants(of: NSTextField.self, in: row).first { $0.stringValue.hasPrefix("Read") }
            return [
                date?.textColor,
                flag?.contentTintColor,
                title?.attributedStringValue.attribute(.foregroundColor, at: 10, effectiveRange: nil) as? NSColor
            ]
        }
        let before = colors()
        XCTAssertFalse(before.contains(nil))
        XCTAssertFalse(before.contains(.alternateSelectedControlTextColor))
        row.backgroundStyle = .emphasized
        XCTAssertTrue(colors().allSatisfy { $0 == .alternateSelectedControlTextColor })
        row.backgroundStyle = .normal
        XCTAssertEqual(colors(), before)
    }
}
