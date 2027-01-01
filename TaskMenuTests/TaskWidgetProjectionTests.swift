import XCTest
@testable import TaskMenu

/// Covers `TaskWidgetProjection`'s open-task filtering, root ordering,
/// subtask flattening/orphan policy, row-budget truncation, and due-date
/// bucketing.
final class TaskWidgetProjectionTests: XCTestCase {
    private func makeTask(
        id: String,
        parent: String? = nil,
        status: TaskItem.TaskStatus = .needsAction,
        due: String? = nil,
        position: String? = nil,
        updated: String? = nil
    ) -> TaskWidgetTaskSnapshot {
        TaskWidgetTaskSnapshot(
            id: id, title: "Task \(id)", status: status, due: due, parent: parent, position: position, updated: updated
        )
    }

    private func wireString(daysFromNow offset: Int, now: Date, calendar: Calendar) -> String {
        let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
        return DateFormatting.formatGoogleTaskDueDate(day, calendar: calendar)
    }

    // MARK: Open-only filtering

    func testOpenOnlyFilteringExcludesCompletedTasks() {
        let open = makeTask(id: "open", status: .needsAction, position: "1")
        let completed = makeTask(id: "done", status: .completed, position: "2")

        let result = TaskWidgetProjection.project(tasks: [open, completed], sortOrder: .myOrder, rowBudget: 10)

        XCTAssertEqual(result.rows.map(\.task.id), ["open"])
    }

    // MARK: Root ordering — Google position / due date / ties

    func testGoogleOrderSortsByPositionWithMissingPositionsLastTiedByOriginalOrder() {
        let noPosition = makeTask(id: "c", position: nil)
        let bPosition = makeTask(id: "b", position: "b-position")
        let aPosition = makeTask(id: "a", position: "a-position")

        let result = TaskWidgetProjection.project(tasks: [noPosition, bPosition, aPosition], sortOrder: .myOrder, rowBudget: 10)

        XCTAssertEqual(result.rows.map(\.task.id), ["a", "b", "c"])
    }

    func testPositionTieBreaksByOriginalInputOrder() {
        let first = makeTask(id: "first", position: "00000000000000000000")
        let second = makeTask(id: "second", position: "00000000000000000000")

        let result = TaskWidgetProjection.project(tasks: [first, second], sortOrder: .myOrder, rowBudget: 10)

        XCTAssertEqual(result.rows.map(\.task.id), ["first", "second"])
    }

    func testDueDateOrderSortsAscendingWithUndatedLast() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let now = Date()

        let overdue = makeTask(id: "overdue", due: wireString(daysFromNow: -2, now: now, calendar: calendar), position: "3")
        let today = makeTask(id: "today", due: wireString(daysFromNow: 0, now: now, calendar: calendar), position: "1")
        let undated = makeTask(id: "undated", due: nil, position: "0")

        let result = TaskWidgetProjection.project(
            tasks: [undated, today, overdue],
            sortOrder: .dueDate,
            rowBudget: 10,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(result.rows.map(\.task.id), ["overdue", "today", "undated"])
    }

    func testLastModifiedOrderMatchesAppAndHonoursReverse() {
        let older = makeTask(id: "older", position: "0", updated: "2026-03-01T10:00:00.000Z")
        let newer = makeTask(id: "newer", position: "1", updated: "2026-03-02T10:00:00.000Z")
        let never = makeTask(id: "never", position: "2")

        let normal = TaskWidgetProjection.project(tasks: [older, newer, never], sortOrder: .lastModified, rowBudget: 10)
        XCTAssertEqual(normal.rows.map(\.task.id), ["newer", "older", "never"])

        let reversed = TaskWidgetProjection.project(
            tasks: [older, newer, never], sortOrder: .lastModified, sortReversed: true, rowBudget: 10
        )
        XCTAssertEqual(reversed.rows.map(\.task.id), ["older", "newer", "never"])
    }

    func testReversedMyOrderKeepsSubtasksUnderTheirParent() {
        let first = makeTask(id: "first", position: "1")
        let firstChild = makeTask(id: "first-child", parent: "first", position: "1")
        let second = makeTask(id: "second", position: "2")

        let result = TaskWidgetProjection.project(
            tasks: [first, firstChild, second], sortOrder: .myOrder, sortReversed: true, rowBudget: 10
        )

        XCTAssertEqual(result.rows.map(\.task.id), ["second", "first", "first-child"])
    }

    func testMinimizeKeepsUpdatedTimestamp() {
        let task = TaskItem(
            id: "t", title: "T", notes: "private", status: .needsAction, due: nil,
            selfLink: nil, parent: nil, position: "1", updated: "2026-03-02T10:00:00.000Z"
        )

        XCTAssertEqual(TaskWidgetTimelineLoader.minimize([task]).first?.updated, "2026-03-02T10:00:00.000Z")
    }

    /// Snapshots written before `updated` existed must still decode.
    func testTaskSnapshotDecodesWithoutUpdated() throws {
        let json = Data(#"{"id":"t","title":"T","status":"needsAction","position":"1"}"#.utf8)

        let snapshot = try JSONDecoder().decode(TaskWidgetTaskSnapshot.self, from: json)

        XCTAssertNil(snapshot.updated)
        XCTAssertEqual(snapshot.position, "1")
    }

    // MARK: Subtask placement and orphan policy

    func testSubtasksFollowParentImmediatelyInGoogleOrderRegardlessOfSortOrder() {
        let root = makeTask(id: "root", position: "1")
        let sub2 = makeTask(id: "sub2", parent: "root", position: "2")
        let sub1 = makeTask(id: "sub1", parent: "root", position: "1")

        // Sort order is .dueDate; subtasks must still follow in Google
        // (position) order, matching AppState's subtasks(of:) behavior.
        let result = TaskWidgetProjection.project(tasks: [root, sub2, sub1], sortOrder: .dueDate, rowBudget: 10)

        XCTAssertEqual(result.rows.map(\.task.id), ["root", "sub1", "sub2"])
        XCTAssertEqual(result.rows.map(\.isSubtask), [false, true, true])
    }

    func testOrphanSubtaskWithCompletedParentIsPromotedToRoot() {
        let completedParent = makeTask(id: "parent", status: .completed, position: "1")
        let orphan = makeTask(id: "child", parent: "parent", position: "1")

        let result = TaskWidgetProjection.project(tasks: [completedParent, orphan], sortOrder: .myOrder, rowBudget: 10)

        XCTAssertEqual(result.rows.map(\.task.id), ["child"])
        XCTAssertFalse(result.rows[0].isSubtask, "an orphaned subtask must render as a root row")
    }

    func testOrphanSubtaskWithMissingParentIsPromotedToRoot() {
        let orphan = makeTask(id: "child", parent: "does-not-exist", position: "1")

        let result = TaskWidgetProjection.project(tasks: [orphan], sortOrder: .myOrder, rowBudget: 10)

        XCTAssertEqual(result.rows.map(\.task.id), ["child"])
        XCTAssertFalse(result.rows[0].isSubtask)
    }

    // MARK: Row budgets and "+N more"

    func testDefaultRowBudgetConstantsMatchContract() {
        XCTAssertEqual(TaskWidgetProjectionConstants.smallRowBudget, 3)
        XCTAssertEqual(TaskWidgetProjectionConstants.mediumRowBudget, 6)
        XCTAssertEqual(TaskWidgetProjectionConstants.largeRowBudget, 10)
        XCTAssertEqual(TaskWidgetProjectionConstants.extraLargeRowBudget, 24)
        XCTAssertEqual(TaskWidgetProjectionConstants.extraLargePairedRowBudget, 12)
        XCTAssertEqual(TaskWidgetProjectionConstants.extraLargePortraitRowBudget, 24)
    }

    // MARK: Two columns

    /// "r" a task, "s" a subtask; capital letters have a due date.
    private func columnRows(_ pattern: String) -> [TaskWidgetProjectedRow] {
        pattern.enumerated().map { index, kind in
            TaskWidgetProjectedRow(
                task: makeTask(id: "\(index)", position: "\(index)"),
                isSubtask: kind.lowercased() == "s",
                dueTreatment: kind.isUppercase ? .dueToday : .undated
            )
        }
    }

    private func firstColumn(_ pattern: String, hasFooter: Bool = false) -> Int {
        TaskWidgetColumns.firstColumnCount(of: columnRows(pattern), hasFooter: hasFooter)
    }

    func testColumnsAreEvenAndTheFirstIsTheLongerOne() {
        XCTAssertEqual(firstColumn("rrrrrr"), 3)
        XCTAssertEqual(firstColumn("rrrrr"), 3)
        XCTAssertEqual(firstColumn("RRrrr"), 2, "rows with a due date are taller")
    }

    func testMoreCountsAsPartOfTheSecondColumn() {
        XCTAssertEqual(firstColumn("rrRR"), 2)
        XCTAssertEqual(firstColumn("rrRR", hasFooter: true), 3)
    }

    func testColumnsKeepATaskWithItsSubtasks() {
        XCTAssertEqual(firstColumn("rrrssr"), 2)
    }

    func testColumnsSplitAGroupTooTallForOne() {
        XCTAssertEqual(firstColumn("rsssssssss"), 5)
    }

    func testColumnsOfHardlyAnyRows() {
        XCTAssertEqual(firstColumn(""), 0)
        XCTAssertEqual(firstColumn("r"), 1)
        XCTAssertEqual(firstColumn("rs"), 1)
    }

    // MARK: Layouts the view measures

    private func arrangements(
        _ pattern: String, remainder: Int = 0, stale: Bool = false, twoColumns: Bool = false, height: Double
    ) -> [TaskWidgetArrangement] {
        TaskWidgetArrangements.candidates(
            rows: columnRows(pattern), remainderCount: remainder, showsLastUpdated: stale,
            allowsTwoColumns: twoColumns, rowSpacing: 8, height: height
        )
    }

    /// Every layout costs the extension memory for each of its rows, and iOS
    /// ends it above about 30 MB: the widget then keeps its old picture. One
    /// layout per row count built 156 rows for two full lists, 48 MB.
    func testTheWidestWidgetsBuildFewRows() {
        let paired = String(repeating: "Rr", count: TaskWidgetProjectionConstants.extraLargePairedRowBudget / 2)
        let single = String(repeating: "Rr", count: TaskWidgetProjectionConstants.extraLargeRowBudget / 2)
        for height in stride(from: 100.0, through: 900, by: 25) {
            let two = 2 * arrangements(paired, remainder: 5, height: height).map(\.visibleCount).reduce(0, +)
            XCTAssertLessThanOrEqual(two, 72, "\(height)")
            let one = arrangements(single, remainder: 5, twoColumns: true, height: height)
            XCTAssertLessThanOrEqual(one.map(\.visibleCount).reduce(0, +), 72, "\(height)")
        }
    }

    func testLayoutsGoFromTheMostRowsThatMayFitToNone() {
        // Header 26, rows of 21.5 with 8 between, "+N more" 21.
        XCTAssertEqual(arrangements("rrrrrrrrrrrr", height: 200).map(\.visibleCount), [6, 5, 4, 0])
        XCTAssertEqual(arrangements("rrr", height: 200).map(\.visibleCount), [3, 2, 1, 0])
        XCTAssertEqual(arrangements("rrr", height: 10).map(\.visibleCount), [0])
        XCTAssertEqual(arrangements("", height: 200).map(\.visibleCount), [0])
    }

    /// Small, Medium, Large and Extra Large of Text Size, after the smallest
    /// an iPhone can be set to.
    private let textScales = [14.0 / 17, 15.0 / 17, 1, 21.0 / 17, 28.0 / 17]

    func testBiggerTextLeavesRoomForFewerRows() {
        let most = textScales.map { scale in
            TaskWidgetArrangements.candidates(
                rows: columnRows("rrrrrrrrrrrr"), remainderCount: 0, showsLastUpdated: false, allowsTwoColumns: false,
                rowSpacing: 4, height: 300, textScale: scale, isMemoryLimited: false
            ).first?.visibleCount
        }
        XCTAssertEqual(most, [12, 12, 10, 8, 6])
    }

    /// Extra Large text in the Mac's medium widget: one task and both footer
    /// lines need 145 points of its 124, the task alone 95.
    func testATaskGoesBeforeTheFooterWhenBothDoNotFit() {
        func layouts(_ pattern: String, height: Double) -> [TaskWidgetArrangement] {
            TaskWidgetArrangements.candidates(
                rows: columnRows(pattern), remainderCount: 0, showsLastUpdated: true, allowsTwoColumns: false,
                rowSpacing: 4, height: height, textScale: 28.0 / 17, isMemoryLimited: false
            )
        }
        let bare = TaskWidgetArrangement(visibleCount: 1, hidesFooter: true)
        XCTAssertEqual(layouts("RRRRR", height: 124).suffix(2), [bare, TaskWidgetArrangement(visibleCount: 0)])
        XCTAssertFalse(layouts("RRRRR", height: 300).contains(bare))
        XCTAssertFalse(layouts("RRRRR", height: 20).contains(bare))
    }

    func testSmallTextHasABiggerRowBudget() {
        XCTAssertEqual([3, 6, 10].map(TaskWidgetProjectionConstants.smallTextRowBudget), [4, 7, 12])
    }

    /// The estimates may be off by a point or so per row: with the real
    /// heights of either system (iOS has the 8 points between rows), the best layout
    /// must be among those measured, at every text size.
    func testTheBestLayoutIsAlwaysMeasured() {
        for scale in textScales {
            for (undated, dated, header, spacing) in [(21.0, 32.5, 19.5, 8.0), (21.0, 32.5, 24.0, 8.0), (22.0, 33.0, 19.0, 4.0), (22.0, 33.0, 23.0, 4.0)] {
                for pattern in ["r", "R", "Rr", "rrR"].map({ String(repeating: $0, count: 24 / $0.count) }) {
                    let rows = columnRows(pattern)
                    func height(_ count: Int) -> Double {
                        let tall = rows.prefix(count).map { ($0.dueTreatment == .undated ? undated : dated) * scale }.reduce(0, +)
                        return header * scale + 6 + tall + spacing * Double(count - 1) + (count < rows.count ? 6 + 14.5 * scale : 0)
                    }
                    for available in stride(from: 60.0, through: 900, by: 3) {
                        let best = (1...rows.count).last { height($0) <= available } ?? 0
                        let measured = TaskWidgetArrangements.candidates(
                            rows: rows, remainderCount: 0, showsLastUpdated: false,
                            allowsTwoColumns: false, rowSpacing: spacing, height: available, textScale: scale,
                            isMemoryLimited: spacing == 8
                        )
                        XCTAssertTrue(measured.contains { $0.visibleCount == best }, "\(scale) \(pattern) \(available): \(best) not in \(measured)")
                    }
                }
            }
        }
    }

    /// With the real row heights of either system, two columns never come out
    /// empty. On the Mac they also show as many tasks as can fit; on iOS, where
    /// few rows may be built, two fewer at most.
    func testTwoColumnsAreNeverEmpty() {
        let systems: [(isMac: Bool, undated: Double, dated: Double, header: Double, spacing: Double)] = [
            (true, 21.0, 33.0, 19.0, 4.0),
            (true, 22.0, 33.0, 23.0, 4.0), (false, 21.0, 32.5, 19.5, 8.0), (false, 21.0, 32.5, 24.0, 8.0),
        ]
        let patterns = (14...24).flatMap { count in
            [0, 2, 5, 9, count].map { dated in
                // The dated tasks spread evenly over the list.
                String((0..<count).map { ($0 * dated) % count < dated ? "R" : "r" })
            }
        }
        for scale in textScales {
            for system in systems {
                for pattern in patterns {
                    let rows = columnRows(pattern)
                    func height(_ rows: ArraySlice<TaskWidgetProjectedRow>) -> Double {
                        rows.reduce(0) { $0 + ($1.dueTreatment == .undated ? system.undated : system.dated) * scale }
                            + system.spacing * Double(max(rows.count - 1, 0))
                    }
                    func realHeight(_ arrangement: TaskWidgetArrangement) -> Double {
                        let visible = rows.prefix(arrangement.visibleCount)
                        let first = arrangement.firstColumnCount ?? 0
                        let footer = arrangement.visibleCount < rows.count ? 6 + 14.5 * scale : 0
                        return system.header * scale + 6 + max(height(visible.prefix(first)), height(visible.dropFirst(first)) + footer)
                    }
                    let columns = (2...rows.count).map { count in
                        TaskWidgetArrangement(visibleCount: count, firstColumnCount: TaskWidgetColumns.firstColumnCount(
                            of: Array(rows.prefix(count)), hasFooter: count < rows.count
                        ))
                    }
                    for available in stride(from: 290.0, through: 340, by: 2) {
                        let measured = TaskWidgetArrangements.candidates(
                            rows: rows, remainderCount: 0, showsLastUpdated: false, allowsTwoColumns: true,
                            rowSpacing: system.spacing, height: available, textScale: scale, isMemoryLimited: !system.isMac
                        )
                        let shown = measured.first { $0.visibleCount == 0 || realHeight($0) <= available }?.visibleCount ?? 0
                        let best = columns.last { realHeight($0) <= available }?.visibleCount ?? 0
                        XCTAssertGreaterThan(shown, 0, "\(scale) \(pattern) \(available)")
                        XCTAssertGreaterThanOrEqual(shown, system.isMac ? best : best - 2, "\(scale) \(pattern) \(available)")
                        if !system.isMac { XCTAssertLessThanOrEqual(measured.count, TaskWidgetArrangements.maxMeasured + 1) }
                    }
                }
            }
        }
    }

    func testDueDatesAndTheFooterLeaveRoomForFewerRows() {
        XCTAssertEqual(arrangements("RRRRRRRRRRRR", height: 200).first?.visibleCount, 4)
        XCTAssertEqual(arrangements("rrrrrr", height: 180).first?.visibleCount, 6)
        XCTAssertEqual(arrangements("rrrrrr", remainder: 1, stale: true, height: 180).first?.visibleCount, 4)
    }

    /// The iPhone's medium size, 134 points high: three tasks, and the count
    /// in the header instead of "+N more".
    func testAWidgetWithoutTheMoreLineHasRoomForATask() {
        func most(showsRemainder: Bool) -> Int? {
            TaskWidgetArrangements.candidates(
                rows: columnRows("RRRR"), remainderCount: 0, showsLastUpdated: false, allowsTwoColumns: false,
                rowSpacing: 4, height: 134 - TaskWidgetArrangements.tolerance, showsRemainder: showsRemainder
            ).first?.visibleCount
        }
        XCTAssertEqual(most(showsRemainder: false), 3)
        XCTAssertEqual(most(showsRemainder: true), 2)
    }

    func testTwoColumnsOnlyOnceTheRowsDoNotFitInOne() {
        XCTAssertEqual(
            arrangements("rrrr", twoColumns: true, height: 300).first, TaskWidgetArrangement(visibleCount: 4)
        )
        XCTAssertEqual(
            arrangements("rrrrrrrrrrrr", twoColumns: true, height: 200).first,
            TaskWidgetArrangement(visibleCount: 12, firstColumnCount: 6)
        )
    }

    func testRowBudgetTruncatesMidSubtaskGroupAndReportsRemainder() {
        let root1 = makeTask(id: "root1", position: "1")
        let sub1a = makeTask(id: "sub1a", parent: "root1", position: "1")
        let root2 = makeTask(id: "root2", position: "2")

        let result = TaskWidgetProjection.project(tasks: [root1, sub1a, root2], sortOrder: .myOrder, rowBudget: 2)

        XCTAssertEqual(result.rows.map(\.task.id), ["root1", "sub1a"])
        XCTAssertEqual(result.remainderCount, 1)
    }

    func testRowBudgetNotExceededReportsZeroRemainder() {
        let root = makeTask(id: "root1", position: "1")

        let result = TaskWidgetProjection.project(tasks: [root], sortOrder: .myOrder, rowBudget: TaskWidgetProjectionConstants.smallRowBudget)

        XCTAssertEqual(result.rows.count, 1)
        XCTAssertEqual(result.remainderCount, 0)
    }

    // MARK: Due treatment

    func testDueTreatmentUndatedWhenNoDueDate() {
        XCTAssertEqual(TaskWidgetProjection.dueTreatment(for: nil), .undated)
    }

    func testDueTreatmentBucketsAcrossTimeZones() {
        for identifier in ["America/Los_Angeles", "Asia/Tokyo", "Pacific/Kiritimati"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: identifier)!
            let now = Date()

            let overdueWire = wireString(daysFromNow: -1, now: now, calendar: calendar)
            let todayWire = wireString(daysFromNow: 0, now: now, calendar: calendar)
            let tomorrowWire = wireString(daysFromNow: 1, now: now, calendar: calendar)
            let futureWire = wireString(daysFromNow: 5, now: now, calendar: calendar)

            XCTAssertEqual(TaskWidgetProjection.dueTreatment(for: overdueWire, now: now, calendar: calendar), .overdue, identifier)
            XCTAssertEqual(TaskWidgetProjection.dueTreatment(for: todayWire, now: now, calendar: calendar), .dueToday, identifier)
            XCTAssertEqual(TaskWidgetProjection.dueTreatment(for: tomorrowWire, now: now, calendar: calendar), .dueTomorrow, identifier)

            guard case .dated(let futureDate) = TaskWidgetProjection.dueTreatment(for: futureWire, now: now, calendar: calendar) else {
                XCTFail("expected .dated for a future date beyond tomorrow in \(identifier)")
                continue
            }
            let expectedFutureDay = calendar.date(byAdding: .day, value: 5, to: calendar.startOfDay(for: now))!
            XCTAssertTrue(calendar.isDate(futureDate, inSameDayAs: expectedFutureDay), identifier)
        }
    }

    func testDueTreatmentAcrossDSTSpringForwardBoundary() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        // March 8, 2026 is the US spring-forward DST transition (2:00am -> 3:00am).
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))!

        let overdueWire = wireString(daysFromNow: -1, now: now, calendar: calendar)
        let todayWire = wireString(daysFromNow: 0, now: now, calendar: calendar)
        let tomorrowWire = wireString(daysFromNow: 1, now: now, calendar: calendar)

        XCTAssertEqual(TaskWidgetProjection.dueTreatment(for: overdueWire, now: now, calendar: calendar), .overdue)
        XCTAssertEqual(TaskWidgetProjection.dueTreatment(for: todayWire, now: now, calendar: calendar), .dueToday)
        XCTAssertEqual(TaskWidgetProjection.dueTreatment(for: tomorrowWire, now: now, calendar: calendar), .dueTomorrow)
    }

    func testDueTreatmentAcrossDSTFallBackBoundary() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        // November 1, 2026 is the US fall-back DST transition (2:00am -> 1:00am).
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 12))!

        let todayWire = wireString(daysFromNow: 0, now: now, calendar: calendar)
        let tomorrowWire = wireString(daysFromNow: 1, now: now, calendar: calendar)

        XCTAssertEqual(TaskWidgetProjection.dueTreatment(for: todayWire, now: now, calendar: calendar), .dueToday)
        XCTAssertEqual(TaskWidgetProjection.dueTreatment(for: tomorrowWire, now: now, calendar: calendar), .dueTomorrow)
    }
}
