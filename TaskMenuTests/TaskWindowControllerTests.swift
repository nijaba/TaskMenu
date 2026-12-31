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

    private func makeController(state: AppState, frontWindows: FakeFrontAppWindowProvider) -> TaskWindowController {
        let controller = TaskWindowController(
            appState: state,
            frameAutosaveName: nil,
            contentSize: NSSize(width: 320, height: 480),
            frontWindowProvider: frontWindows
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
        // Without it, a window first shown while the app is menu-bar-only
        // still lands on another app's full-screen Space, in front.
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenNone))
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

    // MARK: - Maximized windows of other apps

    func testStepsBehindAMaximizedWindowOfTheAppInFrontAndFloatsAgainAfter() throws {
        let frontWindows = FakeFrontAppWindowProvider()
        let controller = makeController(
            state: WindowTestSupport.makeState(userDefaults: isolated.defaults),
            frontWindows: frontWindows
        )
        controller.show()
        let panel = try XCTUnwrap(controller.window as? NSPanel)
        let visible = try XCTUnwrap(panel.screen?.visibleFrame)
        XCTAssertTrue(frontWindows.isObserving)
        XCTAssertEqual(panel.level, .floating)

        // Another app comes forward maximized: the window goes behind it.
        frontWindows.frontWindow = visible
        frontWindows.fire()
        XCTAssertTrue(controller.isBehindMaximizedWindow)
        XCTAssertEqual(panel.level, .normal)
        XCTAssertFalse(panel.isFloatingPanel)
        XCTAssertTrue(panel.isVisible)

        // That window is made smaller (or TaskMenu comes forward): float again.
        frontWindows.frontWindow = NSRect(x: visible.minX, y: visible.minY, width: visible.width / 2, height: visible.height)
        frontWindows.fire()
        XCTAssertFalse(controller.isBehindMaximizedWindow)
        XCTAssertEqual(panel.level, .floating)

        frontWindows.frontWindow = visible
        frontWindows.fire()
        frontWindows.frontWindow = nil
        frontWindows.fire()
        XCTAssertEqual(panel.level, .floating)
    }

    func testWithKeepOnTopOffNothingIsWatched() throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        state.windowKeepsOnTop = false
        let frontWindows = FakeFrontAppWindowProvider()
        let controller = makeController(state: state, frontWindows: frontWindows)
        controller.show()
        XCTAssertFalse(frontWindows.isObserving)
        frontWindows.frontWindow = try XCTUnwrap(controller.window?.screen?.visibleFrame)
        controller.refreshFrontWindowState()
        XCTAssertFalse(controller.isBehindMaximizedWindow)
        XCTAssertEqual(controller.window?.level, .normal)
    }

    func testHidingClosingOrTurningOffKeepOnTopStopsWatchingAndResets() async throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        let frontWindows = FakeFrontAppWindowProvider()
        let controller = makeController(state: state, frontWindows: frontWindows)
        XCTAssertFalse(frontWindows.isObserving, "Nothing is watched before the window shows")

        controller.show()
        frontWindows.frontWindow = try XCTUnwrap(controller.window?.screen?.visibleFrame)
        frontWindows.fire()
        XCTAssertTrue(controller.isBehindMaximizedWindow)

        controller.hide()
        XCTAssertFalse(frontWindows.isObserving)
        XCTAssertFalse(controller.isBehindMaximizedWindow)
        XCTAssertEqual(controller.window?.level, .floating)

        controller.show()
        XCTAssertTrue(controller.isBehindMaximizedWindow, "Showing checks the app in front at once")
        state.windowKeepsOnTop = false
        await WindowTestSupport.settle()
        XCTAssertFalse(frontWindows.isObserving)
        XCTAssertFalse(controller.isBehindMaximizedWindow)
        XCTAssertEqual(controller.window?.level, .normal)

        state.windowKeepsOnTop = true
        await WindowTestSupport.settle()
        XCTAssertTrue(frontWindows.isObserving)
        controller.window?.performClose(nil)
        XCTAssertFalse(frontWindows.isObserving)
    }

    func testOnlyANearlyFullScreenWindowCountsAsMaximized() {
        let visible = NSRect(x: 0, y: 0, width: 1512, height: 944)
        XCTAssertTrue(TaskWindowController.frontWindowFillsScreen(visible, visibleFrame: visible))
        // Zoomed past the edges, or tiled with macOS's margins.
        XCTAssertTrue(TaskWindowController.frontWindowFillsScreen(visible.insetBy(dx: -20, dy: -20), visibleFrame: visible))
        XCTAssertTrue(TaskWindowController.frontWindowFillsScreen(visible.insetBy(dx: 8, dy: 8), visibleFrame: visible))
        // Half-screen tile, a big but ordinary window, none, another screen.
        XCTAssertFalse(TaskWindowController.frontWindowFillsScreen(
            NSRect(x: 0, y: 0, width: 756, height: 944), visibleFrame: visible))
        XCTAssertFalse(TaskWindowController.frontWindowFillsScreen(
            NSRect(x: 100, y: 100, width: 1200, height: 700), visibleFrame: visible))
        XCTAssertFalse(TaskWindowController.frontWindowFillsScreen(nil, visibleFrame: visible))
        XCTAssertFalse(TaskWindowController.frontWindowFillsScreen(
            NSRect(x: 1512, y: 0, width: 1920, height: 1080), visibleFrame: visible))
    }

    func testWindowServerBoundsBecomeAppKitFrames() {
        // Top-left origin, y down, from the primary screen's top edge.
        XCTAssertEqual(
            SystemFrontAppWindowProvider.appKitFrame(
                windowServerBounds: CGRect(x: 0, y: 25, width: 1512, height: 957),
                primaryScreenHeight: 982
            ),
            NSRect(x: 0, y: 0, width: 1512, height: 957)
        )
        // A screen above the primary one has negative window-server y.
        XCTAssertEqual(
            SystemFrontAppWindowProvider.appKitFrame(
                windowServerBounds: CGRect(x: 200, y: -1080, width: 1920, height: 1080),
                primaryScreenHeight: 982
            ),
            NSRect(x: 200, y: 982, width: 1920, height: 1080)
        )
    }

    // MARK: - Switching Spaces

    /// macOS draws a window that is on every Space over all others while it
    /// slides from one Space to the next, so only a floating window may be.
    func testOnlyAFloatingWindowIsOnEverySpace() async throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        let controller = makeController(state: state)
        let panel = try XCTUnwrap(controller.window)
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces), "Keep on Top is on")

        state.windowKeepsOnTop = false
        await WindowTestSupport.settle()
        XCTAssertFalse(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenNone))

        state.windowKeepsOnTop = true
        await WindowTestSupport.settle()
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenNone))
    }

    func testShowingTheWindowLeavesItOnOneSpace() async throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        state.windowKeepsOnTop = false
        let controller = makeController(state: state)
        controller.isOnActiveSpace = { _ in true }
        controller.show()
        let panel = try XCTUnwrap(controller.window)
        await waitUntilNotOnEverySpace(panel)
        XCTAssertFalse(panel.collectionBehavior.contains(.canJoinAllSpaces))
    }

    func testBehindAMaximizedWindowItIsNotOnEverySpace() throws {
        let frontWindows = FakeFrontAppWindowProvider()
        let controller = makeController(
            state: WindowTestSupport.makeState(userDefaults: isolated.defaults),
            frontWindows: frontWindows
        )
        controller.show()
        let panel = try XCTUnwrap(controller.window)
        frontWindows.frontWindow = panel.screen?.visibleFrame
        frontWindows.fire()
        XCTAssertFalse(panel.collectionBehavior.contains(.canJoinAllSpaces))
        frontWindows.frontWindow = nil
        frontWindows.fire()
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
    }

    func testAfterASpaceSwitchTheWindowJoinsTheNewSpaceThenLeavesTheOthers() async throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        state.windowKeepsOnTop = false
        let controller = makeController(state: state)
        let panel = try XCTUnwrap(controller.window)
        // Shown without focus, which macOS would give it at any moment.
        panel.orderFrontRegardless()

        // Already there: nothing to do.
        controller.isOnActiveSpace = { _ in true }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        XCTAssertFalse(panel.collectionBehavior.contains(.canJoinAllSpaces))

        var hasJoined = false
        controller.isOnActiveSpace = { _ in hasJoined }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces), "Joins the new Space")
        hasJoined = true
        await waitUntilNotOnEverySpace(panel)
        XCTAssertFalse(panel.collectionBehavior.contains(.canJoinAllSpaces))
    }

    /// Another app's full-screen Space: the window can't join it.
    func testASpaceTheWindowCannotJoinDoesNotLeaveItOnEverySpace() async throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        state.windowKeepsOnTop = false
        let controller = makeController(state: state)
        let panel = try XCTUnwrap(controller.window)
        // Shown without focus, which macOS would give it at any moment.
        panel.orderFrontRegardless()
        controller.isOnActiveSpace = { _ in false }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        await waitUntilNotOnEverySpace(panel)
        XCTAssertFalse(panel.collectionBehavior.contains(.canJoinAllSpaces))
    }

    func testAHiddenWindowIgnoresASpaceSwitch() async throws {
        let state = WindowTestSupport.makeState(userDefaults: isolated.defaults)
        state.windowKeepsOnTop = false
        let controller = makeController(state: state)
        controller.isOnActiveSpace = { _ in false }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        XCTAssertEqual(controller.window?.isVisible, false)
        XCTAssertEqual(controller.window?.collectionBehavior.contains(.canJoinAllSpaces), false)
    }

    private func waitUntilNotOnEverySpace(_ window: NSWindow) async {
        for _ in 0..<100 where window.collectionBehavior.contains(.canJoinAllSpaces) {
            try? await Task.sleep(for: .milliseconds(20))
        }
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

        await resize(controller, to: NSSize(width: 520, height: 500))
        XCTAssertEqual(controller.layoutTier, .compact)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.isTiny), [false])
    }

    func testCompactShowsTheListAlone() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = makeController(state: state)
        controller.show()
        await resize(controller, to: NSSize(width: 520, height: 500))
        XCTAssertEqual(controller.layoutTier, .compact)
        let content = try XCTUnwrap(controller.window?.contentViewController)
        // Too narrow for list | editor (521 pt): one list, the editor slides over it.
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).count, 1)
        XCTAssertTrue(content.children.allSatisfy { !($0 is WindowEditorPaneViewController) })
    }

    func testWideShowsTheEditorPaneBesideTheList() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = makeController(state: state)
        controller.show()
        await resize(controller, to: NSSize(width: 700, height: 500))
        XCTAssertEqual(controller.layoutTier, .wide)
        let content = try XCTUnwrap(controller.window?.contentViewController)
        let lists = WindowTestSupport.listControllers(in: content)
        XCTAssertEqual(lists.count, 1)
        XCTAssertEqual(lists.first?.isTiny, false)
        XCTAssertEqual(lists.first?.showsEditorBeside, false)
        XCTAssertNotNil(lists.first?.editorPane)
        XCTAssertEqual(lists.first?.view.frame.width ?? 0, 350, accuracy: 1)

        await resize(controller, to: NSSize(width: 400, height: 500))
        XCTAssertNil(WindowTestSupport.listControllers(in: content).first?.editorPane)
        // The panes must not hold the window open at the wide width.
        XCTAssertEqual(content.view.frame.width, 400)
    }

    /// A window that had two lists side by side before panes starts with
    /// list | list | editor.
    func testSideBySideBecomesTwoListPanesAndTheEditor() async throws {
        isolated.defaults.set(true, forKey: Constants.UserDefaults.sideBySideListsEnabledKey)
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        XCTAssertEqual(state.windowPaneLayout.leaves.map(\.role), [.list, .list, .editor])
        let controller = makeController(state: state)
        controller.show()
        await resize(controller, to: NSSize(width: 1001, height: 600))
        let content = try XCTUnwrap(controller.window?.contentViewController)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).map(\.paneID), [.primary, .secondary])

        await resize(controller, to: NSSize(width: 700, height: 500))
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).count, 1, "too narrow for three panes")

        await resize(controller, to: NSSize(width: 200, height: 300))
        XCTAssertEqual(controller.layoutTier, .tiny)
        XCTAssertEqual(WindowTestSupport.listControllers(in: content).count, 1)
    }

    func testTheWindowHeaderHasNoSplitButton() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let controller = makeController(state: state)
        controller.show()
        await resize(controller, to: NSSize(width: 700, height: 500))
        let header = try header(in: controller)
        XCTAssertFalse(header.showsLayoutButton)
        let container = try XCTUnwrap(WindowTestSupport.view(identifier: "layoutButtonContainer", in: header))
        XCTAssertTrue(container.isHidden)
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

    func testPickingAnotherListInTheWindowSavesTheEditorToItsOwnList() async throws {
        let state = await WindowTestSupport.makeSignedInState(userDefaults: isolated.defaults)
        let otherListID = try XCTUnwrap(state.taskLists.last?.id)
        let firstListID = try XCTUnwrap(state.primaryPane.selectedListId)
        let controller = TaskWindowController(
            appState: state, frameAutosaveName: nil, contentSize: NSSize(width: 800, height: 600)
        )
        addTeardownBlock { @MainActor in controller.window?.orderOut(nil) }
        controller.show()
        controller.window?.layoutIfNeeded()
        await WindowTestSupport.settle()
        let content = try XCTUnwrap(controller.window?.contentViewController)
        let list = try XCTUnwrap(WindowTestSupport.listControllers(in: content).first)
        let editor = try XCTUnwrap(content.children.lazy.compactMap { $0 as? WindowEditorPaneViewController }.first)
        let edited = try XCTUnwrap(state.tasks.first { !$0.isCompleted && $0.parent == nil })
        list.selectTasks(withIDs: [edited.id])
        await WindowTestSupport.settle()
        editor.detail?.titleField.stringValue = "Typed, then another list"

        await state.selectList(otherListID)
        await WindowTestSupport.settle()
        XCTAssertNil(state.errorMessage)
        await state.selectList(firstListID)
        XCTAssertEqual(state.tasks.first { $0.id == edited.id }?.title, "Typed, then another list")
    }
}
