import AppKit
import XCTest
@testable import TaskMenu

/// The opt-in resizable window: panel behavior (floats, all Spaces, frame
/// memory, minimum size), Keep on Top, the content stretching with the
/// window, the layout tier it picks, and the "…" menu entries that open the
/// window from the popover and toggle Keep on Top inside it.
@MainActor
final class TaskWindowControllerTests: XCTestCase {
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

    private func makeController(state: AppState, size: NSSize = NSSize(width: 320, height: 480)) -> TaskWindowController {
        let controller = TaskWindowController(
            appState: state,
            frameAutosaveName: nil,
            contentSize: size
        )
        controllers.append(controller)
        return controller
    }

    private func makeController(state: AppState, policy: FakeActivationPolicy) -> TaskWindowController {
        let controller = TaskWindowController(
            appState: state,
            frameAutosaveName: nil,
            activationPolicy: policy
        )
        controllers.append(controller)
        return controller
    }

    private func resize(_ controller: TaskWindowController, to size: NSSize) async {
        controller.window?.setContentSize(size)
        controller.window?.layoutIfNeeded()
        await WindowTestSupport.settle()
        controller.window?.layoutIfNeeded()
    }

    private func header(in controller: TaskWindowController) throws -> TaskListHeaderView {
        let content = try XCTUnwrap(controller.window?.contentView)
        return try XCTUnwrap(WindowTestSupport.descendants(of: TaskListHeaderView.self, in: content).first)
    }

    // MARK: - Panel

    func testWindowIsAResizableFloatingPanelOnEverySpaceExceptFullScreen() throws {
        let controller = makeController(state: WindowTestSupport.makeState(userDefaults: isolated.defaults))
        let panel = try XCTUnwrap(controller.window as? NSPanel)
        XCTAssertTrue(panel.styleMask.contains(.titled))
        XCTAssertTrue(panel.styleMask.contains(.resizable))
        XCTAssertTrue(panel.styleMask.contains(.closable))
        XCTAssertFalse(panel.styleMask.contains(.nonactivatingPanel))
        // A utility panel's title bar is about half as tall, leaving the room to the list.
        XCTAssertTrue(panel.styleMask.contains(.utilityWindow))
        XCTAssertFalse(panel.becomesKeyOnlyIfNeeded)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertFalse(panel.isReleasedWhenClosed)
        XCTAssertEqual(panel.level, .floating)
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
        // Every Space, but not over another app's full-screen window.
        XCTAssertFalse(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        XCTAssertEqual(panel.contentMinSize, NSSize(width: 160, height: 120))
        XCTAssertEqual(TaskWindowController.minimumContentSize, NSSize(width: 160, height: 120))
    }

    func testKeepOnTopFollowsTheSetting() async throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        state.windowKeepsOnTop = false
        let controller = makeController(state: state)
        XCTAssertEqual(controller.window?.level, .normal)
        state.windowKeepsOnTop = true
        await WindowTestSupport.settle()
        XCTAssertEqual(controller.window?.level, .floating)
    }

    func testFrameIsRememberedUnderItsAutosaveName() throws {
        XCTAssertEqual(TaskWindowController.defaultFrameAutosaveName, "TaskMenuWindow")
        let name = "TaskMenuWindow.tests.\(UUID().uuidString)"
        let controller = TaskWindowController(
            appState: WindowTestSupport.makeState(userDefaults: isolated.defaults),
            frameAutosaveName: name
        )
        controllers.append(controller)
        XCTAssertEqual(controller.window?.frameAutosaveName, name)
        NSWindow.removeFrame(usingName: name)
    }

    func testClosingThenTogglingShowsTheWindowAgain() throws {
        let controller = makeController(state: WindowTestSupport.makeState(userDefaults: isolated.defaults))
        controller.show()
        XCTAssertEqual(controller.window?.isVisible, true)
        controller.window?.performClose(nil)
        XCTAssertEqual(controller.window?.isVisible, false)
        controller.toggleVisibility()
        XCTAssertEqual(controller.window?.isVisible, true)
    }

    /// TaskMenu shows in the Dock and ⌘Tab only while the window is visible
    /// and not kept on top; a floating window needs neither. Otherwise it
    /// stays menu-bar-only.
    func testWithKeepOnTopOffTheAppIsInTheDockWhileTheWindowIsShown() async throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        state.windowKeepsOnTop = false
        let policy = FakeActivationPolicy()
        let controller = makeController(state: state, policy: policy)
        XCTAssertEqual(policy.policies, [])

        controller.show()
        XCTAssertEqual(policy.policies, [.regular])
        controller.window?.performClose(nil)
        XCTAssertEqual(policy.policies, [.regular, .accessory])

        controller.show()
        controller.hide()
        XCTAssertEqual(controller.window?.isVisible, false)
        XCTAssertEqual(policy.policies, [.regular, .accessory, .regular, .accessory])
    }

    func testWithKeepOnTopOnTheAppStaysMenuBarOnly() async throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        XCTAssertTrue(state.windowKeepsOnTop)
        let policy = FakeActivationPolicy()
        let controller = makeController(state: state, policy: policy)

        controller.show()
        controller.hide()
        controller.show()
        XCTAssertEqual(policy.policies, [])
    }

    func testTogglingKeepOnTopWhileShownSwitchesAtOnce() async throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        let policy = FakeActivationPolicy()
        let controller = makeController(state: state, policy: policy)
        controller.show()

        state.windowKeepsOnTop = false
        await WindowTestSupport.settle()
        XCTAssertEqual(policy.policies, [.regular])
        state.windowKeepsOnTop = true
        await WindowTestSupport.settle()
        XCTAssertEqual(policy.policies, [.regular, .accessory])
    }

    func testTogglingKeepOnTopWhileHiddenChangesNothing() async throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        let policy = FakeActivationPolicy()
        _ = makeController(state: state, policy: policy)

        state.windowKeepsOnTop = false
        await WindowTestSupport.settle()
        state.windowKeepsOnTop = true
        await WindowTestSupport.settle()
        XCTAssertEqual(policy.policies, [])
    }

    func testWithoutAPolicyControllerNothingSwitches() throws {
        // `--testing-window` is a regular app throughout and passes none.
        let controller = makeController(state: WindowTestSupport.makeState(userDefaults: isolated.defaults))
        controller.show()
        controller.hide()
        XCTAssertEqual(controller.window?.isVisible, false)
    }

    // MARK: - Layout

    func testContentStretchesWithTheWindow() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = makeController(state: state)
        controller.show()
        await resize(controller, to: NSSize(width: 420, height: 640))

        let content = try XCTUnwrap(controller.window?.contentViewController)
        XCTAssertEqual(content.view.frame.size, NSSize(width: 420, height: 640))
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        XCTAssertEqual(list.view.frame.width, 420)
        XCTAssertEqual(controller.window?.contentLayoutRect.size, NSSize(width: 420, height: 640))
    }

    func testTierFollowsTheSizeAndTinyReachesTheList() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = makeController(state: state, size: NSSize(width: 200, height: 300))
        controller.show()
        await resize(controller, to: NSSize(width: 200, height: 300))
        XCTAssertEqual(controller.layoutTier, .tiny)
        let content = try XCTUnwrap(controller.window?.contentViewController)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.isTiny), [true])

        await resize(controller, to: NSSize(width: 320, height: 500))
        XCTAssertEqual(controller.layoutTier, .compact)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.isTiny), [false])
    }

    func testCompactShowsTheListAlone() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = makeController(state: state)
        controller.show()
        await resize(controller, to: NSSize(width: 400, height: 500))
        XCTAssertEqual(controller.layoutTier, .compact)
        let content = try XCTUnwrap(controller.window?.contentViewController)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.showsEditorBeside), [false])
    }

    func testWideShowsTheEditorBesideTheList() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = makeController(state: state)
        controller.show()
        await resize(controller, to: NSSize(width: 700, height: 500))
        XCTAssertEqual(controller.layoutTier, .wide)
        let content = try XCTUnwrap(controller.window?.contentViewController)
        let lists = WindowTestSupport.listControllers(in: content)
        XCTAssertEqual(lists.count, 1)
        XCTAssertEqual(lists.first?.isTiny, false)
        XCTAssertEqual(lists.first?.showsEditorBeside, true)
        XCTAssertEqual(lists.first?.view.frame.width, 700)

        await resize(controller, to: NSSize(width: 400, height: 500))
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.showsEditorBeside), [false])
        // The editor must not hold the window open at the wide width.
        XCTAssertEqual(content.view.frame.width, 400)
    }

    /// Side by side needs the two-lists tier now; the wide tier shows the
    /// editor instead. (In PR A: two panes from the wide tier up.)
    func testSideBySideNeedsTheTwoListsTierAndNarrowerShowsOneList() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        state.sideBySideListsEnabled = true
        await WindowTestSupport.settle()
        let controller = makeController(state: state)
        controller.show()
        await resize(controller, to: NSSize(width: 1001, height: 600))
        XCTAssertEqual(controller.layoutTier, .twoLists)
        let content = try XCTUnwrap(controller.window?.contentViewController)
        let lists = WindowTestSupport.listControllers(in: content)
        XCTAssertEqual(lists.count, 2)
        XCTAssertEqual(lists.map(\.view.frame.width), [500, 500])
        XCTAssertEqual(lists.map(\.showsEditorBeside), [false, false])

        await resize(controller, to: NSSize(width: 700, height: 500))
        XCTAssertEqual(controller.layoutTier, .wide)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.showsEditorBeside), [true])

        await resize(controller, to: NSSize(width: 400, height: 500))
        XCTAssertEqual(controller.layoutTier, .compact)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).count, 1)

        await resize(controller, to: NSSize(width: 200, height: 300))
        XCTAssertEqual(controller.layoutTier, .tiny)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).count, 1)
    }

    func testTwoListsTierWithoutSideBySideIsWide() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = makeController(state: state)
        controller.show()
        await resize(controller, to: NSSize(width: 1000, height: 600))
        XCTAssertEqual(controller.layoutTier, .twoLists)
        let content = try XCTUnwrap(controller.window?.contentViewController)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.showsEditorBeside), [true])
    }

    // MARK: - "…" menu

    func testWindowMenuOffersKeepOnTop() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = makeController(state: state)
        controller.show()
        await WindowTestSupport.settle()
        let header = try header(in: controller)
        XCTAssertEqual(header.windowMenuItem, .keepOnTop(true))

        let menu = header.overflowMenu()
        let item = try XCTUnwrap(menu.items.first)
        XCTAssertEqual(item.title, "Keep on Top")
        XCTAssertEqual(item.state, .on)
        menu.performActionForItem(at: 0)
        XCTAssertFalse(state.windowKeepsOnTop)
        await WindowTestSupport.settle()
        XCTAssertEqual(try self.header(in: controller).windowMenuItem, .keepOnTop(false))
    }

    func testPopoverMenuOffersOpenInWindowAndKeepsItsFixedSize() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        var openCount = 0
        let popover = TaskPopoverViewController(
            appState: state,
            host: .popover,
            onRequestClose: {},
            onOpenInWindow: { openCount += 1 }
        )
        let host = NSWindow(contentViewController: popover)
        defer { host.orderOut(nil) }
        popover.loadViewIfNeeded()
        await WindowTestSupport.settle()

        XCTAssertEqual(popover.preferredContentSize, NSSize(width: 320, height: 480))
        let header = try XCTUnwrap(WindowTestSupport.descendants(of: TaskListHeaderView.self, in: popover.view).first)
        XCTAssertEqual(header.windowMenuItem, .openInWindow)
        let menu = header.overflowMenu()
        XCTAssertEqual(menu.items.first?.title, "Open in Window")
        menu.performActionForItem(at: 0)
        XCTAssertEqual(openCount, 1)
        XCTAssertEqual(popover.layoutTier, .compact)
    }
}
