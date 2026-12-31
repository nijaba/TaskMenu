import AppKit
import XCTest
@testable import TaskMenu

/// The resizable window's text size: the fixed steps, ⌘+ ⌘− ⌘0 on
/// `AppState` (persisted, stopping at each end), rows and the editor that
/// grow with it, the "…" menu's Text Size items, and a popover that
/// follows the same size.
@MainActor
final class WindowTextSizeTests: XCTestCase {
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

    // MARK: - Steps

    func testStepsGoUpAndDownAndStopAtEachEnd() {
        XCTAssertEqual(WindowTextScale.bigger(than: 1.0), 1.15)
        XCTAssertEqual(WindowTextScale.smaller(than: 1.0), 0.9)
        XCTAssertNil(WindowTextScale.bigger(than: 2.0))
        XCTAssertNil(WindowTextScale.smaller(than: 0.8))
    }

    func testOddValuesSnapToTheClosestStep() {
        XCTAssertEqual(WindowTextScale.snapped(1.2), 1.15)
        XCTAssertEqual(WindowTextScale.snapped(9), 2.0)
        XCTAssertEqual(WindowTextScale.snapped(.nan), 1.0)
        XCTAssertEqual(WindowTextScale.percentLabel(1.15), "115%")
    }

    // MARK: - AppState

    func testBiggerSmallerAndResetArePersisted() {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        XCTAssertEqual(state.windowTextScale, 1.0)
        XCTAssertTrue(state.isWindowTextSizeDefault)

        state.increaseWindowTextSize()
        state.increaseWindowTextSize()
        XCTAssertEqual(state.windowTextScale, 1.3)
        XCTAssertEqual(isolated.defaults.double(forKey: Constants.UserDefaults.windowTextScaleKey), 1.3)
        XCTAssertEqual(WindowTestSupport.makeState(userDefaults: isolated.defaults).windowTextScale, 1.3)

        state.resetWindowTextSize()
        XCTAssertEqual(state.windowTextScale, 1.0)
        state.decreaseWindowTextSize()
        XCTAssertEqual(state.windowTextScale, 0.9)
    }

    func testCommandsStopAtTheEnds() {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        for _ in 0..<20 { state.increaseWindowTextSize() }
        XCTAssertEqual(state.windowTextScale, 2.0)
        XCTAssertFalse(state.canIncreaseWindowTextSize)
        for _ in 0..<20 { state.decreaseWindowTextSize() }
        XCTAssertEqual(state.windowTextScale, 0.8)
        XCTAssertFalse(state.canDecreaseWindowTextSize)
    }

    func testAStoredOddValueLoadsAsAStep() {
        isolated.defaults.set(1.6, forKey: Constants.UserDefaults.windowTextScaleKey)
        XCTAssertEqual(WindowTestSupport.makeState(userDefaults: isolated.defaults).windowTextScale, 1.5)
    }

    // MARK: - Rows

    func testRowsGrowWithTheTextSize() throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        state.tasks = [makeTask(id: "1")]
        let content = makeHostedContentView()
        content.render(appState: state, showCompleted: false, expandedCompletedSubtaskParentIDs: [])
        let outline = try XCTUnwrap(WindowTestSupport.descendants(of: NSOutlineView.self, in: content).first)
        XCTAssertEqual(outline.rect(ofRow: 0).height, 34)

        content.textScale = 1.5
        XCTAssertEqual(outline.rect(ofRow: 0).height, 51)
        let cell = try XCTUnwrap(outline.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let title = try XCTUnwrap(WindowTestSupport.descendants(of: NSTextField.self, in: cell).first { $0.stringValue == "Task 1" })
        XCTAssertEqual(title.font?.pointSize ?? 0, 19.5, accuracy: 0.01)
    }

    func testPreviewRowsKeepTheirShapeAtEveryScale() {
        XCTAssertEqual(TaskRowNotesPreviewLayout.rowHeight(previewLines: 0, scale: 1), 34)
        XCTAssertEqual(TaskRowNotesPreviewLayout.rowHeight(previewLines: 1, scale: 1), 45)
        XCTAssertEqual(TaskRowNotesPreviewLayout.rowHeight(previewLines: 1, scale: 2), 90)
    }

    // MARK: - Window

    func testTheWindowAppliesTheSizeAndFollowsChanges() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.increaseWindowTextSize()
        let controller = makeController(state: state)
        controller.show()
        await WindowTestSupport.settle()
        let content = try XCTUnwrap(controller.window?.contentViewController)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.textScale), [1.15])

        state.increaseWindowTextSize()
        await WindowTestSupport.settle()
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.textScale), [1.3])
    }

    func testThePopoverFollowsTheSameSize() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.increaseWindowTextSize()
        let popover = TaskPopoverViewController(appState: state, host: .popover, onRequestClose: {})
        popover.loadViewIfNeeded()
        await WindowTestSupport.settle()
        XCTAssertEqual(WindowTestSupport.listControllers(in: popover).map(\.textScale), [1.15])

        let bigger = NSMenuItem(title: "Bigger", action: #selector(TaskPopoverViewController.increaseTextSize(_:)), keyEquivalent: "+")
        XCTAssertTrue(popover.validateMenuItem(bigger))
        popover.increaseTextSize(nil)
        await WindowTestSupport.settle()
        XCTAssertEqual(state.windowTextScale, 1.3)
        XCTAssertEqual(WindowTestSupport.listControllers(in: popover).map(\.textScale), [1.3])
    }

    func testWindowMenuOffersTextSizeAfterKeepOnTop() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = makeController(state: state)
        controller.show()
        await WindowTestSupport.settle()
        let header = try header(in: controller)

        let menu = header.overflowMenu()
        let titles = menu.items.map(\.title)
        let keepOnTop = try XCTUnwrap(titles.firstIndex(of: "Keep on Top"))
        XCTAssertEqual(titles[keepOnTop + 1], "Text Size")
        let submenu = try XCTUnwrap(menu.items[keepOnTop + 1].submenu)
        XCTAssertEqual(
            submenu.items.map { $0.isSeparatorItem ? "-" : $0.title },
            ["Bigger", "Smaller", "Default Size", "-", "Now 100%"]
        )
        XCTAssertFalse(try XCTUnwrap(submenu.item(withTitle: "Default Size")).isEnabled)

        submenu.performActionForItem(at: 0)
        XCTAssertEqual(state.windowTextScale, 1.15)
    }

    // MARK: - Helpers

    private func makeController(state: AppState) -> TaskWindowController {
        let controller = TaskWindowController(
            appState: state,
            frameAutosaveName: nil,
            contentSize: NSSize(width: 520, height: 480)
        )
        controllers.append(controller)
        return controller
    }

    private func header(in controller: TaskWindowController) throws -> TaskListHeaderView {
        let content = try XCTUnwrap(controller.window?.contentView)
        return try XCTUnwrap(WindowTestSupport.descendants(of: TaskListHeaderView.self, in: content).first)
    }

    private func makeHostedContentView() -> TaskListContentView {
        let content = TaskListContentView()
        content.translatesAutoresizingMaskIntoConstraints = true
        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 400),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        host.contentView?.addSubview(content)
        content.frame = NSRect(x: 0, y: 0, width: 400, height: 400)
        content.layoutSubtreeIfNeeded()
        hostWindows.append(host)
        return content
    }

    private var hostWindows: [NSWindow] = []

    private func makeTask(id: String) -> TaskItem {
        TaskItem(
            id: id,
            title: "Task \(id)",
            notes: nil,
            status: .needsAction,
            due: nil,
            selfLink: nil,
            parent: nil,
            position: "1",
            updated: nil
        )
    }
}
