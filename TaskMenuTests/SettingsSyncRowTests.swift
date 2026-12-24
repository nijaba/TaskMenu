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
