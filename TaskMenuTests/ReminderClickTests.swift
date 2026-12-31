import AppKit
import XCTest
@testable import TaskMenu

/// A clicked due-date reminder opens its task: what is asked of the app, and
/// the task in the popover's list and in the window's editor pane.
@MainActor
final class ReminderClickTests: XCTestCase {
    private final class Presenter: ReminderTaskPresenting {
        var events: [String] = []
        func presentForReminder() { events.append("present") }
        func openTask(_ taskID: String, inList listID: String) async { events.append("open \(taskID) in \(listID)") }
    }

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

    private static let prefix = Constants.Notifications.dueDateIdentifierPrefix

    private func route(
        _ identifier: String,
        isSignedIn: Bool = true,
        lists: [String] = ["home"],
        afterBootstrap: [String]? = nil
    ) async -> [String] {
        let list = { (id: String) in TaskList(id: id, title: id, selfLink: nil, updated: nil) }
        let app = TaskWidgetDeepLinkRoutingTests.FakeDeepLinkAppState(isSignedIn: isSignedIn, taskLists: lists.map(list))
        app.taskListsAfterBootstrap = afterBootstrap.map { $0.map(list) }
        let presenter = Presenter()
        await ReminderClickRouter.route(
            identifier: identifier,
            activate: { presenter.events.append("activate") },
            appState: app,
            presenter: presenter
        )
        return presenter.events
    }

    func testOpensTheTaskInItsList() async {
        let events = await route("\(Self.prefix).account.home.milk")
        XCTAssertEqual(events, ["activate", "present", "open milk in home"])
        let withoutAccount = await route("\(Self.prefix).home.milk")
        XCTAssertEqual(withoutAccount, events)
    }

    func testAClickThatLaunchedTheAppLoadsTheListsFirst() async {
        let events = await route("\(Self.prefix).home.milk", lists: [], afterBootstrap: ["home"])
        XCTAssertEqual(events, ["activate", "present", "open milk in home"])
    }

    func testOnlyShowsTheAppWhenTheListIsGoneOrSignedOut() async {
        let gone = await route("\(Self.prefix).work.report")
        XCTAssertEqual(gone, ["activate", "present"])
        let signedOut = await route("\(Self.prefix).home.milk", isSignedIn: false, lists: [])
        XCTAssertEqual(signedOut, ["activate", "present"])
    }

    func testOtherNotificationsDoNothing() async {
        let events = await route("something.else")
        XCTAssertEqual(events, [])
    }

    // MARK: - Opening the task

    private func showPopoverContent(_ state: AppState) async throws -> (TaskPopoverViewController, TaskListAppKitViewController) {
        let content = TaskPopoverViewController(appState: state, onRequestClose: {})
        let window = NSWindow(contentViewController: content)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.layoutIfNeeded()
        await WindowTestSupport.settle()
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        list.prefersReducedMotion = { true }
        return (content, list)
    }

    /// A task of a list that is not on screen.
    private func otherTask(in state: AppState) async throws -> (listID: String, task: TaskItem) {
        let listID = try XCTUnwrap(state.taskLists.last?.id)
        XCTAssertNotEqual(listID, state.primaryPane.selectedListId)
        let first = try XCTUnwrap(state.primaryPane.selectedListId)
        await state.selectList(listID)
        let task = try XCTUnwrap(state.tasks.first { !$0.isCompleted })
        await state.selectList(first)
        return (listID, task)
    }

    func testPopoverSwitchesListAndOpensTheEditor() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let other = try await otherTask(in: state)
        let (content, list) = try await showPopoverContent(state)

        await content.openTask(other.task.id, inList: other.listID)
        await WindowTestSupport.settle()
        XCTAssertEqual(state.primaryPane.selectedListId, other.listID)
        XCTAssertEqual(list.openEditor?.taskID, other.task.id)
    }

    func testPopoverSavesTheOpenEditorInItsOwnListFirst() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let other = try await otherTask(in: state)
        let firstListID = try XCTUnwrap(state.primaryPane.selectedListId)
        let (content, list) = try await showPopoverContent(state)
        let edited = try XCTUnwrap(state.tasks.first { !$0.isCompleted && $0.parent == nil })
        list.presentTaskDetail(for: edited)
        await WindowTestSupport.settle()
        list.openEditor?.titleField.stringValue = "Typed before the click"

        await content.openTask(other.task.id, inList: other.listID)
        await WindowTestSupport.settle()
        XCTAssertEqual(list.openEditor?.taskID, other.task.id)
        XCTAssertNil(state.errorMessage)
        await state.selectList(firstListID)
        XCTAssertEqual(state.tasks.first { $0.id == edited.id }?.title, "Typed before the click")
    }

    func testAReminderOfTheOpenTaskLeavesItsEditorAlone() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let (content, list) = try await showPopoverContent(state)
        let task = try XCTUnwrap(state.tasks.first { !$0.isCompleted })
        list.presentTaskDetail(for: task)
        await WindowTestSupport.settle()
        let editor = try XCTUnwrap(list.openEditor)
        editor.titleField.stringValue = "Half typed"

        await content.openTask(task.id, inList: try XCTUnwrap(state.selectedListId))
        XCTAssertTrue(list.openEditor === editor)
        XCTAssertEqual(editor.titleField.stringValue, "Half typed")
    }

    func testATaskThatIsGoneShowsItsList() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let other = try await otherTask(in: state)
        let (content, list) = try await showPopoverContent(state)
        await content.openTask("deleted-elsewhere", inList: other.listID)
        await WindowTestSupport.settle()
        XCTAssertEqual(state.primaryPane.selectedListId, other.listID)
        XCTAssertNil(list.openEditor)
        XCTAssertNil(state.errorMessage)
    }

    func testWindowOpensItInTheEditorPaneAndSavesTheOneBefore() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let other = try await otherTask(in: state)
        let firstListID = try XCTUnwrap(state.primaryPane.selectedListId)
        let controller = TaskWindowController(
            appState: state, frameAutosaveName: nil, contentSize: NSSize(width: 800, height: 600)
        )
        windows.append(try XCTUnwrap(controller.window))
        controller.show()
        controller.window?.layoutIfNeeded()
        await WindowTestSupport.settle()
        XCTAssertTrue(controller.isShown)
        let content = try XCTUnwrap(controller.window?.contentViewController)
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        let editor = try XCTUnwrap(content.children.lazy.compactMap { $0 as? WindowEditorPaneViewController }.first)
        let edited = try XCTUnwrap(state.tasks.first { !$0.isCompleted && $0.parent == nil })
        list.selectTasks(withIDs: [edited.id])
        await WindowTestSupport.settle()
        editor.detail?.titleField.stringValue = "Typed in the window"

        await controller.openTask(other.task.id, inList: other.listID)
        await WindowTestSupport.settle()
        XCTAssertEqual(editor.taskID, other.task.id)
        XCTAssertEqual(list.selectedTaskIDs, [other.task.id])
        XCTAssertNil(state.errorMessage)
        await state.selectList(firstListID)
        XCTAssertEqual(state.tasks.first { $0.id == edited.id }?.title, "Typed in the window")
    }
}
