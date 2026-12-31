import XCTest
@testable import TaskMenu

/// With two or more accounts, the widget header shows the list's account
/// icon in its color. The shared snapshot gets each account's color and
/// icon only: never its email or short name.
@MainActor
final class TaskWidgetAccountLookTests: XCTestCase {
    private typealias D = AccountTestData

    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var directory: URL!

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.widgetlook.\(UUID().uuidString)"
        userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("widgetlook-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        userDefaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
    }

    private final class LookRecorder: TaskWidgetSnapshotPublishing, @unchecked Sendable {
        var looks: [[TaskWidgetAccountLook]] = []
        func publishCatalog(authentication: TaskWidgetAuthenticationState, lists: [TaskList], defaultListID: String?) {}
        func publishList(id: String, title: String, tasks: [TaskItem], requestStartedAt: Date) {}
        func setDefaultListID(_ id: String?) {}
        func clear() {}
        func publishAccountLooks(_ looks: [TaskWidgetAccountLook]) { self.looks.append(looks) }
    }

    private func makeState(accounts: Int, publisher: LookRecorder) -> AppState {
        let apiA = AccountFakeTasksAPI(lists: [D.list("a1", "Work")], tasksByListID: ["a1": []])
        let apiB = AccountFakeTasksAPI(lists: [D.list("b1", "Home")], tasksByListID: ["b1": []])
        var sessions = [GoogleAccountSession(accountID: D.accountA, email: D.emailA, api: apiA)]
        if accounts > 1 {
            sessions.append(GoogleAccountSession(accountID: D.accountB, email: D.emailB, api: apiB))
        }
        return AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService(), legacyKeychain: InMemoryKeychainService()),
            api: apiA,
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            widgetSnapshotPublisher: publisher,
            accountProvider: FakeGoogleAccountProvider(
                accountOrder: sessions.compactMap(\.accountID), defaultAccountID: D.accountA
            ),
            accountSessions: sessions
        )
    }

    func testEveryAccountsColorAndIconArePublishedAndFollowChanges() async {
        let publisher = LookRecorder()
        let state = makeState(accounts: 2, publisher: publisher)
        await state.loadTaskLists()

        let published = try? XCTUnwrap(publisher.looks.last)
        XCTAssertEqual(published?.map(\.accountID), [D.accountA, D.accountB])
        XCTAssertEqual(published?.map(\.colorHex), [state.accountAppearances[D.accountA]?.colorHex, state.accountAppearances[D.accountB]?.colorHex].compactMap { $0 })
        XCTAssertEqual(published?.first?.iconName, AccountIcon.defaultName)

        state.setAccountIcon("briefcase", for: D.accountB)
        XCTAssertEqual(publisher.looks.last?.last?.iconName, "briefcase")
        state.setAccountColor("#30D158", for: D.accountA)
        XCTAssertEqual(publisher.looks.last?.first?.colorHex, "#30D158")
    }

    func testOneAccountPublishesNoLooks() async {
        let publisher = LookRecorder()
        let state = makeState(accounts: 1, publisher: publisher)
        await state.loadTaskLists()
        XCTAssertEqual(publisher.looks.last, [])
    }

    func testTheStoreKeepsLooksAndOlderSnapshotsReadWithout() throws {
        let store = TaskWidgetSnapshotStore(directoryURL: directory)
        try store.write(.empty())
        XCTAssertNil(store.read().accountLooks)

        let looks = [TaskWidgetAccountLook(accountID: D.accountA, colorHex: "#0A84FF", iconName: "house")]
        try store.setAccountLooks(looks)
        XCTAssertEqual(store.read().accountLooks, looks)
        XCTAssertEqual(store.read().accountLook(for: D.accountA)?.iconName, "house")
        XCTAssertNil(store.read().accountLook(for: D.accountB))
        XCTAssertNil(store.read().accountLook(for: nil))
    }

    func testALookCarriesNoEmailOrName() throws {
        let look = TaskWidgetAccountLook(accountID: D.accountA, colorHex: "#FF9F0A", iconName: "star")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(look)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["accountID", "colorHex", "iconName"])
    }

    func testColorComponentsComeFromTheHex() throws {
        let rgb = try XCTUnwrap(TaskWidgetAccountLook(accountID: "x", colorHex: "#0A84FF", iconName: "person").rgb)
        XCTAssertEqual(rgb.red, 10.0 / 255, accuracy: 0.0001)
        XCTAssertEqual(rgb.green, 132.0 / 255, accuracy: 0.0001)
        XCTAssertEqual(rgb.blue, 1, accuracy: 0.0001)
        XCTAssertNil(TaskWidgetAccountLook(accountID: "x", colorHex: "blue", iconName: "person").rgb)
    }
}
