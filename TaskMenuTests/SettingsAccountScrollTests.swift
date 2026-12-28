import AppKit
import XCTest
@testable import TaskMenu

/// Editing an account's short name, color or icon re-renders Settings; the
/// page keeps its scroll position, as for any other setting.
@MainActor
final class SettingsAccountScrollTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var appState: AppState!

    private let maximumContentHeight = SettingsPaneViewController.maximumContentHeight

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.settingsaccountscroll.\(UUID().uuidString)"
        userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() async throws {
        SettingsPaneViewController.maximumContentHeight = maximumContentHeight
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    func testAccountLookEditsKeepTheScrollPosition() async throws {
        let apiA = AccountFakeTasksAPI(lists: [D.list("a1", "Work")], tasksByListID: ["a1": []])
        let apiB = AccountFakeTasksAPI(lists: [D.list("b1", "Home")], tasksByListID: ["b1": []])
        appState = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: apiA,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            accountProvider: FakeGoogleAccountProvider(accountOrder: [D.accountA, D.accountB], defaultAccountID: D.accountA),
            accountSessions: [
                GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: apiA),
                GoogleAccountSession(accountID: D.accountB, email: D.emailB, api: apiB),
            ]
        )
        // A short screen: the pane scrolls instead of growing.
        SettingsPaneViewController.maximumContentHeight = { 240 }
        let controller = SettingsWindowController(appState: appState)
        defer { controller.window?.close() }
        let window = try XCTUnwrap(controller.window)
        let content = try XCTUnwrap(window.contentViewController)
        content.loadViewIfNeeded()
        controller.select(.account)
        content.view.layoutSubtreeIfNeeded()

        let scrollView = try XCTUnwrap(firstScrollView(in: content.view))
        let maxOffset = try XCTUnwrap(scrollView.documentView).frame.height - scrollView.contentView.bounds.height
        let offset = min(150, maxOffset)
        XCTAssertGreaterThan(offset, 100)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(scrollView.contentView)

        let edits: [(String, () -> Void)] = [
            ("short name", { self.appState.setAccountShortName("Work", for: D.accountB) }),
            ("color", { self.appState.setAccountColor("#30D158", for: D.accountB) }),
            ("icon", { self.appState.setAccountIcon("briefcase", for: D.accountB) }),
        ]
        for (name, edit) in edits {
            edit()
            for _ in 0..<20 { await Task.yield() }
            let page = try XCTUnwrap(firstScrollView(in: content.view))
            XCTAssertEqual(page.contentView.bounds.origin.y, offset, accuracy: 0.5, "after a \(name) edit")
        }
    }

    private func firstScrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView { return scrollView }
        return view.subviews.lazy.compactMap { self.firstScrollView(in: $0) }.first
    }
}
