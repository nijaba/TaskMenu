import AppKit
import XCTest
@testable import TaskMenu

/// Opening the task editor never narrows the pane it opens in: the pane, and
/// the editor pushed over it, keep the full width the window or popover gives
/// that pane. A filling editor is narrower than the popover's fixed one, and
/// the root stack's `.width` alignment alone let the pane shrink to it,
/// leaving a blank strip on the left and pushing two lists sideways.
@MainActor
final class EditorPaneWidthTests: XCTestCase {
    private var isolated: IsolatedDefaults!
    private var windows: [NSWindow] = []
    private var controllers: [TaskWindowController] = []

    override func setUp() async throws {
        isolated = IsolatedDefaults()
    }

    override func tearDown() async throws {
        controllers.forEach { $0.window?.orderOut(nil) }
        controllers = []
        windows.forEach { $0.orderOut(nil) }
        windows = []
        isolated.tearDown()
        isolated = nil
    }

    private func makeWindow(state: AppState, size: NSSize) async -> TaskWindowController {
        let controller = TaskWindowController(appState: state, frameAutosaveName: nil, contentSize: size)
        controllers.append(controller)
        controller.show()
        await settle(controller.window)
        return controller
    }

    private func settle(_ window: NSWindow?) async {
        window?.layoutIfNeeded()
        await WindowTestSupport.settle()
        window?.layoutIfNeeded()
        await WindowTestSupport.settle()
        window?.layoutIfNeeded()
    }

    /// Waits out the editor's slide-in, so its frame is where it lands.
    private func settleSlide(of list: TaskListAppKitViewController, in window: NSWindow?) async {
        for _ in 0..<60 {
            await settle(window)
            guard let detail = list.detailController,
                  let host = detail.view.superview?.superview
            else { return }
            if abs(detail.view.superview?.frame.minX ?? 0) < 0.5, host.bounds.width > 0 { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func frameInWindow(_ view: NSView) -> NSRect {
        view.convert(view.bounds, to: nil)
    }

    /// Two lists and no editor pane: an opened task slides over its own list.
    private static let twoListsWithoutEditor = WindowPaneLayout(root: .split(WindowPaneSplit(
        axis: .horizontal,
        children: [
            .leaf(WindowPaneLeaf(paneID: .primary, role: .list)),
            .leaf(WindowPaneLeaf(paneID: .secondary, role: .list))
        ],
        fractions: [0.5, 0.5]
    )))

    private func firstOpenTask(in pane: TaskListPane, state: AppState) throws -> TaskItem {
        try XCTUnwrap(state.rootTasks(in: pane).first { !$0.isCompleted }, "the pane has an open task")
    }

    private func assertEditorFills(_ list: TaskListAppKitViewController, x: CGFloat, width: CGFloat, file: StaticString = #filePath, line: UInt = #line) throws {
        let pane = frameInWindow(list.view)
        XCTAssertEqual(pane.minX, x, accuracy: 0.5, "pane x", file: file, line: line)
        XCTAssertEqual(pane.width, width, accuracy: 0.5, "pane width", file: file, line: line)
        let detail = try XCTUnwrap(list.detailController, file: file, line: line)
        let editor = frameInWindow(detail.view)
        XCTAssertEqual(editor.minX, x, accuracy: 0.5, "editor x", file: file, line: line)
        XCTAssertEqual(editor.width, width, accuracy: 0.5, "editor width", file: file, line: line)
    }

    func testTheEditorFillsACompactWindow() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = await makeWindow(state: state, size: NSSize(width: 520, height: 560))
        XCTAssertEqual(controller.layoutTier, .compact)
        let content = try XCTUnwrap(controller.window?.contentViewController)
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)

        list.presentTaskDetail(for: try firstOpenTask(in: state.primaryPane, state: state))
        await settleSlide(of: list, in: controller.window)

        try assertEditorFills(list, x: 0, width: 520)
    }

    func testTheEditorInTheRightListStaysInTheRightHalf() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.sideBySideListsEnabled = true
        state.windowPaneLayout = Self.twoListsWithoutEditor
        await WindowTestSupport.settle()
        let controller = await makeWindow(state: state, size: NSSize(width: 901, height: 560))
        let content = try XCTUnwrap(controller.window?.contentViewController)
        let lists = WindowTestSupport.listControllers(in: content)
        XCTAssertEqual(lists.count, 2)
        let left = try XCTUnwrap(lists.first)
        let right = try XCTUnwrap(lists.last)

        right.presentTaskDetail(for: try firstOpenTask(in: state.secondaryPane, state: state))
        await settleSlide(of: right, in: controller.window)

        XCTAssertEqual(frameInWindow(left.view).minX, 0, accuracy: 0.5)
        XCTAssertEqual(frameInWindow(left.view).width, 450, accuracy: 0.5)
        try assertEditorFills(right, x: 451, width: 450)
    }

    func testTheEditorInTheLeftListStaysInTheLeftHalf() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.sideBySideListsEnabled = true
        state.windowPaneLayout = Self.twoListsWithoutEditor
        await WindowTestSupport.settle()
        let controller = await makeWindow(state: state, size: NSSize(width: 901, height: 560))
        let content = try XCTUnwrap(controller.window?.contentViewController)
        let lists = WindowTestSupport.listControllers(in: content)
        let left = try XCTUnwrap(lists.first)
        let right = try XCTUnwrap(lists.last)

        left.presentTaskDetail(for: try firstOpenTask(in: state.primaryPane, state: state))
        await settleSlide(of: left, in: controller.window)

        try assertEditorFills(left, x: 0, width: 450)
        XCTAssertEqual(frameInWindow(right.view).minX, 451, accuracy: 0.5)
        XCTAssertEqual(frameInWindow(right.view).width, 450, accuracy: 0.5)
    }

    func testTheEditorFillsThePopover() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let popover = TaskPopoverViewController(appState: state, host: .popover, onRequestClose: {})
        let host = NSWindow(contentViewController: popover)
        windows.append(host)
        popover.loadViewIfNeeded()
        await settle(host)
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: popover).first)

        list.presentTaskDetail(for: try firstOpenTask(in: state.primaryPane, state: state))
        await settleSlide(of: list, in: host)

        try assertEditorFills(list, x: 0, width: TaskMenuMetrics.popoverWidth)
    }
}
