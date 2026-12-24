import XCTest
@testable import TaskMenu

@MainActor
final class LaunchOptionsTests: XCTestCase {
    @MainActor
    func testConflictSwitchEndsOnAChangeToReview() async throws {
        XCTAssertTrue(LaunchOptions(arguments: ["TaskMenu", "--testing-window", "--conflict"]).hasConflict)
        let state = AppStateFactory.testing(LaunchOptions(isTesting: true, hasConflict: true))
        for _ in 0..<500 where state.pendingEditConflicts.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(state.pendingEditConflicts.map(\.title), ["Edited offline"])
    }

    func testSwitchesAreIgnoredWithoutTestingWindow() {
        XCTAssertEqual(LaunchOptions(arguments: ["TaskMenu", "--demo", "--accounts", "2"]), LaunchOptions())
    }

    func testParsesEverySwitch() {
        let options = LaunchOptions(arguments: [
            "TaskMenu", "--testing-window", "--accounts", "2", "--settings", "--offline", "--reminders", "--list", "work-team",
        ])
        XCTAssertEqual(options, LaunchOptions(
            isTesting: true, isOffline: true, hasReminders: true, hasTwoAccounts: true, opensSettings: true, listID: "work-team"
        ))
    }

    func testAFlagWithoutItsValueIsIgnored() {
        XCTAssertNil(LaunchOptions(arguments: ["TaskMenu", "--testing-window", "--list"]).listID)
    }
}

@MainActor
final class TestingStateTests: XCTestCase {
    func testSignedOutStartsOnSignIn() {
        let state = AppStateFactory.testing(LaunchOptions(isTesting: true, isSignedOut: true))
        XCTAssertFalse(state.isSignedIn)
        XCTAssertTrue(state.accounts.isEmpty)
    }

    func testTwoAccountsLoadGroupedListsWithCounts() async throws {
        let state = AppStateFactory.testing(LaunchOptions(isTesting: true, hasTwoAccounts: true))
        XCTAssertTrue(state.isSignedIn)
        await state.refreshEverything()

        let sections = ListSections.make(taskLists: state.taskLists, accounts: state.accounts)
        XCTAssertEqual(sections.map(\.title), ["testing-window@example.com", "work@example.com"])
        XCTAssertEqual(sections[1].lists.map(\.id), ["work-projects", "work-team"])

        // The lists off screen are fetched in the background for their counts.
        for _ in 0..<200 where ListSections.openTaskCount(ofListID: "work-team", in: state) == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(ListSections.openTaskCount(ofListID: "work-projects", in: state), 3)
        XCTAssertEqual(ListSections.openTaskCount(ofListID: "work-team", in: state), 2)
        XCTAssertEqual(ListSections.openTaskCount(ofListID: "seeded-empty", in: state), 0)
    }

    func testAddAccountAddsAThirdSection() async {
        let state = AppStateFactory.testing(LaunchOptions(isTesting: true, hasTwoAccounts: true))
        await state.refreshEverything()
        await state.addAccount()
        XCTAssertNil(state.accountErrorMessage)
        XCTAssertEqual(
            ListSections.make(taskLists: state.taskLists, accounts: state.accounts).map(\.title),
            ["testing-window@example.com", "work@example.com", "personal@example.com"]
        )
    }

    func testDemoHasListsAndNoAccounts() async {
        let state = AppStateFactory.testing(LaunchOptions(isTesting: true, isDemo: true))
        XCTAssertTrue(state.isDemoMode)
        for _ in 0..<200 where state.taskLists.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        let sections = ListSections.make(taskLists: state.taskLists, accounts: state.accounts)
        XCTAssertEqual(sections.map(\.title), [nil])
        XCTAssertEqual(sections.first?.lists.count, 3)
    }

    func testARefreshClearsAnEarlierErrorAndAFailedOneSaysSo() async {
        let working = AppStateFactory.testing(LaunchOptions(isTesting: true))
        working.errorMessage = "Old error"
        await working.refreshEverything()
        XCTAssertNil(working.errorMessage)

        let offline = AppStateFactory.testing(LaunchOptions(isTesting: true, isOffline: true))
        await offline.refreshEverything()
        XCTAssertTrue(offline.errorMessage != nil || offline.statusLine() != nil)
        XCTAssertNil(offline.tasksUpdatedDate)
    }
}

/// `AppState` on a signed-in account whose email lookup failed at sign-in.
@MainActor
final class ProfileRecoveryTests: XCTestCase {
    override func tearDown() async throws {
        MockURLProtocol.requestHandler = nil
    }

    /// Without the account's ID, Add Account would refuse forever.
    func testARefreshFetchesAMissingProfile() async throws {
        let keychain = InMemoryKeychainService()
        try keychain.save(key: SharedConstants.Keychain.refreshTokenKey, string: "refresh")
        try keychain.save(key: SharedConstants.Keychain.accessTokenKey, string: "access")
        try keychain.save(
            key: SharedConstants.Keychain.expirationKey,
            string: String(Date().addingTimeInterval(3600).timeIntervalSince1970)
        )
        MockURLProtocol.requestHandler = { request in
            let json = request.url!.path.contains("userinfo")
                ? #"{"sub":"1234567890","email":"you@example.com"}"#
                : #"{"items":[]}"#
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(json.utf8))
        }
        let session = MockURLProtocol.mockSession()
        let auth = GoogleAuthService(keychain: keychain, session: session)
        let suite = "ProfileRecoveryTests"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        userDefaults.removePersistentDomain(forName: suite)
        let state = AppState(
            authService: auth,
            api: GoogleTasksAPI(authService: auth, session: session),
            userDefaults: userDefaults,
            dueDateNotificationService: NoOpDueDateNotificationService()
        )
        XCTAssertTrue(state.isSignedIn)
        XCTAssertNil(state.accounts.first?.email)

        await state.refreshEverything()

        XCTAssertEqual(state.accounts.first?.email, "you@example.com")
        XCTAssertNotEqual(state.accounts.first?.id, GoogleAccount.pendingID)
    }
}

final class ListSectionsTests: XCTestCase {
    private func list(_ id: String, account: String?) -> TaskList {
        TaskList(id: id, title: id, selfLink: nil, updated: nil, accountID: account)
    }

    private func account(_ id: String, needsSignIn: Bool = false, shortName: String? = nil) -> GoogleAccount {
        GoogleAccount(id: id, email: "\(id)@example.com", isDefault: false, needsSignIn: needsSignIn, shortName: shortName)
    }

    func testAnAccountThatMustSignInAgainKeepsItsSection() {
        let sections = ListSections.make(
            taskLists: [list("a1", account: "a")],
            accounts: [account("a"), account("b", needsSignIn: true, shortName: "Work")]
        )
        XCTAssertEqual(sections.map(\.title), ["a@example.com", "Work"])
        XCTAssertEqual(sections.map(\.needsSignIn), [false, true])
        XCTAssertEqual(sections[1].lists, [])
    }

    /// Lists fetched before Google identified the account carry no ID.
    func testALoneAccountShowsListsWithoutAnAccountID() {
        let sections = ListSections.make(taskLists: [list("x", account: nil)], accounts: [account("a")])
        XCTAssertEqual(sections.map { $0.lists.map(\.id) }, [["x"]])
    }
}

@MainActor
final class TaskRowsTests: XCTestCase {
    private func loadedState(list: String) async -> AppState {
        let state = AppStateFactory.testing(LaunchOptions(isTesting: true))
        await state.refreshEverything()
        await state.selectList(list)
        return state
    }

    func testSubtasksAreIndentedAndCompletedOnesComeLast() async {
        let rows = TaskRows(state: await loadedState(list: "seeded-due-dates"))
        XCTAssertEqual(rows.active.prefix(4).map(\.task.id), [
            "due-parent", "due-child-today", "due-child-overdue", "due-child-completed",
        ])
        XCTAssertEqual(rows.active.prefix(5).map(\.indentLevel), [0, 1, 1, 1, 0])
        XCTAssertEqual(rows.completed.map(\.task.id), ["due-completed-root"])
    }

    func testFoldingATaskHidesOnlyItsSubtasks() async {
        let rows = TaskRows(state: await loadedState(list: "seeded-due-dates"))
        XCTAssertEqual(rows.parentIDs, ["due-parent"])
        let all = rows.active.map(\.task.id)
        XCTAssertEqual(
            rows.active(folding: ["due-parent"]).map(\.task.id), all.filter { !$0.hasPrefix("due-child") }
        )
        XCTAssertEqual(rows.active(folding: []).map(\.task.id), all)
    }

    func testSearchKeepsTheParentOfAMatchingSubtask() async {
        let state = await loadedState(list: "seeded-due-dates")
        state.searchText = "overdue by two"
        let rows = TaskRows(state: state)
        XCTAssertEqual(rows.active.map(\.task.id), ["due-parent", "due-child-overdue"])
        XCTAssertTrue(rows.completed.isEmpty)
    }

    func testAnEmptyListHasNoRows() async {
        let state = await loadedState(list: "seeded-empty")
        XCTAssertTrue(TaskRows(state: state).isEmpty)
        XCTAssertEqual(EmptyTaskList.reason(in: state), .noTasks)
        state.searchText = "milk"
        XCTAssertEqual(EmptyTaskList.reason(in: state), .noSearchResults)
    }

    /// "No Tasks" would be a guess for a list that never loaded.
    func testAListThatFailedToLoadIsNotCalledEmpty() async {
        let state = AppStateFactory.testing(LaunchOptions(isTesting: true, isOffline: true, hasTwoAccounts: true))
        state.taskLists = [TaskList(id: "a", title: "A", selfLink: nil, updated: nil)]
        await state.selectList("a")
        XCTAssertTrue(TaskRows(state: state).isEmpty)
        XCTAssertEqual(EmptyTaskList.reason(in: state), .notLoaded)
    }
}

final class LabelTests: XCTestCase {
    private let now = Date()

    private func label(days: Int, completed: Bool = false) -> TaskRowDateLabel? {
        let date = Calendar.current.date(byAdding: .day, value: days, to: now)!
        return TaskRowDateLabel(row: TaskItem(
            id: "t", title: "t", notes: nil, status: completed ? .completed : .needsAction,
            due: DateFormatting.formatGoogleTaskDueDate(date), selfLink: nil, parent: nil, position: nil, updated: nil
        ), now: now)
    }

    func testDueTones() {
        XCTAssertEqual(label(days: -1)?.text, "Yesterday")
        XCTAssertEqual(label(days: -1)?.tone, .overdue)
        XCTAssertEqual(label(days: 0)?.tone, .dueToday)
        XCTAssertEqual(label(days: 1)?.tone, .normal)
        XCTAssertEqual(label(days: -1, completed: true)?.tone, .normal, "a completed task is not overdue")
    }

    func testVoiceOverHearsBothDates() throws {
        var task = TaskItem(
            id: "t", title: "t", notes: nil, status: .needsAction,
            due: DateFormatting.formatGoogleTaskDueDate(now), selfLink: nil, parent: nil, position: nil, updated: nil
        )
        XCTAssertEqual(TaskRowDateLabel(task: task, now: now)?.spoken, "Due Today")
        task.deadlineDate = Calendar.current.date(byAdding: .day, value: 1, to: now)
        let spoken = try XCTUnwrap(TaskRowDateLabel(task: task, now: now)?.spoken)
        XCTAssertTrue(spoken.hasPrefix("Due date: "))
        XCTAssertTrue(spoken.contains(", Deadline: "))
    }

    func testUpdatedText() {
        XCTAssertEqual(updatedText(now, now: now), "Updated just now")
        // A clock a moment behind must not read as minutes ago.
        XCTAssertEqual(updatedText(now.addingTimeInterval(5), now: now), "Updated just now")
        XCTAssertEqual(updatedText(now.addingTimeInterval(-300), now: now), "Updated 5 min ago")
        XCTAssertFalse(updatedText(now.addingTimeInterval(-7200), now: now).contains("min ago"))
    }
}
