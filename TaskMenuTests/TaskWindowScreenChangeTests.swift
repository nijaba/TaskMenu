import AppKit
import XCTest
@testable import TaskMenu

/// Moving the window to another screen keeps the size the user gave it;
/// only a maximized window takes the new screen's size.
@MainActor
final class TaskWindowScreenChangeTests: XCTestCase {
    private var isolated: IsolatedDefaults!
    private var controllers: [TaskWindowController] = []

    override func setUp() async throws {
        isolated = IsolatedDefaults()
    }

    override func tearDown() async throws {
        controllers.forEach { $0.window?.orderOut(nil) }
        controllers = []
        isolated.tearDown()
        isolated = nil
    }

    private func makeController(size: NSSize = NSSize(width: 500, height: 400)) -> TaskWindowController {
        let controller = TaskWindowController(
            appState: WindowTestSupport.makeState(userDefaults: isolated.defaults),
            frameAutosaveName: nil,
            contentSize: size
        )
        controllers.append(controller)
        return controller
    }

    private let bigScreen = NSRect(x: 0, y: 0, width: 2560, height: 1415)
    private let smallScreen = NSRect(x: 2560, y: 0, width: 1440, height: 875)

    // MARK: - Frame rule

    func testAWindowThatFitsKeepsItsSizeAndTopLeftCorner() {
        let current = NSRect(x: 2700, y: 300, width: 480, height: 500)
        let frame = TaskWindowController.frameAfterScreenChange(
            current: current,
            preferredSize: NSSize(width: 600, height: 500),
            isMaximized: false,
            visibleFrame: smallScreen
        )
        XCTAssertEqual(frame.size, NSSize(width: 600, height: 500))
        XCTAssertEqual(frame.minX, current.minX)
        XCTAssertEqual(frame.maxY, current.maxY)
    }

    func testAWindowWiderThanTheScreenIsClampedAndStaysOnIt() {
        let frame = TaskWindowController.frameAfterScreenChange(
            current: NSRect(x: 2600, y: 100, width: 2000, height: 600),
            preferredSize: NSSize(width: 2000, height: 600),
            isMaximized: false,
            visibleFrame: smallScreen
        )
        XCTAssertEqual(frame.width, smallScreen.width)
        XCTAssertEqual(frame.height, 600)
        XCTAssertTrue(smallScreen.contains(frame))
    }

    func testAMaximizedWindowFillsTheNewScreen() {
        let frame = TaskWindowController.frameAfterScreenChange(
            current: NSRect(x: 2600, y: 0, width: 2560, height: 1415),
            preferredSize: NSSize(width: 500, height: 400),
            isMaximized: true,
            visibleFrame: smallScreen
        )
        XCTAssertEqual(frame, smallScreen)
    }

    func testAMaximizedWindowMovedBackFillsTheBiggerScreen() {
        let frame = TaskWindowController.frameAfterScreenChange(
            current: smallScreen,
            preferredSize: NSSize(width: 500, height: 400),
            isMaximized: true,
            visibleFrame: bigScreen
        )
        XCTAssertEqual(frame, bigScreen)
    }

    // MARK: - Controller

    func testTheUsersSizeIsRestoredWhenTheScreenChanges() throws {
        let controller = makeController()
        let window = try XCTUnwrap(controller.window)
        let chosen = window.frame.size
        XCTAssertEqual(controller.preferredFrameSize, chosen)

        // macOS narrowed the window on its way to the other screen.
        var narrowed = window.frame
        narrowed.size.width -= 120
        window.setFrame(narrowed, display: false)

        controller.windowDidChangeScreen(Notification(name: NSWindow.didChangeScreenNotification, object: window))

        XCTAssertEqual(window.frame.width, chosen.width)
        XCTAssertEqual(controller.preferredFrameSize, chosen)
    }

    func testZoomingToTheScreenMarksTheWindowMaximizedAndZoomingBackClearsIt() throws {
        let controller = makeController()
        let window = try XCTUnwrap(controller.window)
        let visible = try XCTUnwrap(window.screen?.visibleFrame)
        XCTAssertFalse(controller.isMaximized)

        XCTAssertTrue(controller.windowShouldZoom(window, toFrame: visible))
        XCTAssertTrue(controller.isMaximized)

        let userFrame = NSRect(origin: visible.origin, size: controller.preferredFrameSize)
        XCTAssertTrue(controller.windowShouldZoom(window, toFrame: userFrame))
        XCTAssertFalse(controller.isMaximized)
    }

    func testAMaximizedWindowFillsItsScreenAfterTheScreenChanges() throws {
        let controller = makeController()
        let window = try XCTUnwrap(controller.window)
        let visible = try XCTUnwrap(window.screen?.visibleFrame)
        controller.isMaximized = true

        controller.windowDidChangeScreen(Notification(name: NSWindow.didChangeScreenNotification, object: window))

        XCTAssertEqual(window.frame, visible)
    }
}
