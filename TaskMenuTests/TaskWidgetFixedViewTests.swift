import XCTest
@testable import TaskMenu

/// Today, Scheduled and All in a widget: found without the app sharing them,
/// over every account's lists, by the app's own rules.
final class TaskWidgetFixedViewTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }
    /// 15 January 2027, 08:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func task(_ id: String, day: Int? = nil, month: Int = 1, year: Int = 2027, parent: String? = nil) -> TaskWidgetTaskSnapshot {
        TaskWidgetTaskSnapshot(
            id: id, title: id, due: day.map { String(format: "%04d-%02d-%02dT00:00:00.000Z", year, month, $0) },
            parent: parent, position: "1"
        )
    }

    private var snapshot: TaskWidgetSnapshot {
        TaskWidgetSnapshot(
            generatedAt: now, authentication: .signedIn, defaultListID: "home",
            lists: [
                TaskWidgetListSnapshot(
                    id: "home", title: "My Tasks", refreshedAt: now,
                    tasks: [task("today", day: 15), task("undated"), task("sub-late", day: 12, parent: "undated")], accountID: "a"
                ),
                TaskWidgetListSnapshot(
                    id: "work", title: "My Tasks", refreshedAt: now,
                    tasks: [task("yesterday", day: 14), task("later", day: 20)], accountID: "b"
                ),
                TaskWidgetListSnapshot(id: "food", title: "Groceries", refreshedAt: now, tasks: [task("oil")], accountID: "a"),
            ]
        )
    }

    private func content(_ view: FixedView, rowBudget: Int = 10) -> TaskWidgetEntryContent {
        TaskWidgetTimelineLoader.viewContent(
            viewID: view.id.uuidString, viewTitle: nil, snapshot: snapshot, accountOrder: ["a", "b"], defaultAccountID: "a",
            accountNames: ["a": "me@example.com", "b": "work@example.com"], rowBudget: rowBudget, now: now, calendar: calendar
        )
    }

    private func ids(_ view: FixedView) -> [String] {
        content(view).projection?.rows.map(\.id) ?? []
    }

    func testTodayHasWhatIsDueAndLateFromEveryAccount() {
        XCTAssertEqual(ids(.today), ["sub-late", "yesterday", "today"])
        XCTAssertEqual(content(.today).listTitle, "Today")
        XCTAssertEqual(content(.today).fixedView, .today)
        XCTAssertEqual(content(.today).projection?.rows.map(\.isSubtask), [false, false, false])
    }

    func testScheduledHasEveryDateInOrder() {
        XCTAssertEqual(ids(.scheduled), ["sub-late", "yesterday", "today", "later"])
    }

    func testAllKeepsSubtasksUnderTheirTask() {
        XCTAssertEqual(Set(ids(.all)), ["today", "undated", "sub-late", "oil", "yesterday", "later"])
        let rows = content(.all).projection?.rows ?? []
        let subtask = rows.firstIndex { $0.id == "sub-late" } ?? 0
        XCTAssertTrue(rows[subtask].isSubtask)
        XCTAssertEqual(rows[subtask - 1].id, "undated")
    }

    func testTheCountHasTheTasksPastTheLastRow() {
        XCTAssertEqual(content(.today, rowBudget: 1).openTaskCount, 3)
        XCTAssertEqual(content(.today, rowBudget: 1).projection?.remainderCount, 2)
    }

    /// Two accounts have a list called My Tasks: only those say whose.
    func testARowNamesItsList() {
        let names = Dictionary(uniqueKeysWithValues: (content(.all).projection?.rows ?? []).map { ($0.id, $0.listName) })
        XCTAssertEqual(names["today"], "My Tasks · me@example.com")
        XCTAssertEqual(names["later"], "My Tasks · work@example.com")
        XCTAssertEqual(names["oil"], "Groceries")
    }

    /// Each circle still completes the task in its own list and account.
    func testARowKnowsWhereToBeCompleted() throws {
        let content = content(.today)
        let row = try XCTUnwrap(content.projection?.rows.first { $0.id == "yesterday" })
        let target = try XCTUnwrap(content.completionTarget(for: row))
        XCTAssertEqual(target.listID, "work")
        XCTAssertEqual(target.accountID, "b")
    }

    func testTheMenuHasTheFixedViewsFirstWhereTheyAreAskedFor() {
        let entries = TaskWidgetSourceCatalog.entries(
            in: snapshot, fixedViews: [.today, .all], accountOrder: ["a", "b"], defaultAccountID: "a"
        )
        XCTAssertEqual(entries.map(\.title), ["Today", "All", "My Tasks", "Groceries", "My Tasks"])
        XCTAssertEqual(entries.map(\.section), [.fixedViews, .fixedViews, .account("a"), .account("a"), .account("b")])
        let today = TaskWidgetSourceCatalog.fixedEntry(.today)
        XCTAssertEqual(TaskWidgetSourceCatalog.entries(for: [today.id], in: snapshot, defaultAccountID: "a"), [today])
        XCTAssertTrue(today.id.hasPrefix(TaskWidgetSource.viewIdentifierPrefix), "its settings have no sort")
    }

    func testAFixedViewChangedInTheSettingsListIsTheSameInTheWidget() {
        var mine = FixedView.today.view
        mine.name = "Now"
        mine.sort = .title
        var changed = snapshot
        changed.views = [TaskWidgetViewSnapshot(mine)]
        XCTAssertEqual(changed.view(withID: mine.id.uuidString)?.savedView, mine)
        let entries = TaskWidgetSourceCatalog.entries(
            in: changed, fixedViews: [.today, .all], accountOrder: ["a", "b"], defaultAccountID: "a"
        )
        XCTAssertEqual(entries.prefix(2).map(\.title), ["Now", "All"])
        XCTAssertFalse(entries.contains { $0.section == .views })
    }

    /// A view from the settings text can show all accounts, or only some tasks.
    func testASavedViewKeepsWhatItShows() {
        XCTAssertEqual(TaskWidgetViewSnapshot(FixedView.scheduled.view).savedView, FixedView.scheduled.view)
    }

    func testAnEmptyTodayDoesNotSayThereAreNoTasks() {
        XCTAssertEqual(content(.today).emptyMessage, "Nothing due today")
        XCTAssertEqual(content(.all).emptyMessage, "No open tasks")
    }

    func testDatesInFewLetters() {
        func text(_ task: TaskWidgetTaskSnapshot) -> String? {
            TaskWidgetProjectedRow(task: task, isSubtask: false, dueTreatment: .undated)
                .shortDateText(now: now, calendar: calendar, locale: Locale(identifier: "en_US"))
        }
        XCTAssertNil(text(task("t")))
        XCTAssertEqual([14, 15, 16, 20].map { text(task("t", day: $0)) }, ["Yesterday", "Today", "Tomorrow", "Jan 20"])
        XCTAssertEqual(text(task("t", day: 19, month: 12, year: 2026)), "Dec 19, 2026")
    }

    func testTheSampleHasARowPerLineAndNoRealList() {
        let sample = TaskWidgetEntryContent.todaySample(rowBudget: 3, now: now, calendar: calendar)
        XCTAssertEqual(sample.projection?.rows.count, 3)
        XCTAssertEqual(sample.openTaskCount, 6)
        XCTAssertEqual(sample.projection?.rows.compactMap(\.listID), ["", "", ""])
    }
}
