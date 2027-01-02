import XCTest
@testable import TaskMenu

/// `GoogleAccountKeychain`: per-account key names, the account index, which
/// location is active, and removing one account without touching another.
final class GoogleAccountKeychainTests: XCTestCase {
    private typealias F = AccountKeychainFixtures

    // MARK: - Keys

    func testAccountKeysAreSuffixedWithTheAccountID() {
        XCTAssertEqual(
            GoogleAccountKeychain.key(F.refreshKey, for: .account(F.first)),
            "\(F.refreshKey).\(F.first)"
        )
        XCTAssertEqual(GoogleAccountKeychain.key(F.refreshKey, for: .pending), F.refreshKey)
    }

    func testAccountIDValidation() {
        XCTAssertTrue(GoogleAccountKeychain.isValidAccountID(F.first))
        XCTAssertTrue(GoogleAccountKeychain.isValidAccountID("abc_DEF-123"))
        XCTAssertFalse(GoogleAccountKeychain.isValidAccountID(""))
        XCTAssertFalse(GoogleAccountKeychain.isValidAccountID("  "))
        XCTAssertFalse(GoogleAccountKeychain.isValidAccountID("a b"))
        XCTAssertFalse(GoogleAccountKeychain.isValidAccountID("a.b"))
        XCTAssertFalse(GoogleAccountKeychain.isValidAccountID("person@example.com"))
    }

    // MARK: - Index

    func testIndexRoundTrips() throws {
        let keychain = InMemoryKeychainService()
        let store = GoogleAccountKeychain(keychain: keychain)
        let index = GoogleAccountIndex(accountIDs: [F.first, F.second], defaultAccountID: F.second)

        try store.writeIndex(index)

        XCTAssertEqual(store.readIndex(), index)
    }

    func testResolvedDefaultFallsBackToTheFirstAccount() {
        XCTAssertEqual(GoogleAccountIndex(accountIDs: [F.first, F.second], defaultAccountID: F.second).resolvedDefaultAccountID, F.second)
        XCTAssertEqual(GoogleAccountIndex(accountIDs: [F.first, F.second], defaultAccountID: nil).resolvedDefaultAccountID, F.first)
        XCTAssertEqual(GoogleAccountIndex(accountIDs: [F.first], defaultAccountID: "gone").resolvedDefaultAccountID, F.first)
        XCTAssertNil(GoogleAccountIndex(accountIDs: [], defaultAccountID: nil).resolvedDefaultAccountID)
    }

    func testWritingAnEmptyIndexDeletesIt() throws {
        let keychain = InMemoryKeychainService()
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)

        try GoogleAccountKeychain(keychain: keychain).writeIndex(GoogleAccountIndex())

        XCTAssertNil(try keychain.read(key: GoogleAccountKeychain.indexKey))
    }

    // MARK: - Active location

    func testSignedOutIsPending() {
        XCTAssertEqual(GoogleAccountKeychain(keychain: InMemoryKeychainService()).activeLocation(), .pending)
    }

    func testTheDefaultAccountIsActive() throws {
        let keychain = InMemoryKeychainService()
        try F.seedAccount(keychain, F.first)
        try F.seedAccount(keychain, F.second)
        try F.seedIndex(keychain, [F.first, F.second], defaultAccountID: F.second)

        XCTAssertEqual(GoogleAccountKeychain(keychain: keychain).activeLocation(), .account(F.second))
    }

    func testAnUnqualifiedSignInIsActiveUntilItIsMigrated() throws {
        let keychain = InMemoryKeychainService()
        try F.seedAccount(keychain, F.first)
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)
        try F.seedUnqualified(keychain, sub: nil)

        XCTAssertEqual(GoogleAccountKeychain(keychain: keychain).activeLocation(), .pending)
    }

    // MARK: - Isolation

    func testRemovingOneAccountLeavesTheOther() throws {
        let keychain = InMemoryKeychainService()
        try F.seedAccount(keychain, F.first)
        try F.seedAccount(keychain, F.second)
        try F.seedIndex(keychain, [F.first, F.second], defaultAccountID: F.first)
        let secondItems = F.accountKeys(F.second).map { keychain.snapshot()[$0] }

        try GoogleAccountKeychain(keychain: keychain).removeAccount(F.first)

        for key in F.accountKeys(F.first) {
            XCTAssertNil(keychain.snapshot()[key], key)
        }
        XCTAssertEqual(F.accountKeys(F.second).map { keychain.snapshot()[$0] }, secondItems)
        XCTAssertEqual(F.readIndex(keychain), GoogleAccountIndex(accountIDs: [F.second], defaultAccountID: F.second))
    }

    func testRemovingTheLastAccountDeletesTheIndex() throws {
        let keychain = InMemoryKeychainService()
        try F.seedAccount(keychain, F.first)
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)

        try GoogleAccountKeychain(keychain: keychain).removeAccount(F.first)

        XCTAssertTrue(keychain.snapshot().isEmpty)
    }

    func testClearingThePendingSignInLeavesAccounts() throws {
        let keychain = InMemoryKeychainService()
        try F.seedAccount(keychain, F.first)
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)
        let accountState = keychain.snapshot()
        try F.seedUnqualified(keychain, sub: nil)

        try GoogleAccountKeychain(keychain: keychain).clear(.pending)

        XCTAssertEqual(keychain.snapshot(), accountState)
    }

    func testClearingActiveCredentialsRemovesOnlyTheDefaultAccount() throws {
        let keychain = InMemoryKeychainService()
        try F.seedAccount(keychain, F.first)
        try F.seedAccount(keychain, F.second)
        try F.seedIndex(keychain, [F.first, F.second], defaultAccountID: F.second)

        try GoogleAccountKeychain(keychain: keychain).clearActiveCredentials()

        XCTAssertNil(try keychain.readString(key: F.accountKey(F.refreshKey, F.second)))
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.refreshKey, F.first)), "refresh-\(F.first)")
        XCTAssertEqual(F.readIndex(keychain)?.accountIDs, [F.first])
    }
}
