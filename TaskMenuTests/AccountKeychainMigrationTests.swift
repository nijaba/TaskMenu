import XCTest
@testable import TaskMenu

/// `AccountKeychainMigration` moves today's single sign-in (the unqualified
/// Keychain items) under its Google account ID, then lists the account in
/// the account index. Each run is resumable after a crash between any two
/// writes, and a safe no-op when signed out or already migrated.
final class AccountKeychainMigrationTests: XCTestCase {
    private typealias F = AccountKeychainFixtures

    private func migrate(_ keychain: any KeychainServiceProtocol) -> AccountKeychainMigrationResult {
        AccountKeychainMigration(keychain: keychain).migrateIfNeeded()
    }

    private func unqualifiedItems(_ keychain: InMemoryKeychainService) -> [String] {
        F.unqualifiedKeys.filter { keychain.snapshot()[$0] != nil }
    }

    // MARK: - Nothing to do

    func testFreshInstallIsANoOp() {
        let keychain = InMemoryKeychainService()
        XCTAssertEqual(migrate(keychain), .nothingToMigrate)
        XCTAssertTrue(keychain.snapshot().isEmpty)
    }

    func testUnqualifiedLeftoversWithoutAnIndexAreLeftAlone() throws {
        // No refresh token means signed out; with no index, nothing was ever
        // migrated, so these are not ours to clean.
        let keychain = InMemoryKeychainService()
        try keychain.save(key: F.accessKey, string: "orphan-access")
        let before = keychain.snapshot()

        XCTAssertEqual(migrate(keychain), .nothingToMigrate)
        XCTAssertEqual(keychain.snapshot(), before)
    }

    // MARK: - Single account

    func testSingleAccountMovesUnderItsAccountID() throws {
        let keychain = InMemoryKeychainService()
        try F.seedUnqualified(keychain)
        let before = keychain.snapshot()

        XCTAssertEqual(migrate(keychain), .migrated(accountID: F.first))

        for key in F.unqualifiedKeys {
            XCTAssertEqual(keychain.snapshot()[F.accountKey(key, F.first)], before[key], key)
        }
        XCTAssertEqual(unqualifiedItems(keychain), [])
        XCTAssertEqual(F.readIndex(keychain), GoogleAccountIndex(accountIDs: [F.first], defaultAccountID: F.first))
    }

    func testAlreadyMigratedIsANoOp() throws {
        let keychain = InMemoryKeychainService()
        try F.seedUnqualified(keychain)
        XCTAssertEqual(migrate(keychain), .migrated(accountID: F.first))
        let migrated = keychain.snapshot()

        XCTAssertEqual(migrate(keychain), .nothingToMigrate)
        XCTAssertEqual(keychain.snapshot(), migrated)
    }

    func testProfileWithoutAccountIDWaitsAndChangesNothing() throws {
        let keychain = InMemoryKeychainService()
        try F.seedUnqualified(keychain, sub: nil)
        let before = keychain.snapshot()

        XCTAssertEqual(migrate(keychain), .waitingForAccountID)
        XCTAssertEqual(keychain.snapshot(), before)
    }

    func testMissingProfileWaitsAndChangesNothing() throws {
        let keychain = InMemoryKeychainService()
        try F.seedUnqualified(keychain, email: nil)
        let before = keychain.snapshot()

        XCTAssertEqual(migrate(keychain), .waitingForAccountID)
        XCTAssertEqual(keychain.snapshot(), before)
    }

    // MARK: - Crash between any two writes

    func testCrashAtEveryStepResumesAndNeverLosesTheSignIn() throws {
        let reference = InMemoryKeychainService()
        try F.seedUnqualified(reference)
        let counter = CrashingKeychainService(base: reference, mutationsBeforeCrash: nil)
        XCTAssertEqual(migrate(counter), .migrated(accountID: F.first))
        let expected = reference.snapshot()
        let steps = counter.mutationCount
        XCTAssertGreaterThan(steps, 0)

        for crashAfter in 0..<steps {
            let keychain = InMemoryKeychainService()
            try F.seedUnqualified(keychain)
            _ = migrate(CrashingKeychainService(base: keychain, mutationsBeforeCrash: crashAfter))

            // Between the crash and the next launch, whatever reads the
            // active location (the widget) still finds the sign-in.
            let location = GoogleAccountKeychain(keychain: keychain).activeLocation()
            XCTAssertEqual(
                try keychain.readString(key: GoogleAccountKeychain.key(F.refreshKey, for: location)),
                "refresh-1",
                "crash after \(crashAfter) writes lost the refresh token"
            )

            // The next launch finishes the job and lands on the same state.
            _ = migrate(keychain)
            XCTAssertEqual(keychain.snapshot(), expected, "crash after \(crashAfter) writes")
        }
    }

    // MARK: - Old and new both present

    func testBothPresentTheUnqualifiedSignInWins() throws {
        // The unqualified items are only ever newer: a sign-in or a
        // migration that had not finished yet.
        let keychain = InMemoryKeychainService()
        try F.seedAccount(keychain, F.first, access: "old-access", refresh: "old-refresh")
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)
        try F.seedUnqualified(keychain, access: "new-access", refresh: "new-refresh")

        XCTAssertEqual(migrate(keychain), .migrated(accountID: F.first))

        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.accessKey, F.first)), "new-access")
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.refreshKey, F.first)), "new-refresh")
        XCTAssertEqual(unqualifiedItems(keychain), [])
        XCTAssertEqual(F.readIndex(keychain), GoogleAccountIndex(accountIDs: [F.first], defaultAccountID: F.first))
    }

    func testTheUnqualifiedSetReplacesTheAccountsItemsAsAWhole() throws {
        // A newer sign-in without an access token must not be paired with
        // the old access token and expiry.
        let keychain = InMemoryKeychainService()
        try F.seedAccount(keychain, F.first, access: "old-access", refresh: "old-refresh")
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)
        try F.seedUnqualified(keychain, access: nil, refresh: "new-refresh", expiration: nil)

        XCTAssertEqual(migrate(keychain), .migrated(accountID: F.first))

        XCTAssertNil(try keychain.readString(key: F.accountKey(F.accessKey, F.first)))
        XCTAssertNil(try keychain.readString(key: F.accountKey(F.expirationKey, F.first)))
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.refreshKey, F.first)), "new-refresh")
    }

    func testLeftoversOfAnInterruptedCleanupAreRemoved() throws {
        let keychain = InMemoryKeychainService()
        try F.seedAccount(keychain, F.first)
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)
        try F.seedUnqualified(keychain, refresh: nil)
        let accountItems = F.accountKeys(F.first).map { keychain.snapshot()[$0] }

        XCTAssertEqual(migrate(keychain), .cleanedUpLeftovers)

        XCTAssertEqual(unqualifiedItems(keychain), [])
        XCTAssertEqual(F.accountKeys(F.first).map { keychain.snapshot()[$0] }, accountItems)
    }

    // MARK: - Index and default account

    func testASecondAccountJoinsTheIndexWithoutChangingTheDefault() throws {
        let keychain = InMemoryKeychainService()
        try F.seedAccount(keychain, F.first)
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)
        let firstItems = F.accountKeys(F.first).map { keychain.snapshot()[$0] }
        try F.seedUnqualified(keychain, refresh: "refresh-second", sub: F.second)

        XCTAssertEqual(migrate(keychain), .migrated(accountID: F.second))

        XCTAssertEqual(F.readIndex(keychain), GoogleAccountIndex(accountIDs: [F.first, F.second], defaultAccountID: F.first))
        XCTAssertEqual(F.accountKeys(F.first).map { keychain.snapshot()[$0] }, firstItems)
        XCTAssertEqual(try keychain.readString(key: F.accountKey(F.refreshKey, F.second)), "refresh-second")
    }

    func testADefaultWithoutARefreshTokenGivesWayToTheNewSignIn() throws {
        let keychain = InMemoryKeychainService()
        try F.seedIndex(keychain, [F.first], defaultAccountID: F.first)
        try F.seedUnqualified(keychain, sub: F.second)

        XCTAssertEqual(migrate(keychain), .migrated(accountID: F.second))

        XCTAssertEqual(F.readIndex(keychain)?.resolvedDefaultAccountID, F.second)
    }

    // MARK: - Failures leave the sign-in where it was

    func testAFailedWriteLeavesTheUnqualifiedItemsUntouched() throws {
        let keychain = InMemoryKeychainService()
        try F.seedUnqualified(keychain)
        let before = keychain.snapshot()

        XCTAssertEqual(migrate(CrashingKeychainService(base: keychain, mutationsBeforeCrash: 0)), .failed)
        XCTAssertEqual(keychain.snapshot(), before)
    }

    func testAReadBackMismatchLeavesTheUnqualifiedItemsInPlace() throws {
        let keychain = InMemoryKeychainService()
        try F.seedUnqualified(keychain)

        XCTAssertEqual(migrate(CorruptingKeychainService(base: keychain)), .failed)

        XCTAssertEqual(try keychain.readString(key: F.refreshKey), "refresh-1")
        XCTAssertNil(F.readIndex(keychain))
    }

    // MARK: - With the legacy → shared migration

    func testLegacyMigrationDoesNotBringBackUnqualifiedItemsOnceAccountsExist() throws {
        let legacy = InMemoryKeychainService()
        let shared = InMemoryKeychainService(accessGroup: "shared-group")
        try F.seedUnqualified(legacy, refresh: "stale-legacy-refresh")
        try F.seedAccount(shared, F.first)
        try F.seedIndex(shared, [F.first], defaultAccountID: F.first)

        KeychainMigration(legacyKeychain: legacy, sharedKeychain: shared).migrateIfNeeded()

        XCTAssertEqual(unqualifiedItems(shared), [])
        XCTAssertTrue(legacy.snapshot().isEmpty)
        XCTAssertEqual(try shared.readString(key: F.accountKey(F.refreshKey, F.first)), "refresh-\(F.first)")
    }

    @MainActor
    func testLaunchRunsTheLegacyMigrationThenTheAccountMigration() throws {
        let legacy = InMemoryKeychainService()
        let shared = InMemoryKeychainService(accessGroup: "shared-group")
        try F.seedUnqualified(legacy)

        let auth = GoogleAuthService(
            keychain: shared,
            legacyKeychain: legacy,
            migration: KeychainMigration(legacyKeychain: legacy, sharedKeychain: shared)
        )

        XCTAssertTrue(auth.isSignedIn)
        XCTAssertEqual(auth.refreshToken, "refresh-1")
        XCTAssertEqual(auth.accountID, F.first)
        XCTAssertTrue(legacy.snapshot().isEmpty)
        XCTAssertEqual(unqualifiedItems(shared), [])
        XCTAssertEqual(try shared.readString(key: F.accountKey(F.refreshKey, F.first)), "refresh-1")
    }
}
