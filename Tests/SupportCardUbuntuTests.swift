import XCTest
@testable import TaskMenu

/// The thank-you card's counts. The Mac's `SupportCardTests` has the rest.
final class SupportCardUbuntuTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor
    func testItShowsOnceAfterFiftyTasksAndTwoWeeks() async throws {
        let name = "SupportCardUbuntuTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let card = SupportCard(userDefaults: defaults)
        card.popoverOpened(at: start)
        for _ in 0..<49 { card.taskToggled(isCompleted: true) }
        card.popoverOpened(at: start + 20 * 86_400)
        XCTAssertFalse(card.isShown, "49 tasks")
        card.taskToggled(isCompleted: true)
        XCTAssertFalse(card.isShown, "never while the tasks are open")
        card.popoverOpened(at: start + 13 * 86_400)
        XCTAssertFalse(card.isShown, "under two weeks")

        let relaunched = SupportCard(userDefaults: defaults)
        relaunched.popoverOpened(at: start + 14 * 86_400)
        XCTAssertTrue(relaunched.isShown)
        relaunched.answer()
        for _ in 0..<60 { relaunched.taskToggled(isCompleted: true) }
        relaunched.popoverOpened(at: start + 100 * 86_400)
        XCTAssertFalse(relaunched.isShown)
    }

    @MainActor
    func testTickingATaskCountsAndUndoingItTakesItBack() async throws {
        let options = LaunchOptions(arguments: ["taskmenu", "--testing-window"])
        nonisolated(unsafe) let reminderDefaults = try XCTUnwrap(UserDefaults(suiteName: "SupportCardUbuntuTests"))
        let reminders = ReminderSchedule(defaults: reminderDefaults, show: { _ in }, withdraw: { _ in })
        let state = AppStateFactory.make(options, reminders: reminders)
        await state.loadTaskLists()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TaskMenu.TestingWindow"))
        let count = { defaults.integer(forKey: Constants.UserDefaults.supportCardCompletionsKey) }
        let before = count()
        let task = try XCTUnwrap(state.tasks.first { !$0.isCompleted })
        await state.toggleTask(task)
        XCTAssertEqual(count(), before + 1)
        await state.toggleTask(task)
        XCTAssertEqual(count(), before)
    }
}
