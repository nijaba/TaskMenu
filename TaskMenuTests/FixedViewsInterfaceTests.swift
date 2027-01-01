import AppKit
import XCTest
@testable import TaskMenu

/// Today, Scheduled, All and Completed on the Mac's screen: the picker's rows
/// and numbers, the headings, and what a view hides.
@MainActor
final class FixedViewsInterfaceTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var window: NSWindow?

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.fixedviewsinterface.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    private func task(
        _ id: String, dueIn days: Int? = nil, isCompleted: Bool = false, parent: String? = nil, position: String? = nil
    ) -> TaskItem {
        let due = days.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: Date()) }
        return TaskItem(
            id: id, title: id, notes: nil, status: isCompleted ? .completed : .needsAction,
            due: due.map { DateFormatting.formatGoogleTaskDueDate($0) },
            selfLink: nil, parent: parent, position: position, updated: nil
        )
    }

    /// The list page of two accounts that both have a list named "My Tasks".
    private func makePage(showing view: FixedView? = nil, finished: Int = 0) async -> (AppState, TaskListAppKitViewController) {
        let apiA = AccountFakeTasksAPI(
            lists: [D.list("a1", "My Tasks"), D.list("a2", "Errands")],
            tasksByListID: [
                "a1": [task("a1-today", dueIn: 0), task("a1-undated"), task("a1-done", isCompleted: true)]
                    + (0..<finished).map { task("done-\($0)", isCompleted: true) },
                "a2": [
                    task("a2-late", dueIn: -3), task("a2-parent", dueIn: 0), task("a2-hidden", parent: "a2-parent"),
                ],
            ]
        )
        let apiB = AccountFakeTasksAPI(lists: [D.list("b1", "My Tasks")], tasksByListID: ["b1": [task("b1-today", dueIn: 0)]])
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: apiA,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            menuBarCountRefreshInterval: .seconds(300),
            accountProvider: FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA),
            accountSessions: [
                GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: apiA),
                GoogleAccountSession(accountID: D.accountB, email: D.emailB, api: apiB),
            ]
        )
        state.isSignedIn = true
        await state.loadTaskLists()
        if let view { await state.selectView(view.id) }
        let page = TaskListAppKitViewController(appState: state, pane: state.primaryPane, onOpenSettings: {}, onRequestClose: {})
        page.showsEditorBeside = false
        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 600), styleMask: [.titled, .resizable],
            backing: .buffered, defer: false
        )
        host.isReleasedWhenClosed = false
        host.contentViewController = page
        window = host
        page.loadViewIfNeeded()
        host.layoutIfNeeded()
        await WindowTestSupport.settle()
        return (state, page)
    }

    private func outline(_ page: TaskListAppKitViewController) throws -> TaskListOutlineView {
        try XCTUnwrap(WindowTestSupport.descendants(of: TaskListOutlineView.self, in: page.view).first)
    }

    /// Every row's text, top to bottom.
    private func rowTexts(_ page: TaskListAppKitViewController) throws -> [[String]] {
        let outline = try outline(page)
        return (0..<outline.numberOfRows).map { row in
            outline.view(atColumn: 0, row: row, makeIfNecessary: true)
                .map { WindowTestSupport.descendants(of: NSTextField.self, in: $0).map(\.stringValue) } ?? []
        }
    }

    private func picker(_ page: TaskListAppKitViewController) throws -> ListPickerButton {
        try XCTUnwrap(WindowTestSupport.descendants(of: ListPickerButton.self, in: page.view).first)
    }

    func testThePickerStartsWithTheViewsAndTheirCounts() async throws {
        // A view has no number until each of its lists was fetched, as All does.
        let (_, page) = await makePage(showing: .all)
        let menu = try XCTUnwrap(picker(page).menu)
        menu.delegate?.menuNeedsUpdate?(menu)

        XCTAssertEqual(menu.items.prefix(4).map(\.title), ["Today", "Scheduled", "All", "Completed"])
        XCTAssertTrue(menu.items.prefix(4).allSatisfy { $0.image != nil })
        XCTAssertTrue(menu.items[4].isSeparatorItem)
        XCTAssertEqual(menu.items[5].title, "Saved Views")
        XCTAssertEqual(menu.items.prefix(4).map { $0.badge?.itemCount }, [4, 4, 6, nil])
    }

    func testChoosingAViewShowsItAndHidesWhatIsForLists() async throws {
        let (state, page) = await makePage()
        let menu = try XCTUnwrap(picker(page).menu)
        menu.performActionForItem(at: 0)
        await WindowTestSupport.settle()

        XCTAssertEqual(state.fixedView(in: state.primaryPane), .today)
        let shown = try XCTUnwrap(picker(page).menu)
        XCTAssertEqual(shown.items[0].state, .on)
        XCTAssertEqual(try picker(page).selectedItem?.title, "Today")
        for title in ["Rename List…", "Delete List…", "Edit View…", "Delete View…"] {
            XCTAssertFalse(shown.items.contains { $0.title == title }, title)
        }
        let sort = WindowTestSupport.descendants(of: TaskMenuActionButton.self, in: page.view)
            .first { $0.accessibilityLabel() == "Sort tasks" }
        XCTAssertEqual(sort?.isHiddenOrHasHiddenAncestor, true)
        XCTAssertFalse(page.isQuickAddHidden)
    }

    /// Lists that arrive while the picker is open rebuild it behind the menu on
    /// screen, whose items must still count and choose their view.
    func testTheOpenPickerStillWorksAfterARebuild() async throws {
        let (state, page) = await makePage()
        let open = try XCTUnwrap(picker(page).menu)
        await state.selectView(FixedView.all.id)
        await WindowTestSupport.settle()
        XCTAssertFalse(try picker(page).menu === open, "rebuilt")

        open.delegate?.menuWillOpen?(open)
        await WindowTestSupport.settle()
        XCTAssertEqual(open.items.prefix(4).map { $0.badge?.itemCount }, [4, 4, 6, nil])

        open.performActionForItem(at: 0)
        await WindowTestSupport.settle()
        XCTAssertEqual(state.fixedView(in: state.primaryPane), .today)
    }

    /// The items above the chosen one would be out of sight under the menu bar.
    func testThePickerOpensBelowItsButton() async throws {
        let (_, page) = await makePage()
        let button = try picker(page)
        var opened: NSPoint?
        button.popUpMenu = { _, point, _ in opened = point }
        button.performClick(nil)
        XCTAssertEqual(opened?.y, button.isFlipped ? button.bounds.maxY + 4 : button.bounds.minY - 4)
    }

    func testTodayHasDaysAsHeadingsAndNamesEachTasksList() async throws {
        let (_, page) = await makePage(showing: .today)
        let rows = try rowTexts(page)

        XCTAssertEqual(rows.count, 6)
        XCTAssertEqual(rows[0], ["Overdue"])
        XCTAssertEqual(rows[1].prefix(2), ["a2-late", "Errands"])
        XCTAssertEqual(rows[1].count, 3, "late by how much")
        XCTAssertEqual(rows[2], ["Today"])
        // The heading says the date.
        XCTAssertEqual(Set(rows[3...5].map { $0.joined(separator: "|") }), [
            "a1-today|My Tasks · \(D.emailA)", "a2-parent|Errands", "b1-today|My Tasks · \(D.emailB)",
        ])
        XCTAssertFalse(try outline(page).delegate?.outlineView?(outline(page), shouldSelectItem: XCTUnwrap(outline(page).item(atRow: 0))) ?? true)
    }

    func testAllIsGroupedByList() async throws {
        let (_, page) = await makePage(showing: .all)
        let rows = try rowTexts(page).compactMap(\.first)
        XCTAssertEqual(rows, [
            "My Tasks · \(D.emailA)", "a1-today", "a1-undated",
            "Errands", "a2-late", "a2-parent", "a2-hidden",
            "My Tasks · \(D.emailB)", "b1-today",
        ])
    }

    func testCompletedHasNoHeadingsAndNoAddField() async throws {
        let (_, page) = await makePage(showing: .completed)
        XCTAssertEqual(try rowTexts(page).compactMap(\.first), ["a1-done"])
        XCTAssertTrue(page.isQuickAddHidden)
        let item = NSMenuItem(title: "", action: #selector(TaskListAppKitViewController.focusQuickAdd(_:)), keyEquivalent: "")
        XCTAssertFalse(page.validateMenuItem(item))
    }

    func testShowOlderAddsTwoHundredUntilThePopoverCloses() async throws {
        let (_, page) = await makePage(showing: .completed, finished: 450)
        let outline = try outline(page)
        func showOlder() -> NSButton? {
            outline.view(atColumn: 0, row: outline.numberOfRows - 1, makeIfNecessary: true)
                .flatMap { WindowTestSupport.descendants(of: NSButton.self, in: $0).first { $0.title == "Show Older" } }
        }
        XCTAssertEqual(outline.numberOfRows, 201)
        try XCTUnwrap(showOlder()).performClick(nil)
        XCTAssertEqual(outline.numberOfRows, 401)
        try XCTUnwrap(showOlder()).performClick(nil)
        XCTAssertEqual(outline.numberOfRows, 451)
        XCTAssertNil(showOlder(), "all of them are there")
        page.viewDidDisappear()
        XCTAssertEqual(outline.numberOfRows, 201)
    }

    func testTheEditorShowsSubtasksTheViewHides() async throws {
        let (state, page) = await makePage(showing: .today)
        XCTAssertFalse(state.tasks.contains { $0.id == "a2-hidden" })
        let editor = TaskDetailAppKitViewController(
            appState: state, pane: state.primaryPane, task: try XCTUnwrap(state.tasks.first { $0.id == "a2-parent" })
        ) {}
        editor.loadViewIfNeeded()
        let texts = WindowTestSupport.descendants(of: NSTextField.self, in: editor.view).map(\.stringValue)
            + WindowTestSupport.descendants(of: NSButton.self, in: editor.view).map(\.title)
        XCTAssertTrue(texts.contains("a2-hidden"))
        _ = page
    }

    /// A pinned popover stays open overnight, with nothing to draw it again.
    func testAListNamesTheNewDayAtMidnight() async throws {
        let zone = NSTimeZone.default
        defer { NSTimeZone.default = zone }
        // Starts where it is past 22:00 and goes two hours east, which is the
        // next day. Counted from this Mac's own zone, midnight can be further
        // away than time zones go (18 hours from GMT).
        let hourInGMT = Int(Date().timeIntervalSince1970) / 3600 % 24
        let offset = hourInGMT < 10 ? -2 - hourInGMT : 22 - hourInGMT
        NSTimeZone.default = try XCTUnwrap(TimeZone(secondsFromGMT: offset * 3600))
        let (_, page) = await makePage()
        XCTAssertTrue(try rowTexts(page).contains { $0.contains("Today") })
        NSTimeZone.default = try XCTUnwrap(TimeZone(secondsFromGMT: (offset + 2) * 3600))

        NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)

        for _ in 0..<80 where try rowTexts(page).contains(where: { $0.contains("Today") }) {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(try rowTexts(page).contains { $0.contains("Today") })
    }
}
