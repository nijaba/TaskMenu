import XCTest
@testable import TaskMenu

/// `FileTaskCacheStore` and `FilePendingEditStore` with one file per account:
/// named by account ID, never by email; clearing one account leaves the
/// others; `clearAll()` also removes the old single file; an account ID that
/// is not a plain Google ID is refused. Also the queue model keeping each
/// edit's account.
@MainActor
final class AccountOfflineStoreTests: XCTestCase {
    private var directoryURL: URL!
    private let first = "100000000000000000011"
    private let second = "100000000000000000022"

    override func setUp() {
        super.setUp()
        directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskMenu.AccountOfflineStoreTests.\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directoryURL)
        directoryURL = nil
        super.tearDown()
    }

    private func cache(_ listID: String) -> TaskCacheSnapshot {
        TaskCacheSnapshot(
            accountEmail: "person@example.com",
            savedAt: Date(timeIntervalSince1970: 1_800_000_000),
            taskLists: [TaskList(id: listID, title: "Inbox", selfLink: nil, updated: nil)],
            tasksByListID: [:]
        )
    }

    private func edits(_ title: String) -> PendingEditSnapshot {
        PendingEditSnapshot(
            accountEmail: "person@example.com",
            queue: PendingEditQueue(),
            conflicts: [PendingEditConflict(
                edit: PendingEdit(kind: .createList(listID: "local-1", title: title)),
                serverTask: nil,
                reason: .failed(message: "No")
            )]
        )
    }

    private func fileNames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directoryURL.path)) ?? []).sorted()
    }

    func testEachAccountHasItsOwnTaskCacheFile() {
        let store = FileTaskCacheStore(directoryURL: directoryURL)

        store.save(cache("a1"), accountID: first)
        store.save(cache("b1"), accountID: second)

        XCTAssertEqual(store.load(accountID: first)?.taskLists.map(\.id), ["a1"])
        XCTAssertEqual(store.load(accountID: second)?.taskLists.map(\.id), ["b1"])
        XCTAssertNil(store.load(accountID: nil))
        XCTAssertEqual(fileNames(), ["TaskCache.\(first).json", "TaskCache.\(second).json"])
    }

    func testClearingOneAccountsTaskCacheKeepsTheOthers() {
        let store = FileTaskCacheStore(directoryURL: directoryURL)
        store.save(cache("a1"), accountID: first)
        store.save(cache("b1"), accountID: second)

        store.clear(accountID: first)

        XCTAssertNil(store.load(accountID: first))
        XCTAssertNotNil(store.load(accountID: second))
    }

    func testClearAllRemovesEveryTaskCacheFileAndTheOldOne() {
        let store = FileTaskCacheStore(directoryURL: directoryURL)
        store.save(cache("old"))
        store.save(cache("a1"), accountID: first)
        store.save(cache("b1"), accountID: second)

        store.clearAll()

        XCTAssertEqual(fileNames(), [])
    }

    func testTheOldTaskCacheFileIsTheOneWithoutAnAccount() {
        let store = FileTaskCacheStore(directoryURL: directoryURL)
        store.save(cache("old"))

        XCTAssertEqual(store.load(accountID: nil)?.taskLists.map(\.id), ["old"])
        XCTAssertEqual(fileNames(), ["TaskCache.json"])
    }

    func testAnAccountIDThatIsNotAGoogleIDIsRefused() {
        let store = FileTaskCacheStore(directoryURL: directoryURL)

        store.save(cache("x"), accountID: "../escape")
        store.save(cache("y"), accountID: "person@example.com")

        XCTAssertEqual(fileNames(), [])
        XCTAssertNil(store.load(accountID: "../escape"))
    }

    func testEachAccountHasItsOwnQueueFile() {
        let store = FilePendingEditStore(directoryURL: directoryURL)

        store.save(edits("Groceries"), accountID: first)
        store.save(edits("Projects"), accountID: second)

        XCTAssertEqual(store.load(accountID: first)?.conflicts.first?.title, "Groceries")
        XCTAssertEqual(store.load(accountID: second)?.conflicts.first?.title, "Projects")
        XCTAssertEqual(fileNames(), ["PendingEdits.\(first).json", "PendingEdits.\(second).json"])

        store.clear(accountID: first)
        XCTAssertNil(store.load(accountID: first))
        XCTAssertNotNil(store.load(accountID: second))

        store.save(edits("Old"))
        store.clearAll()
        XCTAssertEqual(fileNames(), [])
    }

    func testAQueueAccountIDThatIsNotAGoogleIDIsRefused() {
        let store = FilePendingEditStore(directoryURL: directoryURL)

        store.save(edits("x"), accountID: "../escape")

        XCTAssertEqual(fileNames(), [])
    }

    // MARK: Queue model

    func testAnEditKeepsItsAccountWhenMerged() {
        var queue = PendingEditQueue()
        let before = OfflineEditTestCase.task("t1", "Buy milk")
        var first = before
        first.title = "Buy oat milk"
        var second = first
        second.title = "Buy soy milk"

        queue.enqueue(.update(listID: "l1", before: before, after: first), accountID: self.first)
        queue.enqueue(.update(listID: "l1", before: first, after: second), accountID: self.first)

        XCTAssertEqual(queue.edits.count, 1)
        XCTAssertEqual(queue.edits.first?.accountID, self.first)
    }

    func testAnEditSavedWithoutAnAccountStillDecodes() throws {
        let edit = PendingEdit(kind: .createList(listID: "local-1", title: "Groceries"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(edit)) as? [String: Any])
        json.removeValue(forKey: "accountID")

        let decoded = try JSONDecoder().decode(PendingEdit.self, from: JSONSerialization.data(withJSONObject: json))

        XCTAssertNil(decoded.accountID)
        XCTAssertEqual(decoded.kind, edit.kind)
    }
}
