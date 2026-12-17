#if DEBUG
import AppKit
import XCTest
@testable import TaskMenu

/// Debug builds' "Force Offline" switch: TaskMenu behaves as if the network
/// path were down while the Mac stays online, so offline mode can be tested on
/// a real account without turning off Wi-Fi.
@MainActor
final class ForceOfflineTests: OfflineEditTestCase {
    private func makeOnlineState() async -> AppState {
        let state = makeState()
        await state.loadTaskLists()
        return state
    }

    private func rename(_ id: String, to title: String, in state: AppState) async throws {
        var task = try XCTUnwrap(liveTask(id, in: state))
        task.title = title
        await state.updateTask(task)
    }

    func testForcingOfflineQueuesEditsWhileThePathIsUp() async throws {
        let state = await makeOnlineState()

        state.forcesOffline = true
        try await rename("t3", to: "Book flights to Lisbon", in: state)

        XCTAssertTrue(state.isOffline)
        XCTAssertEqual(state.pendingEditCount, 1)
        let writes = await api.writes
        XCTAssertTrue(writes.isEmpty, "nothing reaches Google while forced offline")
    }

    func testARefreshWhileForcedOfflineDoesNotSendTheQueue() async throws {
        let state = await makeOnlineState()
        state.forcesOffline = true
        try await rename("t3", to: "Book flights to Lisbon", in: state)

        await state.loadTaskLists()
        await state.refreshTasks(in: state.primaryPane)

        XCTAssertEqual(state.pendingEditCount, 1)
        let writes = await api.writes
        XCTAssertTrue(writes.isEmpty)
    }

    func testTurningTheSwitchOffSendsTheQueue() async throws {
        let state = await makeOnlineState()
        state.forcesOffline = true
        try await rename("t3", to: "Book flights to Lisbon", in: state)

        state.forcesOffline = false
        await state.waitForPendingEditSync()

        XCTAssertFalse(state.isOffline)
        XCTAssertEqual(state.pendingEditCount, 0)
        let titles = await api.serverTasks(in: "list1").map(\.title)
        XCTAssertTrue(titles.contains("Book flights to Lisbon"))
    }

    func testTurningTheSwitchOffKeepsARealOutage() async throws {
        let state = await makeOfflineState()
        state.forcesOffline = true
        try await rename("t3", to: "Book flights to Lisbon", in: state)

        state.forcesOffline = false

        XCTAssertTrue(state.isOffline, "the system path is still down")
        XCTAssertEqual(state.pendingEditCount, 1)
    }

    func testTheSwitchIsNotRemembered() async {
        let state = await makeOnlineState()
        state.forcesOffline = true

        let relaunched = makeState()

        XCTAssertFalse(relaunched.forcesOffline)
    }

    // MARK: --force-offline launch argument

    func testTheLaunchArgumentTurnsForceOfflineOn() {
        XCTAssertTrue(AppState.forcesOfflineAtLaunch(arguments: ["TaskMenu", "--force-offline"]))
        XCTAssertFalse(AppState.forcesOfflineAtLaunch(arguments: ["TaskMenu"]))
    }

    /// A launch forced offline opens on the saved copy and asks Google for
    /// nothing, the way a launch with no connection would.
    func testAForcedOfflineLaunchShowsSavedTasksWithoutAskingGoogle() async throws {
        let first = await makeOnlineState()
        await first.waitForTaskCacheSave()
        await api.editElsewhere("t1", in: "list1", title: "Changed on the web")

        let relaunched = makeState()
        relaunched.forcesOffline = true
        await relaunched.bootstrapSignedInState()
        await relaunched.refreshForMenuPresentation()
        await relaunched.refreshTasks()

        XCTAssertTrue(relaunched.isOffline)
        XCTAssertNotNil(relaunched.savedTasksDate, "the saved copy is what is shown")
        XCTAssertEqual(relaunched.tasks.first { $0.id == "t1" }?.title, "Buy milk", "Google was not asked")
        XCTAssertNotNil(relaunched.savedTasksDate)
        XCTAssertNil(relaunched.errorMessage, "offline is a state, not an error")
        XCTAssertEqual(relaunched.statusLine()?.kind, .offline)
        XCTAssertEqual(
            relaunched.statusLine()?.text.hasPrefix("Offline · showing tasks saved "),
            true,
            "the status line says the tasks are a saved copy, as with no connection"
        )
    }

    func testTurningForceOfflineOffAfterLaunchRefreshesFromGoogle() async throws {
        let first = await makeOnlineState()
        await first.waitForTaskCacheSave()
        await api.editElsewhere("t1", in: "list1", title: "Changed on the web")
        let relaunched = makeState()
        relaunched.forcesOffline = true
        await relaunched.bootstrapSignedInState()

        relaunched.forcesOffline = false
        await waitUntil { await MainActor.run { relaunched.savedTasksDate == nil } }

        XCTAssertFalse(relaunched.isOffline)
        XCTAssertNil(relaunched.errorMessage)
        XCTAssertNil(relaunched.statusLine(), "the saved-copy line goes away")
        XCTAssertEqual(relaunched.tasks.first { $0.id == "t1" }?.title, "Changed on the web")
    }

    // MARK: "…" menu

    func testTheOverflowMenuOffersForceOfflineWithItsState() throws {
        let header = TaskListHeaderView()
        var toggled = 0
        header.onToggleForceOffline = { toggled += 1 }

        header.isForcingOffline = false
        let off = try XCTUnwrap(header.overflowMenu().items.first { $0.title == "Force Offline" })
        XCTAssertEqual(off.state, .off)

        header.isForcingOffline = true
        let on = try XCTUnwrap(header.overflowMenu().items.first { $0.title == "Force Offline" })
        XCTAssertEqual(on.state, .on)

        let menu = header.overflowMenu()
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title == "Force Offline" })
        menu.performActionForItem(at: index)
        XCTAssertEqual(toggled, 1)
    }

    func testDemoModeHasNoForceOffline() {
        let header = TaskListHeaderView()
        header.isDemoMode = true

        XCTAssertFalse(header.overflowMenu().items.contains { $0.title == "Force Offline" })
    }
}
#endif
