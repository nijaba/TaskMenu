import Foundation

// In-memory stand-ins for `--testing-window` launches, shared by the Mac and
// iOS apps. Nothing here touches the Keychain, the network or Google.

/// Keychain stand-in for testing-window launches; data lives and dies with the process.
final class TestingWindowKeychainService: KeychainServiceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    func save(key: String, data: Data) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[key] = data
    }

    func save(key: String, string: String) throws {
        try save(key: key, data: Data(string.utf8))
    }

    func read(key: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    func readString(key: String) throws -> String? {
        guard let data = try read(key: key) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func delete(key: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[key] = nil
    }

    func deleteAll() throws {
        lock.lock()
        defer { lock.unlock() }
        storage = [:]
    }
}

/// Accounts for `--testing-window --accounts 2`: order and default in
/// memory, and Add Account adds a third fake account instead of opening
/// Google.
@MainActor
final class TestingWindowAccountProvider: GoogleAccountProviding {
    nonisolated static let firstAccountID = "testing-account-1"
    static let secondAccountID = "testing-account-2"
    static let thirdAccountID = "testing-account-3"

    var accountOrder = [firstAccountID, secondAccountID]
    var defaultAccountID: String? = firstAccountID

    func storedSessions(excluding accountID: String?) -> [GoogleAccountSession] { [] }

    func signInAccount() async throws -> GoogleAccountSession {
        if !accountOrder.contains(Self.thirdAccountID) {
            accountOrder.append(Self.thirdAccountID)
        }
        return GoogleAccountSession(
            accountID: Self.thirdAccountID,
            email: "personal@example.com",
            api: TestingWindowTasksAPI(thirdAccount: true)
        )
    }

    func removeAccount(_ session: GoogleAccountSession) async -> Bool {
        accountOrder.removeAll { $0 == session.accountID }
        if defaultAccountID == session.accountID {
            defaultAccountID = accountOrder.first
        }
        return true
    }

    func saveOrder(_ accountIDs: [String]) {
        accountOrder = accountIDs
    }

    func setDefaultAccount(_ accountID: String) {
        defaultAccountID = accountID
    }
}

struct NoOpDueDateNotificationService: DueDateNotificationServicing {
    func syncNotifications(for tasks: [TaskItem], in list: TaskList, accountName: String?) async {}
    func removeNotifications(forTaskIDs taskIDs: [String], inListID listID: String) async {}
    func removeNotifications(forListID listID: String) async {}
    func removeNotifications(forAccountID accountID: String) async {}
    func replaceID(_ temporaryID: String, with id: String) async {}
    func removeAllNotifications() async {}
}

actor TestingWindowTasksAPI: TasksAPIProtocol {
    static let seededLists = [
        TaskList(id: "seeded-list", title: "Seeded Tasks", selfLink: nil, updated: nil),
        TaskList(id: "seeded-due-dates", title: "Due Dates", selfLink: nil, updated: nil),
        TaskList(id: "seeded-long-subtasks", title: "Long Subtasks", selfLink: nil, updated: nil),
        TaskList(id: "seeded-empty", title: "Empty List", selfLink: nil, updated: nil),
        TaskList(id: "seeded-completed", title: "All Completed", selfLink: nil, updated: nil)
    ]
    private static let refusesDeadlineTaskID = "deadline-refused"
    private var lists = TestingWindowTasksAPI.seededLists
    private var tasksByListID: [String: [TaskItem]]

    /// `secondAccount` seeds the other fake account of `--accounts 2`
    /// instead, with list IDs of its own; `thirdAccount` the one Add Account
    /// adds there.
    /// `syncedSettings` adds the settings list another device made (`--settings-sync`).
    init(secondAccount: Bool = false, thirdAccount: Bool = false, syncedSettings: Bool = false) {
        if thirdAccount {
            lists = [TaskList(id: "personal-home", title: "Home", selfLink: nil, updated: nil)]
        } else if secondAccount {
            lists = [
                TaskList(id: "work-projects", title: "Work Projects", selfLink: nil, updated: nil),
                TaskList(id: "work-team", title: "Team", selfLink: nil, updated: nil)
            ]
        }
        tasksByListID = Self.seededTasksByListID(secondAccount: secondAccount, thirdAccount: thirdAccount)
        if syncedSettings {
            lists.append(TaskList(id: Self.syncedSettingsListID, title: SettingsText.listTitle, selfLink: nil, updated: nil))
            tasksByListID[Self.syncedSettingsListID] = Self.syncedSettings
        }
    }

    private static let syncedSettingsListID = "seeded-settings"

    /// With one mistake, so Settings shows how it is reported.
    private static let syncedSettings: [TaskItem] = [
        ("all", "Settings for all devices", "Show notes in the task list: off\nFormat notes as Markdown: perhaps"),
        ("accounts", "Accounts", """
        Account: \(TestingWindowAccountProvider.firstAccountID)
        Name: Home
        Color: #30D158
        Icon: house
        """),
        ("view", "View: From another device", """
        View: From another device
        ID: 5EEDED00-0000-4000-8000-000000000002
        Sort: Due date
        List: Due Dates (id seeded-due-dates, account \(TestingWindowAccountProvider.firstAccountID))
        """)
    ].map { id, title, notes in
        TaskItem(
            id: "seeded-settings-\(id)", title: title, notes: notes, status: .needsAction, due: nil,
            selfLink: nil, parent: nil, position: nil, updated: nil
        )
    }

    /// The seeded tasks, also used by `--offline` to fill the saved task cache.
    static func seededTasksByListID(secondAccount: Bool = false, thirdAccount: Bool = false) -> [String: [TaskItem]] {
        func dueString(daysFromToday offset: Int) -> String? {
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
            updatedHoursAgo: Int? = nil
        ) -> TaskItem {
            TaskItem(
                id: id,
                title: title,
                notes: notes,
                status: status,
                due: dueInDays.flatMap { dueString(daysFromToday: $0) },
                selfLink: nil,
                parent: parent,
                position: String(format: "%020d", position),
                updated: updatedHoursAgo.map { hours in
                    DateFormatting.formatRFC3339Timestamp(Date().addingTimeInterval(-Double(hours) * 3600))
                },
                deadline: deadlineInDays
                    .flatMap { Calendar.current.date(byAdding: .day, value: $0, to: Date()) }
                    .map { TaskDeadline(date: $0) }
            )
        }

        let longSubtasks = (1...12).map { index in
            task(
                String(format: "long-child-%02d", index),
                String(format: "Long edit subtask %02d", index),
                status: index >= 9 ? .completed : .needsAction,
                parent: "long-parent",
                position: index - 1
            )
        }

        if thirdAccount {
            return [
                "personal-home": [
                    task("home-plants", "Water the plants", dueInDays: 1, position: 0),
                    task("home-library", "Return library books", position: 1)
                ]
            ]
        } else if secondAccount {
            return [
                "work-projects": [
                    task("work-launch", "Prepare the launch review", dueInDays: 0, position: 0),
                    task("work-launch-notes", "Collect notes from design", parent: "work-launch", position: 0),
                    task("work-budget", "Send the budget draft", dueInDays: 2, position: 1),
                    task("work-done", "Book the meeting room", status: .completed, position: 2)
                ],
                "work-team": [
                    task("team-lunch", "Plan the team lunch", dueInDays: 5, position: 0),
                    task("team-onboarding", "Update the onboarding guide", position: 1)
                ]
            ]
        }

        return [
            "seeded-list": [
                task("active-parent", "Active parent with subtasks", notes: "Notes preview: line breaks\ncollapse into spaces.", position: 0),
                task("active-child", "Active subtask aligned left", notes: "Subtask notes line up with the subtask title.", parent: "active-parent", position: 0),
                task("delete-target", "Right click delete target", position: 1),
                task("active-standalone", "Another active task", position: 2),
                task(
                    "link-task",
                    "Read https://developers.google.com/tasks before the sync",
                    notes: "Reference: https://developers.google.com/tasks/reference/rest\nQuestions to support@example.com",
                    position: 3
                ),
                task(
                    "markdown-task",
                    "Prepare launch review",
                    notes: """
                    # Agenda
                    **Owner:** Sam, due _Friday_
                    - [x] Draft the release notes
                    - [ ] Check `v1.8` build
                    - [ ] Ask design for screenshots
                    Spec: [launch doc](https://example.com/launch)
                    > Keep it under 30 minutes
                    """,
                    position: 4
                ),
                task("completed-root", "Completed root task", notes: "Completed notes are dimmed.", status: .completed, position: 5),
                task("completed-child", "Completed subtask aligned left", status: .completed, parent: "active-parent", position: 1)
            ],
            "seeded-due-dates": [
                task("due-parent", "Parent due tomorrow with dated subtasks", dueInDays: 1, position: 0, updatedHoursAgo: 30),
                task("due-child-today", "Subtask due today", dueInDays: 0, parent: "due-parent", position: 0),
                task("due-child-overdue", "Subtask overdue by two days", dueInDays: -2, parent: "due-parent", position: 1),
                task("due-child-completed", "Completed subtask due yesterday", status: .completed, dueInDays: -1, parent: "due-parent", position: 2),
                task("due-overdue", "Standalone overdue by a week", dueInDays: -7, position: 1, updatedHoursAgo: 200),
                task("due-future", "Standalone due in two weeks", dueInDays: 14, position: 2, updatedHoursAgo: 2),
                task("due-today", "Standalone due today", notes: "A long note that runs past the edge of the row, so the preview ends with an ellipsis in the popover and wraps onto more lines in a wide window.", dueInDays: 0, position: 3, updatedHoursAgo: 72),
                task("due-none", "Standalone without a due date", position: 4, updatedHoursAgo: 9),
                task("due-completed-root", "Completed root due last week", status: .completed, dueInDays: -7, position: 5, updatedHoursAgo: 400),
                task("deadline-later", "Today, deadline later", dueInDays: 0, deadlineInDays: 16, position: 6),
                task("deadline-tomorrow", "Today, deadline tomorrow", dueInDays: 0, deadlineInDays: 1, position: 7),
                task("deadline-today", "Deadline today", deadlineInDays: 0, position: 8),
                task("deadline-passed", "Deadline yesterday", dueInDays: -3, deadlineInDays: -1, position: 9),
                task("deadline-only", "Only a deadline", deadlineInDays: 20, position: 10),
                task(refusesDeadlineTaskID, "Repeats, so a deadline is refused", dueInDays: 2, position: 11)
            ],
            "seeded-long-subtasks": [
                task(
                    "long-parent", "Parent with 12 subtasks",
                    notes: """
                    # Agenda
                    **Owner:** Sam, due _Friday_
                    - [x] Draft the release notes
                    - [ ] Check the build
                    - [ ] Ask design for screenshots
                    Spec: [launch doc](https://example.com/launch)

                    We ship on Friday morning, once the signed build has run for a full day on all three test machines.

                    If the build fails on Thursday, move the launch to Monday and tell the beta testers the same evening.

                    Keep the announcement short: what is new, how to update, where to ask for help.
                    """,
                    position: 0
                )
            ] + longSubtasks,
            "seeded-empty": [],
            "seeded-completed": [
                task("all-done-first", "First completed task", status: .completed, position: 0),
                task("all-done-second", "Second completed task", status: .completed, position: 1)
            ]
        ]
    }

    func listTaskLists() async throws -> [TaskList] {
        lists
    }

    func createTaskList(title: String) async throws -> TaskList {
        let list = TaskList(id: "seeded-list-\(UUID().uuidString)", title: title, selfLink: nil, updated: nil)
        lists.append(list)
        tasksByListID[list.id] = []
        return list
    }

    func renameTaskList(listId: String, title: String) async throws -> TaskList {
        guard let index = lists.firstIndex(where: { $0.id == listId }) else {
            throw APIError.serverError(404, "List not found")
        }
        lists[index].title = title
        return lists[index]
    }

    /// Refuses the first list the way Google refuses the default one.
    func deleteTaskList(listId: String) async throws {
        guard lists.first?.id != listId else {
            throw APIError.serverError(400, "The default list can't be deleted")
        }
        guard lists.contains(where: { $0.id == listId }) else {
            throw APIError.serverError(404, "List not found")
        }
        lists.removeAll { $0.id == listId }
        tasksByListID[listId] = nil
    }

    func listTasks(listId: String, showCompleted: Bool, showHidden: Bool) async throws -> [TaskItem] {
        let tasks = tasksByListID[listId] ?? []
        return showCompleted ? tasks : tasks.filter { !$0.isCompleted }
    }

    func createTask(listId: String, title: String, notes: String?, due: String?, parentId: String?) async throws -> TaskItem {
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
        // first sibling and the group is renumbered, so the position handed
        // back collides with the one a client still holds for the former
        // first sibling.
        let tasks = tasksWithCreatedTask(task, in: tasksByListID[listId] ?? [])
        tasksByListID[listId] = tasks
        return tasks.first { $0.id == task.id } ?? task
    }

    func updateTask(listId: String, taskId: String, task: TaskItem) async throws -> TaskItem {
        // Mirror the Tasks API, which stamps `updated` on every change, so the
        // Last modified sort moves an edited task to the top.
        let updated = TaskItem(
            id: task.id,
            title: task.title,
            notes: task.notes,
            status: task.status,
            due: task.due,
            selfLink: task.selfLink,
            parent: task.parent,
            position: task.position,
            updated: DateFormatting.formatRFC3339Timestamp(Date()),
            deadline: task.deadline
        )
        if let index = tasksByListID[listId]?.firstIndex(where: { $0.id == taskId }) {
            tasksByListID[listId]?[index] = updated
        }
        return updated
    }

    /// Refuses a deadline on the seeded repeating task the way Google does.
    func updateTask(listId: String, taskId: String, task: TaskItem, changesDeadline: Bool) async throws -> TaskItem {
        if changesDeadline, task.deadline != nil, taskId == Self.refusesDeadlineTaskID {
            throw APIError.serverError(400, "Deadlines are not permitted on recurring tasks")
        }
        return try await updateTask(listId: listId, taskId: taskId, task: task)
    }

    func deleteTask(listId: String, taskId: String) async throws {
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

/// `--testing-window --offline`: every call fails the way `GoogleTasksAPI`
/// does with no connection.
actor OfflineTestingWindowTasksAPI: TasksAPIProtocol {
    private func offline() -> APIError {
        .networkError(URLError(.notConnectedToInternet))
    }

    func listTaskLists() async throws -> [TaskList] { throw offline() }
    func createTaskList(title: String) async throws -> TaskList { throw offline() }
    func renameTaskList(listId: String, title: String) async throws -> TaskList { throw offline() }
    func deleteTaskList(listId: String) async throws { throw offline() }
    func listTasks(listId: String, showCompleted: Bool, showHidden: Bool) async throws -> [TaskItem] { throw offline() }
    func createTask(listId: String, title: String, notes: String?, due: String?, parentId: String?) async throws -> TaskItem {
        throw offline()
    }
    func updateTask(listId: String, taskId: String, task: TaskItem) async throws -> TaskItem { throw offline() }
    func deleteTask(listId: String, taskId: String) async throws { throw offline() }
    func moveTask(
        listId: String,
        taskId: String,
        parentId: String?,
        previousTaskId: String?,
        destinationListId: String?
    ) async throws -> TaskItem {
        throw offline()
    }
}

/// `--testing-window --offline-queue`, and the iOS app's `--conflict`: the seeded fake behind a network
/// switch. Writes take a moment so the sync progress bar can be seen, and
/// every task carries an `updated` stamp so a change "on another device"
/// is caught as a conflict.
actor QueueTestingWindowTasksAPI: TasksAPIProtocol {
    private let inner = TestingWindowTasksAPI()
    private var isOffline = false
    private var stamps: [String: String] = [:]
    private var writeCount = 0
    private static let seededStamp = "2026-01-01T00:00:00.000Z"

    func setOffline(_ offline: Bool) {
        isOffline = offline
    }

    func editElsewhere(taskID: String, in listID: String, title: String) async {
        guard var task = try? await inner.listTasks(listId: listID, showCompleted: true, showHidden: true)
            .first(where: { $0.id == taskID })
        else { return }
        task.title = title
        _ = try? await inner.updateTask(listId: listID, taskId: taskID, task: task)
        stamps[taskID] = "2026-01-02T00:00:00.000Z"
    }

    private func checkOnline() throws {
        if isOffline { throw APIError.networkError(URLError(.notConnectedToInternet)) }
    }

    private func write() async throws {
        try checkOnline()
        try? await Task.sleep(for: .milliseconds(700))
        try checkOnline()
        writeCount += 1
    }

    private func stamped(_ task: TaskItem) -> TaskItem {
        task.with(updated: .some(stamps[task.id] ?? Self.seededStamp))
    }

    private func restamp(_ task: TaskItem) -> TaskItem {
        stamps[task.id] = String(format: "2026-01-03T00:00:%02d.000Z", writeCount % 60)
        return stamped(task)
    }

    func listTaskLists() async throws -> [TaskList] {
        try checkOnline()
        return try await inner.listTaskLists()
    }

    func createTaskList(title: String) async throws -> TaskList {
        try await write()
        return try await inner.createTaskList(title: title)
    }

    func renameTaskList(listId: String, title: String) async throws -> TaskList {
        try await write()
        return try await inner.renameTaskList(listId: listId, title: title)
    }

    func deleteTaskList(listId: String) async throws {
        try await write()
        try await inner.deleteTaskList(listId: listId)
    }

    func listTasks(listId: String, showCompleted: Bool, showHidden: Bool) async throws -> [TaskItem] {
        try checkOnline()
        return try await inner.listTasks(listId: listId, showCompleted: showCompleted, showHidden: showHidden).map(stamped)
    }

    func createTask(listId: String, title: String, notes: String?, due: String?, parentId: String?) async throws -> TaskItem {
        try await write()
        return restamp(try await inner.createTask(listId: listId, title: title, notes: notes, due: due, parentId: parentId))
    }

    func updateTask(listId: String, taskId: String, task: TaskItem) async throws -> TaskItem {
        try await write()
        return restamp(try await inner.updateTask(listId: listId, taskId: taskId, task: task))
    }

    func updateTask(listId: String, taskId: String, task: TaskItem, changesDeadline: Bool) async throws -> TaskItem {
        try await write()
        return restamp(try await inner.updateTask(
            listId: listId,
            taskId: taskId,
            task: task,
            changesDeadline: changesDeadline
        ))
    }

    func deleteTask(listId: String, taskId: String) async throws {
        try await write()
        try await inner.deleteTask(listId: listId, taskId: taskId)
    }

    func moveTask(
        listId: String,
        taskId: String,
        parentId: String?,
        previousTaskId: String?,
        destinationListId: String?
    ) async throws -> TaskItem {
        try await write()
        return restamp(try await inner.moveTask(
            listId: listId,
            taskId: taskId,
            parentId: parentId,
            previousTaskId: previousTaskId,
            destinationListId: destinationListId
        ))
    }
}

extension TestingWindowAccountProvider {
    /// `--view`: one list of the first account and the whole second account.
    /// `--view-clash`: made here, with the name of the synced one.
    static let clashingView = SavedView(
        id: UUID(uuidString: "5EEDED00-0000-4000-8000-000000000003") ?? UUID(),
        name: "From another device",
        members: [SavedViewAccountMember(accountID: secondAccountID, includesAllLists: true, listIDs: [])],
        searchText: "",
        showsCompleted: false,
        sort: .title,
        defaultListID: nil
    )

    static let seededView = SavedView(
        // The same in every launch: the iOS widget remembers it.
        id: UUID(uuidString: "5EEDED00-0000-4000-8000-000000000001") ?? UUID(),
        name: "Due Dates and Work",
        members: [
            SavedViewAccountMember(accountID: firstAccountID, includesAllLists: false, listIDs: ["seeded-due-dates"]),
            SavedViewAccountMember(accountID: secondAccountID, includesAllLists: true, listIDs: []),
        ],
        searchText: "",
        showsCompleted: true,
        sort: .byList,
        defaultListID: "seeded-due-dates"
    )
}
