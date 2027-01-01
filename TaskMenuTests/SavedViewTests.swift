import XCTest
@testable import TaskMenu

/// Saved combined views as plain values: which lists a view shows, how it
/// sorts, where a drag may land, the row tag, the editor's checklist, and
/// how views are stored.
final class SavedViewTests: XCTestCase {
    private typealias D = AccountTestData

    private func list(_ id: String, _ title: String, _ accountID: String?) -> TaskList {
        var list = D.list(id, title)
        list.accountID = accountID
        return list
    }

    private var lists: [TaskList] {
        [
            list("a1", "Inbox", D.accountA),
            list("a2", "Errands", D.accountA),
            list("b1", "Work", D.accountB),
            list("b2", "Team", D.accountB),
        ]
    }

    private func view(
        _ members: [SavedViewAccountMember],
        sort: SavedViewSort = .byList,
        defaultListID: String? = nil
    ) -> SavedView {
        SavedView(
            id: UUID(), name: "Mine", members: members, searchText: "",
            showsCompleted: true, sort: sort, defaultListID: defaultListID
        )
    }

    private func whole(_ accountID: String?) -> SavedViewAccountMember {
        SavedViewAccountMember(accountID: accountID, includesAllLists: true, listIDs: [])
    }

    private func some(_ accountID: String?, _ listIDs: [String]) -> SavedViewAccountMember {
        SavedViewAccountMember(accountID: accountID, includesAllLists: false, listIDs: listIDs)
    }

    private func task(_ id: String, _ title: String, due: String? = nil, position: Int) -> TaskItem {
        TaskItem(
            id: id, title: title, notes: nil, status: .needsAction, due: due,
            selfLink: nil, parent: nil, position: String(format: "%020d", position), updated: nil
        )
    }

    // MARK: Membership

    func testAViewShowsTheListsPickedForEachAccountInPickerOrder() {
        let resolution = view([some(D.accountB, ["b1"]), some(D.accountA, ["a2"])])
            .resolve(taskLists: lists, knownAccountIDs: [D.accountA, D.accountB])

        XCTAssertEqual(resolution.lists.map(\.id), ["a2", "b1"], "the picker's order, not the order they were picked")
        XCTAssertTrue(resolution.spansAccounts)
        XCTAssertNil(resolution.note)
    }

    func testAWholeAccountBringsEveryListIncludingNewOnes() {
        let saved = view([whole(D.accountB)])
        let later = lists + [list("b3", "Created later", D.accountB)]

        let resolution = saved.resolve(taskLists: later, knownAccountIDs: [D.accountA, D.accountB])

        XCTAssertEqual(resolution.lists.map(\.id), ["b1", "b2", "b3"])
        XCTAssertFalse(resolution.spansAccounts)
    }

    func testAListCreatedLaterStaysOutWhenAListOfItsAccountWasUnticked() {
        let saved = view([some(D.accountA, ["a1"])])
        let later = lists + [list("a3", "Created later", D.accountA)]

        XCTAssertEqual(
            saved.resolve(taskLists: later, knownAccountIDs: [D.accountA]).lists.map(\.id),
            ["a1"]
        )
    }

    func testAViewKeepsWhatIsLeftAndSaysWhatIsGone() {
        let saved = view([some(D.accountA, ["a1", "gone"]), whole(D.accountC)])

        let resolution = saved.resolve(taskLists: lists, knownAccountIDs: [D.accountA, D.accountB])

        XCTAssertEqual(resolution.lists.map(\.id), ["a1"])
        XCTAssertEqual(resolution.missingListCount, 1)
        XCTAssertEqual(resolution.missingAccountCount, 1)
        XCTAssertEqual(
            resolution.note,
            "1 list in this view no longer exists. 1 account in this view is not signed in here."
        )
    }

    func testNoteWordingCountsListsAndAccounts() {
        XCTAssertNil(SavedViewPresentation.note(missingListCount: 0, missingAccountCount: 0))
        XCTAssertEqual(
            SavedViewPresentation.note(missingListCount: 2, missingAccountCount: 0),
            "2 lists in this view no longer exist."
        )
        XCTAssertEqual(
            SavedViewPresentation.note(missingListCount: 0, missingAccountCount: 2),
            "2 accounts in this view are not signed in here."
        )
    }

    func testListsWithoutAnAccountWorkForASingleAccount() {
        let plain = [list("l1", "Inbox", nil), list("l2", "Errands", nil)]
        let resolution = view([whole(nil)]).resolve(taskLists: plain, knownAccountIDs: [])

        XCTAssertEqual(resolution.lists.map(\.id), ["l1", "l2"])
        XCTAssertEqual(resolution.missingAccountCount, 0, "lists without an account are never a removed account")
    }

    func testTheDefaultListFallsBackToTheFirstListShown() {
        let known: Set<String> = [D.accountA, D.accountB]
        let chosen = view([whole(D.accountA), whole(D.accountB)], defaultListID: "b2")
        XCTAssertEqual(chosen.defaultList(in: chosen.resolve(taskLists: lists, knownAccountIDs: known))?.id, "b2")

        let gone = view([whole(D.accountA)], defaultListID: "b2")
        XCTAssertEqual(gone.defaultList(in: gone.resolve(taskLists: lists, knownAccountIDs: known))?.id, "a1")
    }

    // MARK: Sorting

    /// Inbox (a1): "Pay rent" due 3rd, "Call bank" undated. Work (b1):
    /// "Agenda" due 1st, "Budget" undated.
    private var sortFixture: (tasks: [TaskItem], listIDs: [String: String], lists: [TaskList]) {
        let tasks = [
            task("t-rent", "Pay rent", due: "2026-12-03T00:00:00.000Z", position: 0),
            task("t-bank", "Call bank", position: 1),
            task("t-agenda", "Agenda", due: "2026-12-01T00:00:00.000Z", position: 0),
            task("t-budget", "budget", position: 1),
        ]
        let listIDs = ["t-rent": "a1", "t-bank": "a1", "t-agenda": "b1", "t-budget": "b1"]
        return (tasks, listIDs, [list("a1", "Inbox", D.accountA), list("b1", "Work", D.accountB)])
    }

    private func sortedTitles(_ sort: SavedViewSort) -> [String] {
        let fixture = sortFixture
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return SavedViewSorting.sorted(
            fixture.tasks, by: sort, listIDByTaskID: fixture.listIDs, lists: fixture.lists, calendar: calendar
        ).map(\.title)
    }

    func testSortByDueDatePutsDatedTasksFirstAcrossLists() {
        XCTAssertEqual(sortedTitles(.dueDate), ["Agenda", "Pay rent", "Call bank", "budget"])
    }

    func testSortByTitleIgnoresCase() {
        XCTAssertEqual(sortedTitles(.title), ["Agenda", "budget", "Call bank", "Pay rent"])
    }

    func testSortByListOrdersListsByNameThenDueDate() {
        XCTAssertEqual(sortedTitles(.list), ["Pay rent", "Call bank", "Agenda", "budget"])
    }

    func testByListKeepsTheViewsListOrderAndGooglesOrderInEach() {
        let fixture = sortFixture
        let reversedLists = Array(fixture.lists.reversed())
        let titles = SavedViewSorting.sorted(
            fixture.tasks, by: .byList, listIDByTaskID: fixture.listIDs, lists: reversedLists
        ).map(\.title)

        XCTAssertEqual(titles, ["Agenda", "budget", "Pay rent", "Call bank"])
    }

    // MARK: Dragging

    private func neighbor(_ taskID: String, _ listID: String) -> SavedViewDrop.Neighbor {
        SavedViewDrop.Neighbor(taskID: taskID, listID: listID)
    }

    func testADropAfterATaskOfTheSameListIsKept() {
        XCTAssertEqual(
            SavedViewDrop.target(draggedListID: "a1", parentListID: nil, previous: neighbor("t1", "a1"), next: nil),
            .after("t1")
        )
    }

    func testADropAtTheTopOfItsOwnGroupGoesFirstInItsList() {
        XCTAssertEqual(
            SavedViewDrop.target(
                draggedListID: "b1", parentListID: nil, previous: neighbor("t1", "a1"), next: neighbor("t2", "b1")
            ),
            .after(nil)
        )
        XCTAssertEqual(
            SavedViewDrop.target(draggedListID: "a1", parentListID: nil, previous: nil, next: neighbor("t1", "a1")),
            .after(nil)
        )
    }

    func testADropInAnotherListsGroupIsRefused() {
        XCTAssertEqual(
            SavedViewDrop.target(
                draggedListID: "a1", parentListID: nil, previous: neighbor("t1", "b1"), next: neighbor("t2", "b1")
            ),
            .refuse
        )
        XCTAssertEqual(
            SavedViewDrop.target(draggedListID: "a1", parentListID: "b1", previous: nil, next: nil),
            .refuse,
            "a task never becomes a subtask in another list"
        )
        XCTAssertEqual(
            SavedViewDrop.target(draggedListID: "a1", parentListID: "a1", previous: nil, next: nil),
            .after(nil)
        )
    }

    // MARK: Row tag

    func testTheRowTagNamesTheListAndTheAccountOnlyAcrossAccounts() {
        XCTAssertEqual(
            SavedViewPresentation.rowTag(listTitle: "Inbox", accountEmail: "first@example.com", spansAccounts: true),
            "Inbox · F"
        )
        XCTAssertEqual(
            SavedViewPresentation.rowTag(listTitle: "Inbox", accountEmail: "first@example.com", spansAccounts: false),
            "Inbox"
        )
        XCTAssertEqual(
            SavedViewPresentation.rowTag(listTitle: "Inbox", accountEmail: nil, spansAccounts: true),
            "Inbox"
        )
    }

    // MARK: Editor checklist

    func testANewViewStartsWithEveryAccountTicked() {
        let draft = SavedViewDraft(view: nil, taskLists: lists)

        XCTAssertEqual(draft.accountIDs, [D.accountA, D.accountB])
        XCTAssertEqual(draft.lists(of: D.accountB).map(\.id), ["b1", "b2"])
        XCTAssertEqual(draft.check(of: D.accountA), .on)
        XCTAssertTrue(draft.includes("b2"))
        XCTAssertFalse(draft.canSave, "a view needs a name")
    }

    func testUntickingAListKeepsTheRestAndStopsNewListsJoining() {
        var draft = SavedViewDraft(view: nil, taskLists: lists)
        draft.name = "Focus"
        draft.setList("a2", included: false)

        XCTAssertEqual(draft.check(of: D.accountA), .mixed)
        let saved = draft.makeView(id: UUID())
        XCTAssertEqual(saved.members, [
            SavedViewAccountMember(accountID: D.accountA, includesAllLists: false, listIDs: ["a1"]),
            SavedViewAccountMember(accountID: D.accountB, includesAllLists: true, listIDs: []),
        ])
    }

    func testTickingEveryListOfAnAccountAgainLetsNewListsJoin() {
        var draft = SavedViewDraft(view: nil, taskLists: lists)
        draft.setList("a2", included: false)
        draft.setList("a2", included: true)

        XCTAssertEqual(draft.check(of: D.accountA), .on)
        XCTAssertTrue(draft.makeView(id: UUID()).members[0].includesAllLists)
    }

    func testUntickingAnAccountDropsItAndTickingItBringsAllItsLists() {
        var draft = SavedViewDraft(view: nil, taskLists: lists)
        draft.name = "Work only"
        draft.setAccount(D.accountA, included: false)

        XCTAssertEqual(draft.check(of: D.accountA), .off)
        XCTAssertEqual(draft.chosenLists.map(\.id), ["b1", "b2"])
        XCTAssertEqual(draft.makeView(id: UUID()).members.map(\.accountID), [D.accountB])

        draft.setAccount(D.accountA, included: true)
        XCTAssertEqual(draft.chosenLists.map(\.id), ["a1", "a2", "b1", "b2"])
    }

    func testAViewNeedsANameAndAList() {
        var draft = SavedViewDraft(view: nil, taskLists: lists)
        draft.name = "  "
        XCTAssertFalse(draft.canSave)
        draft.name = "Mine"
        XCTAssertTrue(draft.canSave)
        draft.setAccount(D.accountA, included: false)
        draft.setAccount(D.accountB, included: false)
        XCTAssertFalse(draft.canSave)
    }

    func testEditingAViewKeepsItsReverseOrder() {
        var view = SavedViewDraft(view: nil, taskLists: lists).makeView(id: UUID())
        view.isSortReversed = true
        XCTAssertTrue(SavedViewDraft(view: view, taskLists: lists).makeView(id: view.id).isSortReversed)
    }

    /// An account that has to sign in again has no lists meanwhile.
    func testEditingAViewKeepsAnAccountWhoseListsAreNotLoaded() {
        let away = SavedViewAccountMember(accountID: "away", includesAllLists: false, listIDs: ["x"])
        var view = SavedViewDraft(view: nil, taskLists: lists).makeView(id: UUID())
        view.members.append(away)
        let edited = SavedViewDraft(view: view, taskLists: lists, knownAccountIDs: ["away"]).makeView(id: view.id)
        XCTAssertEqual(edited.members, view.members)
        let removed = SavedViewDraft(view: view, taskLists: lists).makeView(id: view.id)
        XCTAssertFalse(removed.members.contains(away))
    }

    /// With the settings sync on, another device may have what this one lacks.
    func testEditingASharedViewKeepsWhatThisDeviceLacks() {
        let away = SavedViewAccountMember(accountID: "elsewhere", includesAllLists: true, listIDs: [])
        let view = SavedView(
            id: UUID(), name: "Mine", members: [some(D.accountA, ["a1", "new"]), away],
            searchText: "", showsCompleted: false, sort: .dueDate, defaultListID: "new"
        )
        var draft = SavedViewDraft(view: view, taskLists: lists, isShared: true)
        draft.name = "Renamed"
        let edited = draft.makeView(id: view.id)
        XCTAssertEqual(edited.members, view.members)
        XCTAssertEqual(edited.defaultListID, "new")

        draft.setAccount(D.accountA, included: false)
        XCTAssertEqual(draft.makeView(id: view.id).members, [away])
    }

    func testAListsRealIDReplacesItsTemporaryOne() {
        var view = SavedViewDraft(view: nil, taskLists: lists).makeView(id: UUID())
        view.members = [SavedViewAccountMember(accountID: nil, includesAllLists: false, listIDs: ["local-1", "b"])]
        view.defaultListID = "local-1"
        view.replaceListIDs(["local-1": "real"])
        XCTAssertEqual(view.members[0].listIDs, ["real", "b"])
        XCTAssertEqual(view.defaultListID, "real")
    }

    func testTheDefaultListIsAChosenList() {
        var draft = SavedViewDraft(view: nil, taskLists: lists)
        draft.name = "Mine"
        draft.defaultListID = "b2"
        XCTAssertEqual(draft.resolvedDefaultListID, "b2")

        draft.setAccount(D.accountB, included: false)
        XCTAssertEqual(draft.resolvedDefaultListID, "a1", "an unticked default falls back to the first list")
        XCTAssertEqual(draft.makeView(id: UUID()).defaultListID, "a1")
    }

    func testEditingAViewStartsFromItsSettingsAndDropsWhatIsGone() {
        let saved = SavedView(
            id: UUID(), name: "Mine",
            members: [some(D.accountA, ["a1", "gone"]), whole(D.accountC)],
            searchText: "rent", showsCompleted: false, sort: .dueDate, defaultListID: "a1"
        )
        let draft = SavedViewDraft(view: saved, taskLists: lists)

        XCTAssertEqual(draft.name, "Mine")
        XCTAssertEqual(draft.searchText, "rent")
        XCTAssertFalse(draft.showsCompleted)
        XCTAssertEqual(draft.sort, .dueDate)
        XCTAssertEqual(draft.check(of: D.accountA), .mixed)
        XCTAssertEqual(draft.check(of: D.accountB), .off)
        let edited = draft.makeView(id: saved.id)
        XCTAssertEqual(edited.id, saved.id)
        XCTAssertEqual(edited.members, [some(D.accountA, ["a1"])])
    }

    // MARK: Storage

    func testViewsRoundTripThroughPreferences() throws {
        let suite = "dev.crazytan.TaskMenu.tests.savedviews.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved = [
            view([whole(D.accountA), some(D.accountB, ["b1"])], sort: .dueDate, defaultListID: "b1"),
            view([whole(nil)]),
        ]

        SavedViewStore.save(saved, to: defaults)

        XCTAssertEqual(SavedViewStore.load(from: defaults), saved)
    }

    func testUnreadablePreferencesLoadNoViews() throws {
        let suite = "dev.crazytan.TaskMenu.tests.savedviews.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("not json".utf8), forKey: Constants.UserDefaults.savedViewsKey)

        XCTAssertEqual(SavedViewStore.load(from: defaults), [])
    }

    // MARK: Picker

    func testThePickerShowsSavedViewsAboveTheLists() {
        let saved = view([whole(D.accountA)])
        let entries = TaskListPicker.entries(
            taskLists: [list("a1", "Inbox", D.accountA)],
            accounts: [AccountSummary(id: D.accountA, email: D.emailA, isDefault: true, needsSignIn: false)],
            savedViews: [saved]
        )

        XCTAssertEqual(entries, [
            .fixedView(.today), .fixedView(.scheduled), .fixedView(.all), .fixedView(.completed),
            .separator,
            .header("Saved Views"),
            .view(id: saved.id, title: "Mine"),
            .newView(title: "New View…"),
            .separator,
            .list(id: "a1", title: "Inbox"),
            .separator,
            .newList(accountID: nil, title: "New List…"),
        ])
    }

    func testThePickerOffersNewViewWithNoViewsYet() {
        let entries = TaskListPicker.entries(
            taskLists: [list("a1", "Inbox", D.accountA)],
            accounts: [],
            savedViews: []
        )

        XCTAssertEqual(Array(entries[5..<8]), [.header("Saved Views"), .newView(title: "New View…"), .separator])
    }

    /// Someone's own "Today" stays beside the fixed one.
    func testThePickerKeepsAViewNamedLikeAFixedOne() {
        var mine = view([whole(D.accountA)])
        mine.name = "Today"
        let entries = TaskListPicker.entries(
            taskLists: [list("a1", "Inbox", D.accountA)], accounts: [], savedViews: [mine]
        )
        XCTAssertTrue(entries.contains(.fixedView(.today)))
        XCTAssertTrue(entries.contains(.view(id: mine.id, title: "Today")))
    }

    func testThePickerLeavesOutTheFixedViewsWithoutLists() {
        let entries = TaskListPicker.entries(taskLists: [], accounts: [], savedViews: [])
        XCTAssertEqual(entries.first, .header("Saved Views"))
    }

    /// Only the settings list can set these; the editor must not lose them.
    func testEditingAViewKeepsWhatTheEditorDoesNotShow() {
        var mine = view([])
        mine.show = .dueToday
        mine.includesEveryAccount = true
        var draft = SavedViewDraft(view: mine, taskLists: lists)
        XCTAssertEqual(draft.chosenLists.count, 4)
        draft.name = "Now"
        var edited = draft.makeView(id: mine.id)
        XCTAssertEqual(edited.show, .dueToday)
        XCTAssertTrue(edited.includesEveryAccount)
        XCTAssertEqual(edited.members, [])
        // No longer every list: the ones left are named.
        draft.setList("b2", included: false)
        edited = draft.makeView(id: mine.id)
        XCTAssertFalse(edited.includesEveryAccount)
        XCTAssertEqual(edited.show, .dueToday)
        XCTAssertEqual(edited.resolve(taskLists: lists, knownAccountIDs: []).lists.map(\.id), ["a1", "a2", "b1"])
    }
}
