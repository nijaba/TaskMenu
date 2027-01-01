import AppKit
import XCTest
@testable import TaskMenu

/// The Settings Sync section of the Mac's Settings.
@MainActor
final class SettingsSyncRowTests: XCTestCase {
    private var userDefaults: UserDefaults!
    private let suiteName = "SettingsSyncRowTests.\(UUID().uuidString)"

    override func setUp() async throws {
        userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    func testTheSwitchDrivesTheSyncAndTheSectionFollowsIt() async throws {
        let cloud = SettingsCloud()
        let appState = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: nil),
            api: cloud,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            accountSessions: [GoogleAccountSession(accountID: "100", email: "first@example.com", api: cloud)]
        )
        let controller = SettingsWindowController(appState: appState)
        defer { controller.window?.close() }
        let content = try XCTUnwrap(controller.window?.contentViewController)
        content.loadViewIfNeeded()
        controller.select(.sync)
        XCTAssertFalse(texts(in: content.view).contains { $0.hasPrefix("Last synced") })

        try flip(.on, in: content.view)
        XCTAssertEqual(appState.settingsSync.accountID, "100")
        await appState.settingsSync.sync()
        for _ in 0..<50 { await Task.yield() }
        XCTAssertTrue(texts(in: content.view).contains { $0.hasPrefix("Last synced") })
        XCTAssertTrue(buttons(in: content.view).contains { $0.title == "Delete Synced Settings…" })

        try flip(.off, in: content.view)
        XCTAssertFalse(appState.settingsSync.isOn)
    }

    func testSignedOutTheSwitchIsGreyedOutAndSaysWhy() throws {
        let appState = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: nil),
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService()
        )
        let controller = SettingsWindowController(appState: appState)
        defer { controller.window?.close() }
        let content = try XCTUnwrap(controller.window?.contentViewController)
        content.loadViewIfNeeded()
        controller.select(.sync)

        let toggle = try XCTUnwrap(all(NSSwitch.self, in: content.view).first {
            $0.accessibilityLabel() == "Sync settings between devices"
        })
        XCTAssertFalse(toggle.isEnabled)
        XCTAssertFalse(toggle.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(texts(in: content.view).contains("Sign in with Google to turn this on."))
        XCTAssertFalse(buttons(in: content.view).contains { $0.title.contains("port Settings") })
    }

    func testASignInWithoutItsAccountIDYetIsNotAskedToSignIn() throws {
        let cloud = SettingsCloud()
        let appState = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: nil),
            api: cloud,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            accountSessions: [GoogleAccountSession(accountID: nil, email: "first@example.com", api: cloud)]
        )
        let controller = SettingsWindowController(appState: appState)
        defer { controller.window?.close() }
        let content = try XCTUnwrap(controller.window?.contentViewController)
        content.loadViewIfNeeded()
        controller.select(.sync)

        let toggle = try XCTUnwrap(all(NSSwitch.self, in: content.view).first {
            $0.accessibilityLabel() == "Sync settings between devices"
        })
        XCTAssertFalse(toggle.isEnabled)
        XCTAssertFalse(texts(in: content.view).contains("Sign in with Google to turn this on."))
    }

    func testANewDeviceIsAskedOnceInTheWindow() async throws {
        let cloud = SettingsCloud()
        let appState = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: nil),
            api: cloud,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            accountSessions: [GoogleAccountSession(accountID: "100", email: "first@example.com", api: cloud)]
        )
        appState.settingsSync.forgetDecision()
        let controller = TaskPopoverViewController(appState: appState, onRequestClose: {})
        var questions: [SettingsSyncPresentation.Offer] = []
        controller.askAboutSettingsSync = {
            questions.append($0)
            return true
        }
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.close() }

        await appState.loadTaskLists()
        for _ in 0..<200 where !appState.settingsSync.isOn { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(appState.settingsSync.accountID, "100")
    }

    func testTwoViewsWithOneNameAreAskedAboutAndNamedInSettings() async throws {
        let cloud = SettingsCloud()
        func makeApp(_ defaults: UserDefaults) -> AppState {
            let app = AppState(
                authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: nil),
                api: cloud,
                userDefaults: defaults,
                dueDateNotificationService: TestDueDateNotificationService(),
                accountSessions: [GoogleAccountSession(accountID: "100", email: "first@example.com", api: cloud)]
            )
            app.saveView(SavedView(
                id: UUID(), name: "Week", members: [.init(accountID: "100", includesAllLists: true, listIDs: [])],
                searchText: "", showsCompleted: false, sort: .dueDate, defaultListID: nil
            ))
            return app
        }
        let otherName = suiteName + ".other"
        defer { UserDefaults().removePersistentDomain(forName: otherName) }
        let other = makeApp(try XCTUnwrap(UserDefaults(suiteName: otherName)))
        other.settingsSync.turnOn(accountID: "100")
        await other.settingsSync.sync()

        let appState = makeApp(userDefaults)
        await appState.loadTaskLists()
        let popover = TaskPopoverViewController(appState: appState, onRequestClose: {})
        var questions: [String] = []
        popover.askAboutViewClash = {
            questions.append($0.title)
            return nil
        }
        let window = NSWindow(contentViewController: popover)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        let settings = SettingsWindowController(appState: appState)
        defer {
            window.close()
            settings.window?.close()
        }
        let content = try XCTUnwrap(settings.window?.contentViewController)
        content.loadViewIfNeeded()
        settings.select(.sync)

        appState.settingsSync.turnOn(accountID: "100")
        await appState.settingsSync.sync()
        for _ in 0..<200 where questions.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(questions, ["Two views are named “Week”"], "Later is asked once")
        XCTAssertTrue(buttons(in: content.view).contains { $0.title == "Choose…" })

        appState.settingsSync.settle(try XCTUnwrap(appState.settingsSync.viewClashes.first), .synced)
        await appState.settingsSync.sync()
        for _ in 0..<50 { await Task.yield() }
        XCTAssertFalse(buttons(in: content.view).contains { $0.title == "Choose…" })
        XCTAssertEqual(appState.savedViews, other.savedViews)
    }

    func testFiveClicksOnTheVersionShowTheSettingsListAndItsSwitch() async throws {
        let cloud = SettingsCloud()
        let appState = AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: nil),
            api: cloud,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            accountSessions: [GoogleAccountSession(accountID: "100", email: "first@example.com", api: cloud)]
        )
        let pane = SettingsPane.about.makeViewController(context: SettingsPaneContext(
            appState: appState, launchAtLoginService: SystemLaunchAtLoginService()
        ))
        let window = NSWindow(contentViewController: pane)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func toggle() throws -> NSSwitch {
            try XCTUnwrap(all(NSSwitch.self, in: pane.view).first { $0.accessibilityLabel() == "Show settings list" })
        }
        XCTAssertTrue(try toggle().isHiddenOrHasHiddenAncestor)
        for _ in 0..<5 { pane.versionClicked() }
        XCTAssertTrue(appState.settingsSync.showsList)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertFalse(try toggle().isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(try toggle().state, .on)

        try toggle().state = .off
        XCTAssertTrue(try toggle().sendAction(try toggle().action, to: try toggle().target))
        XCTAssertFalse(appState.settingsSync.showsList)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertTrue(try toggle().isHiddenOrHasHiddenAncestor)
    }

    private func flip(_ state: NSControl.StateValue, in view: NSView) throws {
        let toggle = try XCTUnwrap(all(NSSwitch.self, in: view).first {
            $0.accessibilityLabel() == "Sync settings between devices"
        })
        toggle.state = state
        XCTAssertTrue(toggle.sendAction(toggle.action, to: toggle.target))
    }

    private func texts(in view: NSView) -> [String] { all(NSTextField.self, in: view).map(\.stringValue) }
    private func buttons(in view: NSView) -> [NSButton] { all(NSButton.self, in: view) }

    private func all<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
        ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }
}
