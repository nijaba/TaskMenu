import Foundation

/// The two made-up accounts of demo mode, and a saved view across both.
@MainActor
enum DemoAccounts {
    static let homeID = "demo-home"
    static let workID = "demo-office"

    static let appearances: [String: AccountAppearance] = [
        homeID: AccountAppearance(colorHex: "#0A84FF", shortName: "Home", iconName: "house"),
        workID: AccountAppearance(colorHex: "#FF9F0A", shortName: "Work", iconName: "briefcase")
    ]

    static let view = SavedView(
        id: UUID(uuid: (0xDE, 0x30, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1)),
        name: "This Week",
        members: [
            SavedViewAccountMember(accountID: homeID, includesAllLists: false, listIDs: ["demo-today", "demo-personal"]),
            SavedViewAccountMember(accountID: workID, includesAllLists: true, listIDs: [])
        ],
        searchText: "",
        showsCompleted: false,
        sort: .dueDate,
        defaultListID: "demo-today"
    )

    /// New ones for each demo: changes last as long as it does.
    static func makeSessions() -> [GoogleAccountSession] {
        [
            GoogleAccountSession(accountID: homeID, email: "home@example.com", api: DemoTasksAPI(account: .home)),
            GoogleAccountSession(accountID: workID, email: "work@example.com", api: DemoTasksAPI(account: .work))
        ]
    }
}

/// In-memory sample data backing demo mode, so the app can be used without a
/// Google account. Mutations live and die with the demo session. Unlike the
/// deliberately odd `TestingWindowTasksAPI` fixtures, this content is realistic.
actor DemoTasksAPI: TasksAPIProtocol {
    /// Whose lists of the demo's two accounts.
    enum Account: Sendable {
        case home
        case work
    }

    /// The tour's task that "another device" renames too, for Review.
    static let clashingTaskID = "tour-offline"

    private var isOffline = false
    private var hasClashed = false
    /// Changes take a moment just after reconnecting, so that the sync shows.
    private var showsSyncUntil: Date?
    private var lists = [
        TaskList(id: "demo-today", title: "Today", selfLink: nil, updated: nil),
        TaskList(id: "demo-work", title: "Work", selfLink: nil, updated: nil),
        TaskList(id: "demo-personal", title: "Personal", selfLink: nil, updated: nil)
    ]
    private var tasksByListID: [String: [TaskItem]]

    /// Without an account: the three plain lists alone, which the App Store
    /// previews are made from.
    init(account: Account? = nil) {
        // Varied `updated` times so "Last modified" orders each list
        // differently from My order, as real Google data would.
        let now = Date()
        func due(inDays offset: Int) -> String? {
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) else { return nil }
            return DateFormatting.formatGoogleTaskDueDate(date)
        }

        func task(
            _ id: String,
            _ title: String,
            notes: String? = nil,
            status: TaskItem.TaskStatus = .needsAction,
            dueInDays: Int? = nil,
            deadlineInDays: Int? = nil,
            parent: String? = nil,
            position: Int,
            updatedHoursAgo: Double
        ) -> TaskItem {
            TaskItem(
                id: id,
                title: title,
                notes: notes,
                status: status,
                due: dueInDays.flatMap { due(inDays: $0) },
                selfLink: nil,
                parent: parent,
                position: String(format: "%020d", position),
                updated: DateFormatting.formatRFC3339Timestamp(now.addingTimeInterval(-updatedHoursAgo * 3600)),
                deadline: deadlineInDays
                    .flatMap { Calendar.current.date(byAdding: .day, value: $0, to: now) }
                    .map { TaskDeadline(date: $0) }
            )
        }

        tasksByListID = [
            "demo-today": [
                task(
                    "today-standup",
                    "Write up standup notes",
                    notes: "Blockers first, then what shipped yesterday.",
                    dueInDays: 0,
                    position: 0,
                    updatedHoursAgo: 3
                ),
                task(
                    "today-review",
                    "Review the pull request queue",
                    notes: "Start with anything blocking the release branch.",
                    dueInDays: 0,
                    position: 1,
                    updatedHoursAgo: 26
                ),
                task("today-review-api", "Sync the API client changes", parent: "today-review", position: 0, updatedHoursAgo: 5),
                task("today-review-tests", "Leave notes on the test plan", parent: "today-review", position: 1, updatedHoursAgo: 30),
                task("today-invoice", "Send last month’s invoice", dueInDays: -1, position: 2, updatedHoursAgo: 50),
                task("today-walk", "Afternoon walk", dueInDays: 0, position: 3, updatedHoursAgo: 1),
                task("today-inbox", "Clear the inbox", status: .completed, dueInDays: 0, position: 4, updatedHoursAgo: 8)
            ],
            "demo-work": [
                task(
                    "work-launch",
                    "Ship the 2.0 launch checklist",
                    notes: "Everything below has to land before the announcement goes out.",
                    dueInDays: 3,
                    position: 0,
                    updatedHoursAgo: 20
                ),
                task("work-launch-copy", "Finalize the release notes", parent: "work-launch", position: 0, updatedHoursAgo: 4),
                task("work-launch-assets", "Export the marketing screenshots", dueInDays: 1, parent: "work-launch", position: 1, updatedHoursAgo: 10),
                task("work-launch-qa", "Run the regression pass", status: .completed, parent: "work-launch", position: 2, updatedHoursAgo: 30),
                task("work-roadmap", "Draft next quarter's roadmap", dueInDays: 7, position: 1, updatedHoursAgo: 2),
                task("work-onemore", "Book the team offsite", dueInDays: 14, position: 2, updatedHoursAgo: 70),
                task("work-retro", "Schedule the sprint retro", status: .completed, dueInDays: -2, position: 3, updatedHoursAgo: 100)
            ],
            "demo-personal": [
                task("personal-groceries", "Pick up groceries", notes: "Coffee, olive oil, lemons.", dueInDays: 0, position: 0, updatedHoursAgo: 6),
                task("personal-dentist", "Book a dentist appointment", dueInDays: -3, position: 1, updatedHoursAgo: 1),
                task("personal-trip", "Plan the summer trip", dueInDays: 21, position: 2, updatedHoursAgo: 40),
                task("personal-trip-flights", "Compare flight prices", parent: "personal-trip", position: 0, updatedHoursAgo: 12),
                task("personal-trip-stay", "Shortlist places to stay", parent: "personal-trip", position: 1, updatedHoursAgo: 15),
                task("personal-books", "Return the library books", status: .completed, dueInDays: -1, position: 3, updatedHoursAgo: 30)
            ]
        ]

        switch account {
        case nil:
            break
        case .home:
            lists.removeAll { $0.id == "demo-work" }
            lists.insert(TaskList(id: "demo-tour", title: "Take the Tour", selfLink: nil, updated: nil), at: 0)
            tasksByListID["demo-work"] = nil
            tasksByListID["demo-tour"] = Self.tour.enumerated().map { index, step in
                task(
                    step.id,
                    step.title,
                    notes: step.notes,
                    deadlineInDays: step.id == "tour-deadline" ? 2 : nil,
                    position: index,
                    updatedHoursAgo: Double(index + 1)
                )
            }
        case .work:
            lists.removeAll { $0.id != "demo-work" }
            lists.append(TaskList(id: "demo-team", title: "Team", selfLink: nil, updated: nil))
            tasksByListID = ["demo-work": tasksByListID["demo-work"] ?? []]
            if let index = tasksByListID["demo-work"]?.firstIndex(where: { $0.id == "work-launch" }) {
                tasksByListID["demo-work"]?[index].notes = Self.launchNotes
                tasksByListID["demo-work"]?[index].deadline = Calendar.current
                    .date(byAdding: .day, value: 5, to: now)
                    .map { TaskDeadline(date: $0) }
            }
            tasksByListID["demo-team"] = [
                task("team-lunch", "Plan the team lunch", dueInDays: 4, position: 0, updatedHoursAgo: 9),
                task(
                    "team-guide",
                    "Update the onboarding guide",
                    notes: "The setup page still shows the old screens.",
                    dueInDays: 2,
                    deadlineInDays: 6,
                    position: 1,
                    updatedHoursAgo: 28
                ),
                task("team-feedback", "Collect feedback on the beta", position: 2, updatedHoursAgo: 60)
            ]
        }
    }

    /// What there is to try, as tasks to tick off. The words fit each
    /// system's own menus.
    private static let tour: [(id: String, title: String, notes: String)] = [
        ("tour-window", Hints.windowTitle, Hints.window),
        ("tour-view", "Open the “This Week” view", "Pick it above your lists. It shows tasks from both sample accounts together."),
        ("tour-notes", "Read formatted notes", """
        Notes understand **Markdown**, with _styles_, [links](https://example.com) and `code`:
        - [x] Open this task
        - [ ] Tick this box
        - [ ] Edit the text
        """),
        ("tour-deadline", "Look at a deadline", "The flag marks a task with a day it has to be done by. That is separate from the day it is scheduled for: open the task to see both."),
        (clashingTaskID, "Go offline and rename this task", "\(Hints.offline) Changes wait until you go online again. Another device changes this one too, so TaskMenu asks which to keep."),
        ("tour-select", "Select several tasks", Hints.select),
        ("tour-add", "Add a task of your own", "The demo keeps it until you leave. Nothing here reaches Google.")
    ]

    /// Where things are on each system.
    private enum Hints {
        #if os(iOS)
        static let windowTitle = "Turn the device on its side"
        static let window = "Lists and tasks then show side by side."
        static let offline = "Go Offline is above your lists."
        static let select = "“…” › Select Tasks, tap a few, then mark them done or move them together."
        #elseif os(Linux)
        static let windowTitle = "Resize the window"
        static let window = "Small, it keeps your next tasks in view. Large, it has room for the open task and more lists."
        static let offline = "Go Offline is in the menu."
        static let select = "Hold Ctrl and click a few, then mark them done or move them together."
        #else
        static let windowTitle = "Resize the window"
        static let window = "From the menu bar, “…” › Open in Window. Small, it keeps your next tasks in view. "
            + "Large, it has room for the open task and more lists."
        static let offline = "Go Offline is at the top, next to Exit Demo."
        static let select = "In the window, hold ⌘ and click a few, then mark them done or move them together."
        #endif
    }

    private static let launchNotes = """
    # Before the announcement
    **Owner:** Sam, with _Design_
    - [x] Freeze the feature list
    - [ ] Check the `2.0` build
    - [ ] Send the [press kit](https://example.com/press)
    > Everything below has to land first.
    """

    // MARK: The pretend connection

    func setOffline(_ offline: Bool) {
        isOffline = offline
        showsSyncUntil = offline ? nil : Date().addingTimeInterval(5)
    }

    /// "Another device" renames the tour's task, once per demo, so that Review
    /// has something to show.
    func renameTourTaskElsewhere() {
        guard !hasClashed,
              let index = tasksByListID["demo-tour"]?.firstIndex(where: { $0.id == Self.clashingTaskID }),
              var task = tasksByListID["demo-tour"]?[index]
        else { return }
        hasClashed = true
        task.title = "Renamed on another device"
        tasksByListID["demo-tour"]?[index] = task.stampedAsModified()
    }

    private func reach() throws {
        if isOffline { throw APIError.networkError(URLError(.notConnectedToInternet)) }
    }

    private func write() async throws {
        try reach()
        guard let showsSyncUntil, showsSyncUntil > Date() else { return }
        try? await Task.sleep(for: .milliseconds(400))
        try reach()
    }

    func listTaskLists() async throws -> [TaskList] {
        try reach()
        return lists
    }

    func createTaskList(title: String) async throws -> TaskList {
        try await write()
        let list = TaskList(id: "demo-list-\(UUID().uuidString)", title: title, selfLink: nil, updated: nil)
        lists.append(list)
        tasksByListID[list.id] = []
        return list
    }

    func renameTaskList(listId: String, title: String) async throws -> TaskList {
        try await write()
        guard let index = lists.firstIndex(where: { $0.id == listId }) else {
            throw APIError.serverError(404, "List not found")
        }
        lists[index].title = title
        return lists[index]
    }

    func deleteTaskList(listId: String) async throws {
        try await write()
        guard lists.contains(where: { $0.id == listId }) else {
            throw APIError.serverError(404, "List not found")
        }
        lists.removeAll { $0.id == listId }
        tasksByListID[listId] = nil
    }

    func listTasks(listId: String, showCompleted: Bool, showHidden: Bool) async throws -> [TaskItem] {
        try reach()
        let tasks = tasksByListID[listId] ?? []
        return showCompleted ? tasks : tasks.filter { !$0.isCompleted }
    }

    func createTask(listId: String, title: String, notes: String?, due: String?, parentId: String?) async throws -> TaskItem {
        try await write()
        let task = TaskItem(
            id: UUID().uuidString,
            title: title,
            notes: notes,
            status: .needsAction,
            due: due,
            selfLink: nil,
            parent: parentId,
            position: nil,
            updated: DateFormatting.formatRFC3339Timestamp(Date())
        )
        // Mirror the Tasks API: a task inserted without `previous` becomes the
        // first sibling and the group is renumbered.
        let tasks = tasksWithCreatedTask(task, in: tasksByListID[listId] ?? [])
        tasksByListID[listId] = tasks
        return tasks.first { $0.id == task.id } ?? task
    }

    func updateTask(listId: String, taskId: String, task: TaskItem) async throws -> TaskItem {
        try await write()
        // Mirror the Tasks API, which stamps `updated` on every change, so an
        // edit moves the task to the top under "Last modified".
        let updated = task.stampedAsModified()
        if let index = tasksByListID[listId]?.firstIndex(where: { $0.id == taskId }) {
            tasksByListID[listId]?[index] = updated
        }
        return updated
    }

    func deleteTask(listId: String, taskId: String) async throws {
        try await write()
        let tasks = tasksByListID[listId] ?? []
        let childIDs = tasks.filter { $0.parent == taskId }.map(\.id)
        let removedIDs = Set([taskId] + childIDs)
        tasksByListID[listId]?.removeAll { removedIDs.contains($0.id) }
    }

    func moveTask(
        listId: String,
        taskId: String,
        parentId: String?,
        previousTaskId: String?,
        destinationListId: String?
    ) async throws -> TaskItem {
        try await write()
        if let destinationListId, destinationListId != listId {
            // Cross-list move: the task tree lands first among the destination's roots.
            guard let moved = tasksMovingTaskTree(
                taskId,
                from: tasksByListID[listId] ?? [],
                to: tasksByListID[destinationListId] ?? [],
                parentId: parentId,
                previousTaskId: previousTaskId
            ) else {
                throw APIError.serverError(400, "Invalid move")
            }
            tasksByListID[listId] = moved.source
            tasksByListID[destinationListId] = moved.destination
            return moved.movedTask
        }
        guard let tasks = tasksByListID[listId],
              let reordered = tasksReorderedAfterMove(
                tasks,
                movedTaskID: taskId,
                newParentID: parentId,
                previousTaskID: previousTaskId
              ),
              let movedTask = reordered.first(where: { $0.id == taskId })
        else {
            throw APIError.serverError(400, "Invalid move")
        }
        tasksByListID[listId] = reordered
        return movedTask
    }
}
