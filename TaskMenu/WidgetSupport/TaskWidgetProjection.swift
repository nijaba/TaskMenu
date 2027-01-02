import Foundation

/// Presentation-facing row budgets. Kept as plain tunable constants (rather
/// than folded into a WidgetKit-only type) so both the widget provider and
/// tests can reference them without this file importing WidgetKit.
enum TaskWidgetProjectionConstants {
    static let smallRowBudget = 3
    static let mediumRowBudget = 6
    static let largeRowBudget = 10
    /// Extra Large, wide: one list in two columns.
    static let extraLargeRowBudget = 24
    /// Each of the two lists side by side in the wide Extra Large.
    static let extraLargePairedRowBudget = 12
    /// Extra Large, tall: one long column.
    static let extraLargePortraitRowBudget = 24
    static let lockScreenRowBudget = 2

    /// Room for the tasks that only fit with Text Size on Small.
    static func smallTextRowBudget(_ budget: Int) -> Int {
        Int((Double(budget) * 17 / 15).rounded(.up))
    }
}

/// Compact due-date presentation bucket for one row. Computed with the
/// repository's date-only Google due-date semantics
/// (`TaskItem.dueDate(in:)` / `DateFormatting`), never by comparing raw wire
/// strings.
enum TaskWidgetDueTreatment: Sendable, Equatable {
    /// No due date set.
    case undated
    /// Due date's local calendar day is strictly before `now`'s.
    case overdue
    /// Due date's local calendar day matches `now`'s.
    case dueToday
    /// Due date's local calendar day is `now`'s plus one day.
    case dueTomorrow
    /// Any other dated due date (future beyond tomorrow, or malformed-but-present).
    case dated(Date)
}

/// One row the widget can render: either a visible root task or one of its
/// open direct subtasks, immediately following that root.
struct TaskWidgetProjectedRow: Sendable, Equatable, Identifiable {
    var id: String { task.id }
    let task: TaskWidgetTaskSnapshot
    /// `true` for an open direct subtask row, rendered indented under its
    /// parent. `false` for a root row (including an orphaned subtask — see
    /// `TaskWidgetProjection`'s orphan policy).
    let isSubtask: Bool
    let dueTreatment: TaskWidgetDueTreatment
    /// The task's account icon and color, in a view that spans accounts.
    var accountLook: TaskWidgetAccountLook? = nil
    /// The task's own list and account, in a view, which has several.
    var listID: String? = nil
    var accountID: String? = nil
    /// That list's name, with the account's when two accounts have a list
    /// of this name.
    var listName: String? = nil
}

extension TaskWidgetProjectedRow {
    /// Its day in as few letters as say it: "Yesterday", "Dec 19", and the
    /// year only when it is another one.
    func shortDateText(now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String? {
        task.due.flatMap { DateFormatting.parseGoogleTaskDueDate($0, calendar: calendar) }
            .map { DateFormatting.shortString(from: $0, relativeTo: now, calendar: calendar, locale: locale) }
    }
}

/// The rows selected for one widget rendering, plus how many additional
/// open rows did not fit inside the family's row budget.
struct TaskWidgetProjectedList: Sendable, Equatable {
    let rows: [TaskWidgetProjectedRow]
    /// Count backing the "+N more" affordance. Zero when everything fit.
    let remainderCount: Int
}

/// Where one list breaks between the two columns of the wide Extra Large
/// widget. Works from estimated row heights; the view still checks that the
/// real columns fit, and shows fewer rows when they do not.
enum TaskWidgetColumns {
    private static let datedRowHeight = 41
    private static let undatedRowHeight = 27
    private static let footerHeight = 23
    /// What parting a task from its subtasks costs, so it happens only when
    /// a group is too tall to stay in one column.
    private static let splitGroupPenalty = 60

    /// How many of `rows` go in the first column: the break that keeps the
    /// taller column shortest, the first column being the longer one when it
    /// can. `hasFooter` is whether "+N more" follows the second column.
    /// `isTall` says which rows have a second line.
    static func firstColumnCount(
        of rows: [TaskWidgetProjectedRow], hasFooter: Bool,
        isTall: (TaskWidgetProjectedRow) -> Bool = { $0.dueTreatment != .undated }
    ) -> Int {
        guard rows.count > 1 else { return rows.count }
        let heights = rows.map { isTall($0) ? datedRowHeight : undatedRowHeight }
        let total = heights.reduce(0, +) + (hasFooter ? footerHeight : 0)
        var first = 0
        var best = (count: rows.count, cost: Int.max)
        for count in 1..<rows.count {
            first += heights[count - 1]
            let cost = max(first, total - first) + (rows[count].isSubtask ? splitGroupPenalty : 0)
            if cost <= best.cost { best = (count, cost) }
        }
        return best.count
    }
}

/// One way to lay out the first `visibleCount` rows of a widget: in one
/// column, or with the first `firstColumnCount` of them in the first of two.
struct TaskWidgetArrangement: Hashable, Sendable {
    let visibleCount: Int
    var firstColumnCount: Int? = nil
    /// The last one with a task, for when a task and the footer don't fit together.
    var hidesFooter = false
}

/// The few layouts the widget's view has to try. `ViewThatFits` builds every
/// layout it is given, links and circles included. One per possible row count
/// took the extension past the about 30 MB iOS allows it once two lists were
/// side by side: iOS ended it, and the old picture stayed. So the heights are
/// estimated here (every row is one line, in a known font size), and the view
/// only measures the layouts around the estimate.
enum TaskWidgetArrangements {
    /// How many layouts with rows the view measures, where memory is limited.
    static let maxMeasured = 3
    /// How much too tall a layout may look and still be measured.
    static let tolerance: Double = 16
    /// How much shorter than the widget a layout must look to surely fit.
    /// The iOS rows are never taller than estimated, the Mac's can be.
    private static let safeMarginOnIOS: Double = 5
    private static let safeMarginOnMac: Double = 10

    // Measured with `TaskListWidgetView`'s fonts on iOS 27 and macOS 27: the
    // header is 19 to 24 (its icon varies), a dated row 32.5 or 33, an undated
    // one 21 or 22, so these are in between. Update them with the fonts.
    // They are for a `textScale` of 1 and grow with it; the spacing does not.
    private static let headerHeight: Double = 20
    private static let headerSpacing: Double = 6
    private static let datedRowHeight: Double = 32.75
    private static let undatedRowHeight: Double = 21.5
    private static let footerLineHeight: Double = 15

    /// From the most rows to none; the last one, without rows, always fits.
    /// Two columns only when `allowsTwoColumns`, and only once the rows do
    /// not fit in one. `remainderCount` is what the row budget left out.
    /// Of the layouts with rows one always fits, or the widget would be empty:
    /// each step loses one row, but in two columns it takes two to get shorter.
    /// `textScale` is the text's size, 1 being the usual one.
    /// When `isMemoryLimited`, that one takes the third one's place.
    static func candidates(
        rows: [TaskWidgetProjectedRow], remainderCount: Int, showsLastUpdated: Bool,
        allowsTwoColumns: Bool, rowSpacing: Double, height: Double, showsRemainder: Bool = true,
        textScale: Double = 1, isMemoryLimited: Bool = true,
        isTall: (TaskWidgetProjectedRow) -> Bool = { $0.dueTreatment != .undated }
    ) -> [TaskWidgetArrangement] {
        func rowsHeight(_ rows: ArraySlice<TaskWidgetProjectedRow>) -> Double {
            rows.reduce(0) { $0 + (isTall($1) ? datedRowHeight : undatedRowHeight) * textScale }
                + rowSpacing * Double(max(rows.count - 1, 0))
        }
        func footerHeight(visibleCount: Int) -> Double {
            let lines = (showsLastUpdated ? 1 : 0) 
                + (showsRemainder && remainderCount + rows.count - visibleCount > 0 ? 1 : 0)
            return lines == 0 ? 0 : headerSpacing + footerLineHeight * textScale * Double(lines)
        }
        func estimatedHeight(_ arrangement: TaskWidgetArrangement) -> Double {
            let visible = rows.prefix(arrangement.visibleCount)
            let footer = arrangement.hidesFooter ? 0 : footerHeight(visibleCount: arrangement.visibleCount)
            let content = if let first = arrangement.firstColumnCount {
                max(rowsHeight(visible.prefix(first)), rowsHeight(visible.dropFirst(first)) + footer)
            } else {
                rowsHeight(visible) + footer
            }
            return headerHeight * textScale + headerSpacing + content
        }

        var all = [TaskWidgetArrangement(visibleCount: rows.count)]
        if allowsTwoColumns, rows.count > 1 {
            all += (2...rows.count).reversed().map { count in
                TaskWidgetArrangement(visibleCount: count, firstColumnCount: TaskWidgetColumns.firstColumnCount(
                    of: Array(rows.prefix(count)), hasFooter: remainderCount > 0 || count < rows.count,
                    isTall: isTall
                ))
            }
            all.append(TaskWidgetArrangement(visibleCount: 1))
        } else {
            all += stride(from: rows.count - 1, to: 0, by: -1).map { TaskWidgetArrangement(visibleCount: $0) }
        }
        // Bigger text makes the estimates miss by more.
        let errorScale = max(textScale, 1)
        let possible = all.filter { $0.visibleCount > 0 && estimatedHeight($0) <= height + tolerance * errorScale }
        var measured = Array(possible.prefix(maxMeasured))
        let margin = (isMemoryLimited ? safeMarginOnIOS : safeMarginOnMac) * errorScale
        if let safe = possible.firstIndex(where: { estimatedHeight($0) <= height - margin }) {
            if !isMemoryLimited {
                // And one more, for many rows that are all a bit taller than estimated.
                measured = Array(possible.prefix(max(safe + 2, maxMeasured)))
            } else if safe >= maxMeasured {
                measured = possible.prefix(maxMeasured - 1) + [possible[safe]]
            }
        } else if !rows.isEmpty, footerHeight(visibleCount: 1) > 0 {
            // Big text in a low widget: a task is worth more than the footer.
            let bare = TaskWidgetArrangement(visibleCount: 1, hidesFooter: true)
            if estimatedHeight(bare) <= height + tolerance * errorScale { measured.append(bare) }
        }
        return measured + [TaskWidgetArrangement(visibleCount: 0)]
    }
}

/// Turns a list's minimized, unordered task cache into the rows one widget
/// family should render: open-only filtering, root ordering, subtask
/// flattening, and row-budget truncation.
enum TaskWidgetProjection {
    /// Projects `tasks` (one list's full minimized cache, any status/order)
    /// into a widget-ready row list.
    ///
    /// Rules:
    /// - Only `needsAction` tasks are ever shown; a completed task (parent
    ///   or child) disappears from the projection entirely.
    /// - A task is a **root** when it has no `parent`, or when its `parent`
    ///   is not present among the open tasks. The latter is the orphan
    ///   policy: a subtask whose parent is completed, deleted, or otherwise
    ///   missing from this snapshot is promoted to a root rather than
    ///   silently dropped, since Google Tasks is only one parent level deep
    ///   and there is no ancestor to reattach it to.
    /// - Roots are ordered by `sortOrder` (backwards when `sortReversed`),
    ///   reusing `tasksSorted(_:by:reversed:calendar:)` (the same function
    ///   `AppState`/`TaskSortOrder` use) so every sort matches the app
    ///   exactly, including the Google-position tie-break.
    /// - Each visible root is immediately followed by its open direct
    ///   subtasks in Google sibling order (`tasksSortedByGooglePosition`),
    ///   each consuming its own row slot.
    /// - Rows are truncated to `rowBudget` (see `TaskWidgetProjectionConstants`);
    ///   `remainderCount` is however many rows were cut, even if the cut
    ///   lands in the middle of one root's subtask group.
    static func project(
        tasks: [TaskWidgetTaskSnapshot],
        sortOrder: TaskSortOrder,
        sortReversed: Bool = false,
        rowBudget: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> TaskWidgetProjectedList {
        let openTasks = tasks.filter { $0.status == .needsAction }
        let openIDs = Set(openTasks.map(\.id))

        func isRoot(_ task: TaskWidgetTaskSnapshot) -> Bool {
            guard let parent = task.parent else { return true }
            return !openIDs.contains(parent)
        }

        let roots = openTasks.filter(isRoot)
        let sortedRoots = orderPreservingTaskItemSort(roots) { tasksSorted($0, by: sortOrder, reversed: sortReversed, calendar: calendar) }

        var subtasksByParent: [String: [TaskWidgetTaskSnapshot]] = [:]
        for task in openTasks where !isRoot(task) {
            subtasksByParent[task.parent!, default: []].append(task)
        }
        for (parentID, children) in subtasksByParent {
            subtasksByParent[parentID] = orderPreservingTaskItemSort(children, tasksSortedByGooglePosition)
        }

        var rows: [TaskWidgetProjectedRow] = []
        rows.reserveCapacity(openTasks.count)
        for root in sortedRoots {
            rows.append(
                TaskWidgetProjectedRow(
                    task: root,
                    isSubtask: false,
                    dueTreatment: dueTreatment(for: root.due, now: now, calendar: calendar)
                )
            )
            for subtask in subtasksByParent[root.id] ?? [] {
                rows.append(
                    TaskWidgetProjectedRow(
                        task: subtask,
                        isSubtask: true,
                        dueTreatment: dueTreatment(for: subtask.due, now: now, calendar: calendar)
                    )
                )
            }
        }

        let visibleRows = Array(rows.prefix(max(0, rowBudget)))
        return TaskWidgetProjectedList(rows: visibleRows, remainderCount: rows.count - visibleRows.count)
    }

    /// A saved view's rows: roots ordered by `SavedViewSorting` (the app's
    /// own view sort), each followed by its subtasks in Google's order.
    /// A `show` such as Today keeps the tasks it includes and makes subtasks
    /// rows of their own, as in the app.
    /// `total` counts every row, those past `rowBudget` included.
    static func projectView(
        tasks: [TaskWidgetTaskSnapshot],
        show: SavedViewFilter = .all,
        sort: SavedViewSort,
        reversed: Bool,
        listIDByTaskID: [String: String],
        lists: [TaskList],
        look: (String) -> TaskWidgetAccountLook?,
        accountNames: [String: String] = [:],
        rowBudget: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (list: TaskWidgetProjectedList, total: Int) {
        let openTasks = tasks.filter {
            $0.status == .needsAction && show.includes(
                isCompleted: false,
                dueDate: $0.due.flatMap { DateFormatting.parseGoogleTaskDueDate($0, calendar: calendar) },
                now: now, calendar: calendar
            )
        }
        let openIDs = Set(openTasks.map(\.id))
        func isRoot(_ task: TaskWidgetTaskSnapshot) -> Bool {
            guard !show.isFlat, let parent = task.parent else { return true }
            return !openIDs.contains(parent)
        }
        let roots = orderPreservingTaskItemSort(openTasks.filter(isRoot)) {
            SavedViewSorting.sorted($0, by: sort, reversed: reversed, listIDByTaskID: listIDByTaskID, lists: lists, calendar: calendar)
        }
        var subtasksByParent: [String: [TaskWidgetTaskSnapshot]] = [:]
        for task in openTasks where !isRoot(task) {
            if let parent = task.parent { subtasksByParent[parent, default: []].append(task) }
        }
        var rows: [TaskWidgetProjectedRow] = []
        let listNames = Dictionary(lists.map { list in
            (list.id, SavedViewPresentation.rowTag(for: list, among: lists, accountName: list.accountID.flatMap { accountNames[$0] }))
        }, uniquingKeysWith: { first, _ in first })
        let accountIDByListID = Dictionary(lists.map { ($0.id, $0.accountID) }, uniquingKeysWith: { first, _ in first })
        func row(_ task: TaskWidgetTaskSnapshot, isSubtask: Bool) -> TaskWidgetProjectedRow {
            let listID = listIDByTaskID[task.id]
            return TaskWidgetProjectedRow(
                task: task,
                isSubtask: isSubtask,
                dueTreatment: dueTreatment(for: task.due, now: now, calendar: calendar),
                accountLook: look(task.id),
                listID: listID,
                accountID: listID.flatMap { accountIDByListID[$0] ?? nil },
                listName: listID.flatMap { listNames[$0] }
            )
        }
        for root in roots {
            rows.append(row(root, isSubtask: false))
            let children = orderPreservingTaskItemSort(subtasksByParent[root.id] ?? [], tasksSortedByGooglePosition)
            rows += children.map { row($0, isSubtask: true) }
        }
        let visible = Array(rows.prefix(max(0, rowBudget)))
        return (TaskWidgetProjectedList(rows: visible, remainderCount: rows.count - visible.count), rows.count)
    }

    /// Computes the due treatment for a raw Google due-date wire string
    /// (`yyyy-MM-ddT00:00:00.000Z`, or `nil` for undated), using
    /// `TaskItem.dueDate(in:)`'s date-only parsing so a task at midnight UTC
    /// lands on the correct local calendar day across time zones and DST
    /// boundaries.
    static func dueTreatment(for due: String?, now: Date = Date(), calendar: Calendar = .current) -> TaskWidgetDueTreatment {
        // Mirrors `TaskItem.dueDate(in:)` exactly (it forwards to the same
        // `DateFormatting` call); calling `DateFormatting` directly avoids
        // constructing a throwaway `TaskItem` just to parse a due string.
        guard let due, let dueDate = DateFormatting.parseGoogleTaskDueDate(due, calendar: calendar) else {
            return .undated
        }

        let today = calendar.startOfDay(for: now)
        if calendar.isDate(dueDate, inSameDayAs: today) {
            return .dueToday
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), calendar.isDate(dueDate, inSameDayAs: tomorrow) {
            return .dueTomorrow
        }
        if dueDate < today {
            return .overdue
        }
        return .dated(dueDate)
    }

    /// Adapts the widget's minimized task snapshots into `TaskItem`
    /// instances (using only the fields the sorters read: `position`/`due`/`updated`)
    /// so root ordering can call the exact same sorters `AppState` uses,
    /// then maps the sorted order back onto the original snapshots by id.
    /// This keeps ordering semantics as a single source of truth instead of
    /// re-implementing position/due-date comparison here.
    private static func orderPreservingTaskItemSort(
        _ tasks: [TaskWidgetTaskSnapshot],
        _ sort: ([TaskItem]) -> [TaskItem]
    ) -> [TaskWidgetTaskSnapshot] {
        guard !tasks.isEmpty else { return [] }
        let byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        let items = tasks.map { snapshot in
            TaskItem(
                id: snapshot.id,
                title: snapshot.title,
                notes: nil,
                status: snapshot.status,
                due: snapshot.due,
                selfLink: nil,
                parent: snapshot.parent,
                position: snapshot.position,
                updated: snapshot.updated
            )
        }
        return sort(items).compactMap { byID[$0.id] }
    }
}
