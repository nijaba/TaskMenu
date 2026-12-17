import XCTest
@testable import TaskMenu

/// `--testing-window --offline` opens on the seeded lists restored from a
/// saved copy, so the offline launch can be seen without a real account.
@MainActor
final class TestingWindowOfflineTests: XCTestCase {
    func testOfflineTestingWindowOpensOnTheSavedSeededLists() throws {
        let state = TaskMenuAppDelegate.makeTestingWindowAppState(arguments: ["TaskMenu", "--testing-window", "--offline"])

        XCTAssertTrue(state.isSignedIn)
        XCTAssertEqual(state.taskLists.map(\.id), ["seeded-list", "seeded-due-dates", "seeded-long-subtasks", "seeded-empty"])
        XCTAssertNotNil(state.savedTasksDate)
        XCTAssertEqual(state.primaryPane.selectedListId, "seeded-list")
        XCTAssertFalse(state.primaryPane.tasks.isEmpty, "the first list shows its saved tasks")
        XCTAssertEqual(state.statusLine()?.kind, .offline)
    }
}
