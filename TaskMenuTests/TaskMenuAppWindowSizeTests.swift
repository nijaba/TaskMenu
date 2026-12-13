import AppKit
import XCTest
@testable import TaskMenu

/// `--window-size WxH`, the testing-window flag that opens the resizable
/// window at a given content size for screenshots.
@MainActor
final class TaskMenuAppWindowSizeTests: XCTestCase {
    func testParsesWidthByHeight() {
        XCTAssertEqual(
            TaskMenuApp.windowSize(arguments: ["TaskMenu", "--testing-window", "--window-size", "200x300"]),
            NSSize(width: 200, height: 300)
        )
    }

    func testIsNilWithoutTheFlagOrWithABadValue() {
        XCTAssertNil(TaskMenuApp.windowSize(arguments: ["TaskMenu", "--testing-window"]))
        XCTAssertNil(TaskMenuApp.windowSize(arguments: ["TaskMenu", "--window-size"]))
        XCTAssertNil(TaskMenuApp.windowSize(arguments: ["TaskMenu", "--window-size", "wide"]))
        XCTAssertNil(TaskMenuApp.windowSize(arguments: ["TaskMenu", "--window-size", "0x300"]))
        XCTAssertNil(TaskMenuApp.windowSize(arguments: ["TaskMenu", "--window-size", "200x"]))
    }

    func testParsesTheInitialSelectionCount() {
        XCTAssertEqual(TaskMenuApp.initialSelectionCount(arguments: ["TaskMenu", "--testing-window", "--select", "3"]), 3)
        XCTAssertNil(TaskMenuApp.initialSelectionCount(arguments: ["TaskMenu", "--testing-window"]))
        XCTAssertNil(TaskMenuApp.initialSelectionCount(arguments: ["TaskMenu", "--select"]))
        XCTAssertNil(TaskMenuApp.initialSelectionCount(arguments: ["TaskMenu", "--select", "0"]))
        XCTAssertNil(TaskMenuApp.initialSelectionCount(arguments: ["TaskMenu", "--select", "two"]))
    }
}
