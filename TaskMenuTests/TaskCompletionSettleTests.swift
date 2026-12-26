import AppKit
import XCTest
@testable import TaskMenu

/// A click on a circle in the lists: it changes at once, the row stays for a
/// moment, then leaves. The change is sent at once, and a second click during
/// that moment undoes it.
@MainActor
final class TaskCompletionSettleTests: XCTestCase {
    private var isolated: IsolatedDefaults!
    private var windows: [NSWindow] = []

    override func setUp() async throws {
        isolated = IsolatedDefaults()
    }

    override func tearDown() async throws {
        windows.forEach { $0.orderOut(nil) }
        windows = []
        isolated.tearDown()
        isolated = nil
    }

    private func makeList(
        api: any TasksAPIProtocol = DemoTasksAPI(),
        settleDelay: TimeInterval
    ) async throws -> (state: AppState, list: TaskListAppKitViewController) {
        let state = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            api: api,
            userDefaults: isolated.defaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            globalHotKeys: FakeGlobalHotKeyService(),
            systemShortcuts: FakeSystemShortcuts()
        )
        state.isSignedIn = true
        await state.loadTaskLists()
        let list = TaskListAppKitViewController(
            appState: state, pane: state.primaryPane, onOpenSettings: {}, onRequestClose: {}
        )
        list.isInResizableWindow = true
        let size = NSSize(width: 340, height: 600)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        window.contentViewController = list
        window.setContentSize(size)
        windows.append(window)
        list.loadViewIfNeeded()
        window.layoutIfNeeded()
        await WindowTestSupport.settle()
        let content = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListContentView.self, in: list.view).first)
        content.settleDelay = settleDelay
        return (state, list)
    }

    private func isCompleted(_ id: String, in state: AppState) -> Bool? {
        state.primaryPane.tasks.first { $0.id == id }?.isCompleted
    }

    /// The circles shown, in row order: "+" ticked, "-" open.
    private func circles(in list: TaskListAppKitViewController) throws -> [String] {
        let outline = try XCTUnwrap(WindowTestSupport.descendants(of: NSOutlineView.self, in: list.view).first)
        return (0..<outline.numberOfRows).compactMap { row in
            guard let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: true) else { return nil }
            for button in WindowTestSupport.descendants(of: NSButton.self, in: cell) {
                guard let label = button.toolTip, label.hasPrefix("Mark ") else { continue }
                if label.hasSuffix(" incomplete") { return "+" + label.dropFirst(5).dropLast(11) }
                if label.hasSuffix(" complete") { return "-" + label.dropFirst(5).dropLast(9) }
            }
            return nil
        }
    }

    private func click(_ title: String, in list: TaskListAppKitViewController) throws {
        let buttons = WindowTestSupport.descendants(of: NSButton.self, in: list.view)
        let button = buttons.first { ["Mark \(title) complete", "Mark \(title) incomplete"].contains($0.toolTip) }
        try XCTUnwrap(button).performClick(nil)
    }

    private let openRows = [
        "-Write up standup notes", "-Review the pull request queue", "-Sync the API client changes",
        "-Leave notes on the test plan", "-Send last month’s invoice", "-Afternoon walk",
    ]

    func testAClickTicksAtOnceAndTheRowLeavesLater() async throws {
        let (state, list) = try await makeList(settleDelay: 0.6)
        XCTAssertEqual(try circles(in: list), openRows)

        try click("Send last month’s invoice", in: list)
        XCTAssertEqual(try circles(in: list)[4], "+Send last month’s invoice", "before the task has even changed")

        await WindowTestSupport.settle()
        XCTAssertEqual(isCompleted("today-invoice", in: state), true, "sent without waiting")
        XCTAssertEqual(try circles(in: list).count, 6, "the row is still in its place")
        XCTAssertEqual(try circles(in: list)[4], "+Send last month’s invoice")

        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(try circles(in: list).contains { $0.hasSuffix("invoice") }, "in the closed Completed group")
    }

    func testAParentTicksItsOpenSubtasksAndASecondClickUndoesAll() async throws {
        let (state, list) = try await makeList(settleDelay: 0.6)
        try click("Review the pull request queue", in: list)
        XCTAssertEqual(try circles(in: list).filter { $0.hasPrefix("+") }.count, 3)
        await WindowTestSupport.settle()
        XCTAssertEqual(isCompleted("today-review-api", in: state), true)

        try click("Review the pull request queue", in: list)
        XCTAssertEqual(try circles(in: list), openRows)
        try await Task.sleep(for: .milliseconds(900))
        for id in ["today-review", "today-review-api", "today-review-tests"] {
            XCTAssertEqual(isCompleted(id, in: state), false, id)
        }
        XCTAssertEqual(try circles(in: list), openRows)
    }

    /// The second click arrives while Google still has the first change.
    func testUndoingWhileTheChangeIsStillBeingSent() async throws {
        let api = RefusingTasksAPI(refuses: false, delay: .milliseconds(200))
        let (state, list) = try await makeList(api: api, settleDelay: 0.5)
        try click("Review the pull request queue", in: list)
        await WindowTestSupport.settle()
        try click("Review the pull request queue", in: list)
        XCTAssertEqual(try circles(in: list), openRows)

        try await Task.sleep(for: .milliseconds(2500))
        XCTAssertEqual(try circles(in: list), openRows)
        for task in try await api.listTasks(listId: "demo-today", showCompleted: true, showHidden: true)
        where task.id.hasPrefix("today-review") {
            XCTAssertFalse(task.isCompleted, "\(task.id) at Google")
            XCTAssertEqual(isCompleted(task.id, in: state), false, task.id)
        }
    }

    func testAChangeOfViewDoesNotWait() async throws {
        let (state, list) = try await makeList(settleDelay: 30)
        try click("Afternoon walk", in: list)
        await WindowTestSupport.settle()
        XCTAssertEqual(try circles(in: list).count, 6)

        state.primaryPane.searchText = "invoice"
        await WindowTestSupport.settle()
        XCTAssertEqual(try circles(in: list), ["-Send last month’s invoice"])
    }

    func testARefusedChangeOpensTheCircleAgain() async throws {
        let api = RefusingTasksAPI()
        let (state, list) = try await makeList(api: api, settleDelay: 0.3)
        try click("Afternoon walk", in: list)
        XCTAssertEqual(try circles(in: list).last, "+Afternoon walk")

        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(isCompleted("today-walk", in: state), false)
        XCTAssertEqual(try circles(in: list), openRows)
    }

    /// Google gets the tasks one after another; every circle ticks at once
    /// and none opens again while its task waits its turn.
    func testMarkingSeveralDoneTicksThemTogether() async throws {
        let api = RefusingTasksAPI(refuses: false, delay: .milliseconds(400))
        let (state, list) = try await makeList(api: api, settleDelay: 0.1)
        list.selectTasks(withIDs: ["today-standup", "today-invoice", "today-walk"])
        await WindowTestSupport.settle()
        try XCTUnwrap(WindowTestSupport.button(labeled: "Mark selected done", in: list.view)).performClick(nil)
        XCTAssertEqual(try circles(in: list).filter { $0.hasPrefix("+") }.count, 3)

        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(isCompleted("today-walk", in: state), false, "still waiting its turn")
        XCTAssertEqual(try circles(in: list).last, "+Afternoon walk")

        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(isCompleted("today-walk", in: state), true)
        XCTAssertFalse(try circles(in: list).contains { $0.hasPrefix("+") })
    }
}

/// The demo lists, with task changes refused or slow.
private actor RefusingTasksAPI: TasksAPIProtocol {
    private let demo = DemoTasksAPI()
    private let refuses: Bool
    private let delay: Duration

    init(refuses: Bool = true, delay: Duration = .zero) {
        self.refuses = refuses
        self.delay = delay
    }

    func listTaskLists() async throws -> [TaskList] { try await demo.listTaskLists() }
    func createTaskList(title: String) async throws -> TaskList { try await demo.createTaskList(title: title) }
    func renameTaskList(listId: String, title: String) async throws -> TaskList {
        try await demo.renameTaskList(listId: listId, title: title)
    }
    func deleteTaskList(listId: String) async throws { try await demo.deleteTaskList(listId: listId) }
    func listTasks(listId: String, showCompleted: Bool, showHidden: Bool) async throws -> [TaskItem] {
        try await demo.listTasks(listId: listId, showCompleted: showCompleted, showHidden: showHidden)
    }
    func createTask(listId: String, title: String, notes: String?, due: String?, parentId: String?) async throws -> TaskItem {
        try await demo.createTask(listId: listId, title: title, notes: notes, due: due, parentId: parentId)
    }
    func updateTask(listId: String, taskId: String, task: TaskItem) async throws -> TaskItem {
        if refuses { throw APIError.serverError(400, nil) }
        try await Task.sleep(for: delay)
        return try await demo.updateTask(listId: listId, taskId: taskId, task: task)
    }
    func deleteTask(listId: String, taskId: String) async throws { try await demo.deleteTask(listId: listId, taskId: taskId) }
    func moveTask(
        listId: String, taskId: String, parentId: String?, previousTaskId: String?, destinationListId: String?
    ) async throws -> TaskItem {
        try await demo.moveTask(
            listId: listId, taskId: taskId, parentId: parentId, previousTaskId: previousTaskId, destinationListId: destinationListId
        )
    }
    func setTaskCompleted(listId: String, taskId: String) async throws -> TaskItem {
        try await demo.setTaskCompleted(listId: listId, taskId: taskId)
    }
}
