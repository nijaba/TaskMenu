import AppKit
import XCTest
@testable import TaskMenu

/// The tiny tier: the header keeps only the list name, an open-task count
/// and "…"; the filter and quick-add rows go away; task rows are shorter
/// and show a due-date dot instead of the date text. Leaving tiny restores
/// everything.
@MainActor
final class TinyTierTests: XCTestCase {
    private var isolated: IsolatedDefaults!

    override func setUp() async throws {
        isolated = IsolatedDefaults()
    }

    override func tearDown() async throws {
        isolated.tearDown()
        isolated = nil
    }

    private func makeHostedList(state: AppState) -> (TaskListAppKitViewController, NSWindow) {
        let list = TaskListAppKitViewController(
            appState: state,
            pane: state.primaryPane,
            onOpenSettings: {},
            onRequestClose: {}
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 300),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = list
        list.loadViewIfNeeded()
        return (list, window)
    }

    private func isShown(_ view: NSView?) -> Bool {
        guard let view else { return false }
        return !view.isHiddenOrHasHiddenAncestor
    }

    private func field(_ label: String, in view: NSView) -> NSTextField? {
        WindowTestSupport.descendants(of: NSTextField.self, in: view).first { $0.accessibilityLabel() == label }
    }

    func testTinyKeepsOnlyTheListNameCountAndMoreActions() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (list, window) = makeHostedList(state: state)
        defer { window.orderOut(nil) }
        list.isTiny = true
        await WindowTestSupport.settle()
        let view = list.view

        XCTAssertFalse(isShown(field("Filter tasks", in: view)))
        XCTAssertFalse(isShown(field("Add a task", in: view)))
        for label in ["Refresh tasks", "Sort tasks", "Two lists side by side"] {
            XCTAssertFalse(isShown(WindowTestSupport.button(labeled: label, in: view)), label)
        }
        XCTAssertTrue(isShown(WindowTestSupport.button(labeled: "More actions", in: view)))

        let openCount = state.primaryPane.tasks.filter { !$0.isCompleted }.count
        XCTAssertGreaterThan(openCount, 0)
        let count = try XCTUnwrap(WindowTestSupport.view(identifier: "openTaskCount", in: view) as? NSTextField)
        XCTAssertTrue(isShown(count))
        XCTAssertEqual(count.stringValue, "\(openCount)")
    }

    func testLeavingTinyRestoresTheFullLayout() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (list, window) = makeHostedList(state: state)
        defer { window.orderOut(nil) }
        list.isTiny = true
        await WindowTestSupport.settle()
        list.isTiny = false
        await WindowTestSupport.settle()
        let view = list.view

        XCTAssertTrue(isShown(field("Filter tasks", in: view)))
        XCTAssertTrue(isShown(field("Add a task", in: view)))
        XCTAssertTrue(isShown(WindowTestSupport.button(labeled: "Sort tasks", in: view)))
        XCTAssertFalse(isShown(WindowTestSupport.view(identifier: "openTaskCount", in: view)))
    }

    /// The tiny header's title is smaller and the bar shorter, so the list
    /// gets the room; leaving tiny restores both.
    func testTinyHeaderIsShorterWithASmallerTitle() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (list, window) = makeHostedList(state: state)
        defer { window.orderOut(nil) }
        let header = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListHeaderView.self, in: list.view).first)
        let picker = try XCTUnwrap(WindowTestSupport.descendants(of: NSPopUpButton.self, in: header).first {
            $0.accessibilityLabel() == "Task list"
        })
        func titleSize() -> CGFloat? {
            (picker.attributedTitle.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize
        }
        XCTAssertEqual(titleSize(), 14)
        let fullHeight = header.fittingSize.height

        list.isTiny = true
        await WindowTestSupport.settle()
        XCTAssertEqual(titleSize(), 12)
        XCTAssertLessThanOrEqual(header.fittingSize.height, 30)
        XCTAssertLessThan(header.fittingSize.height, fullHeight)

        list.isTiny = false
        await WindowTestSupport.settle()
        XCTAssertEqual(titleSize(), 14)
        XCTAssertEqual(header.fittingSize.height, fullHeight)
    }

    func testTinyRowsAreShorterAndShowADueDot() throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        let today = Calendar.current.startOfDay(for: Date())
        state.tasks = [
            TaskItem(
                id: "due",
                title: "Due today",
                notes: nil,
                status: .needsAction,
                due: DateFormatting.formatGoogleTaskDueDate(today),
                selfLink: nil,
                parent: nil,
                position: nil,
                updated: nil
            )
        ]
        let content = TaskListContentView()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(content)
        content.frame = NSRect(x: 0, y: 0, width: 220, height: 300)

        content.isTiny = true
        content.render(appState: state, showCompleted: false, expandedCompletedSubtaskParentIDs: [])
        let outline = try XCTUnwrap(WindowTestSupport.descendants(of: NSOutlineView.self, in: content).first)
        XCTAssertEqual(outline.rect(ofRow: 0).height, 24)
        let row = try XCTUnwrap(outline.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let relative = DateFormatting.relativeString(from: today)
        let texts = WindowTestSupport.descendants(of: NSTextField.self, in: row).map(\.stringValue)
        XCTAssertFalse(texts.contains(relative), "\(texts)")
        let dot = try XCTUnwrap(WindowTestSupport.view(identifier: "dueDateDot", in: row))
        XCTAssertEqual(dot.accessibilityLabel(), "Scheduled \(relative)")

        content.isTiny = false
        content.render(appState: state, showCompleted: false, expandedCompletedSubtaskParentIDs: [])
        XCTAssertEqual(outline.rect(ofRow: 0).height, 34)
        let fullRow = try XCTUnwrap(outline.view(atColumn: 0, row: 0, makeIfNecessary: true))
        XCTAssertTrue(WindowTestSupport.descendants(of: NSTextField.self, in: fullRow).map(\.stringValue).contains(relative))
        XCTAssertNil(WindowTestSupport.view(identifier: "dueDateDot", in: fullRow))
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
        for isTiny in [false, true] {
            content.isTiny = isTiny
            content.render(appState: state, showCompleted: false, expandedCompletedSubtaskParentIDs: [])
            let outline = try XCTUnwrap(WindowTestSupport.descendants(of: NSOutlineView.self, in: content).first)
            let row = try XCTUnwrap(outline.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)
            func colors() -> [NSColor?] {
                let date = WindowTestSupport.view(identifier: "rowDate", in: row) as? NSTextField
                let flag = WindowTestSupport.view(identifier: "deadlineFlag", in: row) as? NSImageView
                let title = WindowTestSupport.descendants(of: NSTextField.self, in: row).first { $0.stringValue.hasPrefix("Read") }
                return (isTiny ? [] : [date?.textColor])
                    + [flag?.contentTintColor, title?.attributedStringValue.attribute(.foregroundColor, at: 10, effectiveRange: nil) as? NSColor]
            }
            let before = colors()
            XCTAssertFalse(before.contains(nil))
            XCTAssertFalse(before.contains(.alternateSelectedControlTextColor))
            row.backgroundStyle = .emphasized
            XCTAssertTrue(colors().allSatisfy { $0 == .alternateSelectedControlTextColor }, "tiny \(isTiny)")
            row.backgroundStyle = .normal
            XCTAssertEqual(colors(), before)
        }
    }

    /// A deadline is a flag; the due date's dot stays unless the deadline is
    /// close enough to take its place.
    func testTinyRowShowsAFlagForADeadline() throws {
        let cases: [(due: Int?, deadline: Int, hasDot: Bool)] = [(0, 20, true), (0, 1, false), (nil, 20, false)]
        for (due, deadline, hasDot) in cases {
            func day(_ offset: Int) throws -> Date {
                try XCTUnwrap(Calendar.current.date(byAdding: .day, value: offset, to: Date()))
            }
            let task = TaskItem(
                id: "dated",
                title: "Dated",
                notes: nil,
                status: .needsAction,
                due: try due.map { DateFormatting.formatGoogleTaskDueDate(try day($0)) },
                selfLink: nil,
                parent: nil,
                position: nil,
                updated: nil,
                deadline: TaskDeadline(date: try day(deadline))
            )
            let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
            state.tasks = [task]
            let content = TaskListContentView()
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 220, height: 300),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.contentView?.addSubview(content)
            content.frame = NSRect(x: 0, y: 0, width: 220, height: 300)
            content.isTiny = true
            content.render(appState: state, showCompleted: false, expandedCompletedSubtaskParentIDs: [])
            let outline = try XCTUnwrap(WindowTestSupport.descendants(of: NSOutlineView.self, in: content).first)
            let row = try XCTUnwrap(outline.view(atColumn: 0, row: 0, makeIfNecessary: true))
            let flag = try XCTUnwrap(WindowTestSupport.view(identifier: "deadlineFlag", in: row))
            let dot = WindowTestSupport.view(identifier: "dueDateDot", in: row)
            XCTAssertEqual(dot != nil, hasDot, "due \(String(describing: due)), deadline \(deadline)")
            XCTAssertEqual(flag.toolTip?.contains("Deadline: "), true)
            XCTAssertEqual((dot ?? flag).accessibilityLabel()?.contains("Deadline: "), true)
        }
    }
}
