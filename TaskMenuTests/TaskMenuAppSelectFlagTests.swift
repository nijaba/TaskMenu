import AppKit
import XCTest
@testable import TaskMenu

/// `--select <n>`, the testing-window flag that starts with tasks selected.
@MainActor
final class TaskMenuAppSelectFlagTests: XCTestCase {
    func testParsesTheInitialSelectionCount() {
        XCTAssertEqual(TaskMenuApp.initialSelectionCount(arguments: ["TaskMenu", "--testing-window", "--select", "3"]), 3)
        XCTAssertNil(TaskMenuApp.initialSelectionCount(arguments: ["TaskMenu", "--testing-window"]))
        XCTAssertNil(TaskMenuApp.initialSelectionCount(arguments: ["TaskMenu", "--select"]))
        XCTAssertNil(TaskMenuApp.initialSelectionCount(arguments: ["TaskMenu", "--select", "0"]))
        XCTAssertNil(TaskMenuApp.initialSelectionCount(arguments: ["TaskMenu", "--select", "two"]))
    }
}
