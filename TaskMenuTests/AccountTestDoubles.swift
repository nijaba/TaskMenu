import Foundation
@testable import TaskMenu

/// In-memory Tasks API for one fake Google account. Records which list IDs
/// each call targeted, and can reject every call as unauthorized.
actor AccountFakeTasksAPI: TasksAPIProtocol {
    private(set) var lists: [TaskList]
    private var tasksByListID: [String: [TaskItem]]
    private(set) var calls: [String] = []
    var rejectsAsUnauthorized = false
    private var nextID = 0

    init(lists: [TaskList], tasksByListID: [String: [TaskItem]] = [:]) {
        self.lists = lists
        self.tasksByListID = tasksByListID
    }

    /// This list's tasks do not arrive before the request is cancelled.
    private var stalledListID: String?
    func stall(listID: String) { stalledListID = listID }

    func setTasks(_ tasks: [TaskItem], for listID: String) { tasksByListID[listID] = tasks }

    private var isOffline = false
    func setOffline(_ value: Bool) { isOffline = value }

    /// Tasks arrive this much later, so after another account's answer.
    private var tasksDelay: Duration?
    func delayTasks(by delay: Duration?) { tasksDelay = delay }

    func setRejectsAsUnauthorized(_ value: Bool) {
        rejectsAsUnauthorized = value
    }

    func recordedCalls() -> [String] { calls }

    /// The lists whose tasks were asked for, in order.
    var fetchedLists: [String] {
        calls.filter { $0.hasPrefix("listTasks:") }.map { String($0.dropFirst("listTasks:".count)) }
    }

    private func record(_ call: String) throws {
        calls.append(call)
        if isOffline { throw APIError.networkError(URLError(.notConnectedToInternet)) }
        if rejectsAsUnauthorized { throw APIError.unauthorized }
    }

    func listTaskLists() async throws -> [TaskList] {
        try record("listTaskLists")
        return lists
    }

    func renameTaskList(listId: String, title: String) async throws -> TaskList {
        try record("renameTaskList \(listId)")
        guard let index = lists.firstIndex(where: { $0.id == listId }) else { throw APIError.serverError(404, nil) }
        lists[index].title = title
        return lists[index]
    }

    func deleteTaskList(listId: String) async throws {
        try record("deleteTaskList \(listId)")
        lists.removeAll { $0.id == listId }
        tasksByListID[listId] = nil
    }

    func createTaskList(title: String) async throws -> TaskList {
        try record("createTaskList")
        nextID += 1
        let list = TaskList(id: "created-list-\(nextID)", title: title, selfLink: nil, updated: nil)
        lists.append(list)
        tasksByListID[list.id] = []
        return list
    }

    func listTasks(listId: String, showCompleted: Bool, showHidden: Bool) async throws -> [TaskItem] {
        try record("listTasks:\(listId)")
        if listId == stalledListID { try await Task.sleep(for: .seconds(60)) }
        if let tasksDelay { try await Task.sleep(for: tasksDelay) }
        return tasksByListID[listId] ?? []
    }

    func createTask(listId: String, title: String, notes: String?, due: String?, parentId: String?) async throws -> TaskItem {
        try record("createTask:\(listId)")
        nextID += 1
        let task = TaskItem(
            id: "created-task-\(nextID)", title: title, notes: notes, status: .needsAction, due: due,
            selfLink: nil, parent: parentId, position: nil, updated: nil
        )
        tasksByListID[listId, default: []].insert(task, at: 0)
        return task
    }

    func updateTask(listId: String, taskId: String, task: TaskItem) async throws -> TaskItem {
        try record("updateTask:\(listId)")
        if let index = tasksByListID[listId]?.firstIndex(where: { $0.id == taskId }) {
            tasksByListID[listId]?[index] = task
        }
        return task
    }

    func deleteTask(listId: String, taskId: String) async throws {
        try record("deleteTask:\(listId)")
        tasksByListID[listId]?.removeAll { $0.id == taskId }
    }

    func moveTask(
        listId: String,
        taskId: String,
        parentId: String?,
        previousTaskId: String?,
        destinationListId: String?
    ) async throws -> TaskItem {
        try record("moveTask:\(listId)->\(destinationListId ?? listId)")
        guard let task = tasksByListID[listId]?.first(where: { $0.id == taskId }) else {
            throw APIError.serverError(404, "Task not found")
        }
        return task
    }
}

/// `GoogleAccountProviding` that hands out prepared sessions.
@MainActor
final class FakeGoogleAccountProvider: GoogleAccountProviding {
    var accountOrder: [String]
    var defaultAccountID: String?
    var stored: [GoogleAccountSession]
    /// Returned by the next `signInAccount()`; nil throws.
    var nextSignIn: GoogleAccountSession?
    private(set) var removedAccountIDs: [String?] = []
    private(set) var signInCount = 0

    init(stored: [GoogleAccountSession] = [], accountOrder: [String] = [], defaultAccountID: String? = nil) {
        self.stored = stored
        self.accountOrder = accountOrder
        self.defaultAccountID = defaultAccountID
    }

    func storedSessions(excluding accountID: String?) -> [GoogleAccountSession] {
        stored.filter { $0.accountID != accountID }
    }

    func signInAccount() async throws -> GoogleAccountSession {
        signInCount += 1
        guard let nextSignIn else { throw GoogleAccountError.accountNotIdentified }
        return nextSignIn
    }

    func removeAccount(_ session: GoogleAccountSession) async -> Bool {
        removedAccountIDs.append(session.accountID)
        return true
    }

    func saveOrder(_ accountIDs: [String]) {
        accountOrder = accountIDs
    }

    func setDefaultAccount(_ accountID: String) {
        defaultAccountID = accountID
    }
}

enum AccountTestData {
    static let accountA = "100000000000000000011"
    static let accountB = "100000000000000000022"
    static let accountC = "100000000000000000033"
    static let emailA = "first@example.com"
    static let emailB = "second@example.com"
    static let emailC = "third@example.com"

    static func list(_ id: String, _ title: String) -> TaskList {
        TaskList(id: id, title: title, selfLink: nil, updated: nil)
    }

    static func task(_ id: String, due: String? = nil, status: TaskItem.TaskStatus = .needsAction) -> TaskItem {
        TaskItem(
            id: id, title: "Task \(id)", notes: nil, status: status, due: due,
            selfLink: nil, parent: nil, position: nil, updated: nil
        )
    }
}
