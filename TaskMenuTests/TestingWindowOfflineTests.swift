import AppKit
import XCTest
@testable import TaskMenu

/// `--testing-window --offline` opens on the seeded lists restored from a
/// saved copy, so the offline launch can be seen without a real account.
@MainActor
final class TestingWindowOfflineTests: XCTestCase {
    func testOfflineTestingWindowOpensOnTheSavedSeededLists() async throws {
        let state = TaskMenuAppDelegate.makeTestingWindowAppState(arguments: ["TaskMenu", "--testing-window", "--offline"])

        XCTAssertTrue(state.isSignedIn)
        XCTAssertEqual(state.taskLists.map(\.id), ["seeded-list", "seeded-due-dates", "seeded-long-subtasks", "seeded-empty", "seeded-completed"])
        XCTAssertNotNil(state.savedTasksDate)
        XCTAssertEqual(state.primaryPane.selectedListId, "seeded-list")
        XCTAssertFalse(state.primaryPane.tasks.isEmpty, "the first list shows its saved tasks")

        // The first load fails like a lost connection: the saved copy stays
        // and the status line says offline.
        await state.refreshTasks()
        XCTAssertEqual(state.statusLine()?.kind, .offline, "after a refresh")
        await state.loadTaskLists()
        XCTAssertEqual(state.taskLists.count, 5)
        XCTAssertNil(state.errorMessage)
        XCTAssertEqual(state.statusLine()?.kind, .offline)
    }
}

extension TestingWindowOfflineTests {
    private func labels(in view: NSView) -> [String] {
        var found: [String] = []
        if let field = view as? NSTextField { found.append(field.stringValue) }
        for subview in view.subviews { found += labels(in: subview) }
        return found
    }

    /// The window shows the offline line once the first load fails.
    func testOfflineTestingWindowShowsTheOfflineLine() async throws {
        let state = TaskMenuAppDelegate.makeTestingWindowAppState(arguments: ["TaskMenu", "--testing-window", "--offline"])
        let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
        let window = NSWindow(contentViewController: popover)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        // What launching does once the window is up.
        await state.bootstrapSignedInState()
        for _ in 0..<40 {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(state.statusLine()?.kind, .offline, "the window's first load failed offline")
        XCTAssertEqual(labels(in: popover.view).filter { $0.hasPrefix("Offline") }.count, 1)
    }
}
