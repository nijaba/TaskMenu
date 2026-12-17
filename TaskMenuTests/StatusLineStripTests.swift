import AppKit
import XCTest
@testable import TaskMenu

/// Offline used to stack two strips under the list, both starting with
/// "Offline": a red error strip for the saved copy and the queue's strip.
/// Now one status line says it, and the red strip is kept for errors.
@MainActor
final class StatusLineStripTests: OfflineEditTestCase {
    private func labels(in view: NSView) -> [String] {
        var found: [String] = []
        if let field = view as? NSTextField { found.append(field.stringValue) }
        for subview in view.subviews { found += labels(in: subview) }
        return found
    }

    private func hasDismissErrorButton(in view: NSView) -> Bool {
        if let button = view as? NSButton, button.accessibilityLabel() == "Dismiss error" { return true }
        return view.subviews.contains { hasDismissErrorButton(in: $0) }
    }

    private func settle() async {
        for _ in 0..<20 {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    func testOfflineWithAChangeWaitingShowsOneLineAndNoError() async throws {
        let state = await makeOfflineState()
        // A refresh while offline fails like a lost connection.
        await state.loadTaskLists()
        var task = try XCTUnwrap(liveTask("t3", in: state))
        task.title = "Book flights to Lisbon"
        await state.updateTask(task)

        let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
        let window = NSWindow(contentViewController: popover)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        await settle()

        let offlineLabels = labels(in: popover.view).filter { $0.hasPrefix("Offline") }
        XCTAssertEqual(offlineLabels, ["Offline · 1 change waiting"])
        XCTAssertNil(state.errorMessage)
        XCTAssertFalse(hasDismissErrorButton(in: popover.view), "no red strip for being offline")
    }

    func testARealErrorStillShowsTheRedStripAboveTheLine() async throws {
        let state = await makeOfflineState()
        var task = try XCTUnwrap(liveTask("t3", in: state))
        task.title = "Book flights to Lisbon"
        await state.updateTask(task)
        state.errorMessage = "Server error 500: Unknown"

        let popover = TaskPopoverViewController(appState: state, onRequestClose: {})
        let window = NSWindow(contentViewController: popover)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        await settle()

        let texts = labels(in: popover.view)
        XCTAssertTrue(texts.contains("Server error 500: Unknown"))
        XCTAssertTrue(texts.contains("Offline · 1 change waiting"))
        XCTAssertTrue(hasDismissErrorButton(in: popover.view))
    }
}
