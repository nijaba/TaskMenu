import AuthenticationServices
import CryptoKit
import Security
import XCTest
@testable import TaskMenu

final class UbuntuServicesTests: XCTestCase {
    func testSHA256MatchesTheStandardExample() {
        let digest = SHA256.hash(data: Data("abc".utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(SHA256.hash(data: Data()).prefix(4), [0xe3, 0xb0, 0xc4, 0x42])
    }

    func testConfigReadsXcconfigLines() {
        let values = InstalledConfig.parse("""
        // comment
        GOOGLE_CLIENT_ID = 1-a.apps.googleusercontent.com // mine
        GOOGLE_REDIRECT_SCHEME=com.googleusercontent.apps.1-a
        """)
        XCTAssertEqual(values["GOOGLE_CLIENT_ID"], "1-a.apps.googleusercontent.com")
        XCTAssertEqual(values["GOOGLE_REDIRECT_SCHEME"], "com.googleusercontent.apps.1-a")
        XCTAssertEqual(values.count, 2)
    }

    func testConfigTakesTheFirstFileAndIgnoresTheExampleValues() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let example = folder.appendingPathComponent("example")
        try "GOOGLE_CLIENT_ID = your-client-id.apps.googleusercontent.com\n".write(to: example, atomically: true, encoding: .utf8)
        let real = folder.appendingPathComponent("real")
        try "GOOGLE_CLIENT_ID = 1-a.apps.googleusercontent.com\n".write(to: real, atomically: true, encoding: .utf8)
        let missing = folder.appendingPathComponent("missing")

        XCTAssertTrue(InstalledConfig(files: [missing, real, example]).canSignIn)
        XCTAssertFalse(InstalledConfig(files: [example, real]).canSignIn)
        XCTAssertFalse(InstalledConfig(files: [missing]).canSignIn)
    }

    func testLaunchOptionsKeepOnlyTheLinkForGTK() {
        XCTAssertEqual(LaunchOptions(arguments: ["taskmenu", "--fixed-view", "scheduled"]).fixedView, .scheduled)
        XCTAssertNil(LaunchOptions(arguments: ["taskmenu", "--fixed-view", "mine"]).fixedView)
        let options = LaunchOptions(arguments: ["taskmenu", "--testing-window", "--size", "200x150", "scheme:/path?code=1"])
        XCTAssertTrue(options.isTesting)
        XCTAssertEqual(options.size, .init(width: 200, height: 150))
        XCTAssertEqual(options.applicationArguments, ["taskmenu", "scheme:/path?code=1"])
    }

    func testBrowserAnswersOnlyTheSignInThatWaitsForIt() async throws {
        let answer = URL(string: "com.example.app:/oauth2redirect?code=1")!
        let result = AsyncStream<URL?>.makeStream()
        await MainActor.run {
            ASWebAuthenticationSession.openPage = { _ in true }
            XCTAssertFalse(ASWebAuthenticationSession.handleCallback(answer))
            let session = ASWebAuthenticationSession(
                url: URL(string: "https://example.com")!, callback: .customScheme("com.example.app")
            ) { url, _ in result.continuation.yield(url) }
            XCTAssertTrue(session.start())
            XCTAssertFalse(ASWebAuthenticationSession.handleCallback(URL(string: "other:/oauth2redirect")!))
            XCTAssertTrue(ASWebAuthenticationSession.handleCallback(answer))
            XCTAssertFalse(ASWebAuthenticationSession.handleCallback(answer))
        }
        var results = result.stream.makeAsyncIterator()
        let received = await results.next()
        XCTAssertEqual(received, answer)
    }

    /// Needs a running, unlocked password store: set `TASKMENU_TEST_SECRETS=1`.
    func testPasswordStoreKeepsReplacesAndDeletes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TASKMENU_TEST_SECRETS"] == "1")
        let service = "dev.nijaba.TaskMenu.test.\(UUID().uuidString)"
        XCTAssertEqual(SecretStore.read(service: service, key: "a").status, errSecItemNotFound)
        XCTAssertEqual(SecretStore.save(service: service, key: "a", text: "first é"), errSecSuccess)
        XCTAssertEqual(SecretStore.save(service: service, key: "a", text: "second"), errSecSuccess)
        XCTAssertEqual(SecretStore.save(service: service, key: "b", text: "other"), errSecSuccess)
        XCTAssertEqual(SecretStore.read(service: service, key: "a").text, "second")
        XCTAssertEqual(SecretStore.delete(service: service, key: "a"), errSecSuccess)
        XCTAssertEqual(SecretStore.read(service: service, key: "a").status, errSecItemNotFound)
        XCTAssertEqual(SecretStore.read(service: service, key: "b").text, "other")
        XCTAssertEqual(SecretStore.delete(service: service, key: "b"), errSecSuccess)
        XCTAssertNil(SecretStore.saveFailure)
    }

    /// The sign-ins of an earlier version, three accounts as it saved them, in
    /// the real password store and through the calls the app makes.
    @MainActor
    func testEarlierSignInsStayInTheRealPasswordStore() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TASKMENU_TEST_SECRETS"] == "1")
        let service = "dev.nijaba.TaskMenu.test.\(UUID().uuidString)"
        // Without the variable XCTest sets, or it would use its own store.
        let keychain = KeychainService(service: service, environment: [:])
        defer { try? keychain.deleteAll() }
        let ids = ["100000000000000000003", "100000000000000000001", "100000000000000000002"]
        func save(_ key: String, _ text: String) {
            XCTAssertEqual(SecretStore.save(service: service, key: key, text: text), errSecSuccess)
        }
        for id in ids {
            save("access_token.\(id)", "access-\(id)")
            save("refresh_token.\(id)", "refresh-\(id)")
            save("token_expiration.\(id)", "4000000000.0")
            save("account_profile.\(id)", #"{"email":"\#(id)@example.com","sub":"\#(id)"}"#)
        }
        save("account_index", #"{"accountIDs":["\#(ids.joined(separator: "\",\""))"],"defaultAccountID":"\#(ids[1])"}"#)

        for launch in 1...2 {
            let first = GoogleAuthService(keychain: keychain, legacyKeychain: nil)
            let provider = KeychainGoogleAccountProvider(keychain: keychain, legacyKeychain: nil)
            XCTAssertTrue(first.isSignedIn, "launch \(launch)")
            XCTAssertEqual(first.accountID, ids[1])
            XCTAssertEqual(provider.accountOrder, ids)
            let others = provider.storedSessions(excluding: first.accountID)
            XCTAssertEqual(others.compactMap(\.accountID), [ids[0], ids[2]])
            XCTAssertTrue(others.allSatisfy { !$0.needsSignIn })
            for auth in [first] + others.compactMap(\.auth) {
                let token = try await auth.validAccessToken()
                XCTAssertEqual(token, "access-\(try XCTUnwrap(auth.accountID))")
            }
        }
        let list = try GoogleAccountStore(keychain: keychain).accountList()
        XCTAssertEqual(list.accounts.map(\.id), ids)
        XCTAssertEqual(list.accounts.map(\.email), ids.map { "\($0)@example.com" })
        XCTAssertEqual(list.defaultAccountID, ids[1])
        XCTAssertNil(SecretStore.saveFailure)

        // Signing out everywhere finds every item by its service.
        XCTAssertEqual(SecretStore.keys(service: service).keys.count, 14)
        try keychain.deleteAll()
        XCTAssertEqual(SecretStore.keys(service: service).keys, [])
    }

    func testTitlesShowTheirLinksAndEscapeTheRest() {
        XCTAssertEqual(
            NotesMarkup.linked("R&D <b> https://example.com/a?b=1&c=2"),
            "R&amp;D &lt;b&gt; <a href=\"https://example.com/a?b=1&amp;c=2\">https://example.com/a?b=1&amp;c=2</a>"
        )
    }

    func testNotesAreDrawnWithoutTheirMarkers() {
        let blocks = NotesMarkup.blocks(in: "# Plan\n\n\n**Bold _both_** & [doc](https://example.com)\n- [x] done\n```\na < b\nc\n```\n")
        XCTAssertEqual(blocks.map(\.markup), [
            "Plan", "", "<b>Bold </b><b><i>both</i></b> &amp; <a href=\"https://example.com\">doc</a>", "done", "a &lt; b\nc",
        ])
        XCTAssertEqual(NotesMarkup.preview(of: "# Plan\n- [x] a\n- [ ] b"), "<b>Plan</b> · ✓ 1/2 done")
    }

    @MainActor
    func testPlacesInTheNotesCountCharactersTheTextFieldsWay() async {
        let text = "a😀é"
        XCTAssertEqual(NotesEditor.utf16Offset(2, in: text), 3)
        XCTAssertEqual(NotesEditor.scalarOffset(3, in: text), 2)
    }

    // MARK: - Reminders

    private final class Shown: @unchecked Sendable {
        var titles: [String] = []
        var withdrawn: [String] = []
        var date = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private func makeSchedule(_ shown: Shown, _ suite: String) -> ReminderSchedule {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return ReminderSchedule(
            defaults: UserDefaults(suiteName: suite)!, calendar: calendar, now: { shown.date },
            show: { shown.titles.append($0.title) }, withdraw: { shown.withdrawn.append($0) }
        )
    }

    private func reminder(_ id: String, _ trigger: DueDateNotificationTrigger) -> DueDateNotificationRequestData {
        DueDateNotificationRequestData(identifier: id, title: id, body: "", trigger: trigger)
    }

    func testRemindersComeOnceAndSurviveARestart() async {
        let suite = "reminders-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let shown = Shown() // 2027-01-15 08:00 UTC
        let first = makeSchedule(shown, suite)
        await first.add(reminder("at9", .calendar(DateComponents(year: 2027, month: 1, day: 15, hour: 9))))
        await first.add(reminder("soon", .timeInterval(5)))
        await first.fireDue()
        XCTAssertEqual(shown.titles, [])
        shown.date += 60
        await first.fireDue()
        XCTAssertEqual(shown.titles, ["soon"])

        let second = makeSchedule(shown, suite)
        shown.date += 3600
        await second.fireDue()
        await second.fireDue()
        XCTAssertEqual(shown.titles, ["soon", "at9"])
        let delivered = await second.deliveredNotificationIdentifiers()
        XCTAssertEqual(delivered, ["soon", "at9"])
        await second.removeDeliveredNotifications(withIdentifiers: ["at9", "other"])
        XCTAssertEqual(shown.withdrawn, ["at9"])
    }

    func testAReminderOfAnEarlierDayIsDropped() async {
        let suite = "reminders-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let shown = Shown()
        let schedule = makeSchedule(shown, suite)
        await schedule.add(reminder("old", .calendar(DateComponents(year: 2027, month: 1, day: 14, hour: 9))))
        await schedule.fireDue()
        XCTAssertEqual(shown.titles, [])
        let pending = await schedule.pendingNotificationRequests()
        XCTAssertEqual(pending.count, 0)
    }

    func testLoginItemIsWrittenAndRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = LoginItem(environment: ["XDG_CONFIG_HOME": folder.path], program: "/opt/My Apps/task%menu")
        XCTAssertFalse(item.isOn)
        try item.set(true)
        XCTAssertTrue(item.isOn)
        let text = try String(contentsOf: item.file, encoding: .utf8)
        XCTAssertTrue(text.contains("Exec=\"/opt/My Apps/task%%menu\" --background\n"))
        try item.set(false)
        XCTAssertFalse(item.isOn)
        try item.set(false)
    }

    @MainActor
    func testAnInstallOfTheFirstVersionJoinsTheSyncUntilTurnedOff() async throws {
        let suite = "sync-start-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        AppStateFactory.joinSettingsSync(defaults)
        let state = makeState(defaults)
        await state.loadTaskLists()
        for _ in 0..<100 where !state.settingsSync.isOn { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(state.settingsSync.accountID, TestingWindowAccountProvider.firstAccountID)

        state.settingsSync.turnOff()
        AppStateFactory.joinSettingsSync(defaults)
        let relaunched = makeState(defaults)
        await relaunched.loadTaskLists()
        await relaunched.settingsSync.decideIfNew()
        XCTAssertFalse(relaunched.settingsSync.isOn)
        XCTAssertEqual(relaunched.settingsSync.offeredAccountIDs, [])
    }

    func testSettingsAreWrittenAfterEachChange() async throws {
        let suite = "saved-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(SavingUserDefaults(suiteName: suite))
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: environment["XDG_CONFIG_HOME"] ?? "\(environment["HOME"] ?? "")/.config")
        let file = folder.appendingPathComponent("\(suite).plist")
        defer { try? FileManager.default.removeItem(at: file) }
        func written(_ isDone: ([String: Any]) -> Bool) async throws -> Bool {
            for _ in 0..<100 {
                // Foundation may be halfway through writing it.
                if let data = try? Data(contentsOf: file),
                   let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                   isDone(values) { return true }
                try await Task.sleep(for: .milliseconds(20))
            }
            return false
        }
        defaults.set("a", forKey: "text")
        defaults.set(true, forKey: "switch")
        let hasBoth = try await written { $0["text"] as? String == "a" && $0["switch"] as? Bool == true }
        XCTAssertTrue(hasBoth)
        defaults.set(1.5, forKey: "number")
        defaults.removeObject(forKey: "text")
        let isChanged = try await written { $0["number"] as? Double == 1.5 && $0["text"] == nil }
        XCTAssertTrue(isChanged)
    }

    @MainActor
    private func makeState(_ defaults: UserDefaults) -> AppState {
        let api = TestingWindowTasksAPI(syncedSettings: true)
        let state = AppState(
            authService: GoogleAuthService(keychain: TestingWindowKeychainService(), legacyKeychain: nil),
            api: api, userDefaults: defaults, dueDateNotificationService: NoOpDueDateNotificationService(),
            accountSessions: [GoogleAccountSession(
                accountID: TestingWindowAccountProvider.firstAccountID, email: "testing-window@example.com", api: api
            )]
        )
        state.isSignedIn = true
        return state
    }
}
