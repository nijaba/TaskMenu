import AppKit
import XCTest
@testable import TaskMenu

/// A failed Add Account is explained in Settings > Accounts, where it was
/// started, not only in the popover's error strip.
@MainActor
final class SettingsAccountsTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.settingsaccounts.\(UUID().uuidString)"
        userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    private func makeState(provider: any GoogleAccountProviding) -> AppState {
        let api = AccountFakeTasksAPI(lists: [D.list("a1", "Work")])
        return AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: api,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            accountProvider: provider,
            accountSessions: [GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: api)]
        )
    }

    /// Google's consent screen lets the user leave Google Tasks unticked;
    /// the sign-in then succeeds without the permission TaskMenu needs.
    func testAddWithoutTasksPermissionSaysSoForTheAccounts() async {
        let provider = ThrowingAccountProvider(error: GoogleAuthError.missingTasksPermission)
        let state = makeState(provider: provider)

        await state.addAccount()

        let message = state.accountErrorMessage
        XCTAssertTrue(message?.contains("Google Tasks") == true, message ?? "nil")
        XCTAssertTrue(message?.contains("tick") == true, message ?? "nil")
        XCTAssertEqual(state.accounts.map(\.id), [D.accountA])
    }

    func testASuccessfulAddClearsTheAccountError() async {
        let provider = ThrowingAccountProvider(error: GoogleAuthError.canceled)
        let state = makeState(provider: provider)
        await state.addAccount()
        XCTAssertNotNil(state.accountErrorMessage)

        provider.error = nil
        provider.nextSignIn = GoogleAccountSession(
            accountID: D.accountB, email: D.emailB, api: AccountFakeTasksAPI(lists: [D.list("b1", "Home")])
        )
        await state.addAccount()

        XCTAssertNil(state.accountErrorMessage)
        XCTAssertEqual(state.accounts.map(\.id), [D.accountA, D.accountB])
    }

    func testSettingsShowsTheAccountError() async throws {
        let provider = ThrowingAccountProvider(error: GoogleAuthError.missingTasksPermission)
        let state = makeState(provider: provider)
        let controller = SettingsWindowController(appState: state)
        defer { controller.window?.close() }
        let content = try XCTUnwrap(controller.window?.contentViewController)
        content.loadViewIfNeeded()
        controller.select(.account)

        await state.addAccount()
        for _ in 0..<20 { await Task.yield() }

        let message = try XCTUnwrap(state.accountErrorMessage)
        XCTAssertNotNil(label(withText: message, in: content.view), "Settings does not show: \(message)")
    }

    private func label(withText text: String, in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.stringValue == text { return field }
        for subview in view.subviews {
            if let found = label(withText: text, in: subview) { return found }
        }
        return nil
    }
}

/// A provider whose account chooser fails with `error` until it is cleared.
@MainActor
private final class ThrowingAccountProvider: GoogleAccountProviding {
    var error: Error?
    var nextSignIn: GoogleAccountSession?
    var accountOrder: [String] = [AccountTestData.accountA]
    var defaultAccountID: String? = AccountTestData.accountA

    init(error: Error) {
        self.error = error
    }

    func storedSessions(excluding accountID: String?) -> [GoogleAccountSession] { [] }

    func signInAccount() async throws -> GoogleAccountSession {
        if let error { throw error }
        guard let nextSignIn else { throw GoogleAccountError.accountNotIdentified }
        return nextSignIn
    }

    func removeAccount(_ session: GoogleAccountSession) async -> Bool { true }
    func saveOrder(_ accountIDs: [String]) { accountOrder = accountIDs }
    func setDefaultAccount(_ accountID: String) { defaultAccountID = accountID }
}
