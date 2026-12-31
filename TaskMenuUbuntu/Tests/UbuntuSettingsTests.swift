import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import TaskMenu

final class UbuntuSettingsTests: XCTestCase {
    // MARK: - Settings as text

    @MainActor
    private final class Icon { var count = MenuBarCounterMode.dueToday }

    @MainActor
    private final class Fixture {
        let suite = "UbuntuSettingsTests.\(UUID().uuidString)"
        let state: AppState
        let store: UbuntuSettingsStore
        let icon = Icon()

        init() {
            let state = AppState(
                authService: GoogleAuthService(keychain: TestingWindowKeychainService(), legacyKeychain: nil),
                api: TestingWindowTasksAPI(),
                userDefaults: UserDefaults(suiteName: suite)!,
                dueDateNotificationService: NoOpDueDateNotificationService()
            )
            state.menuBarCounterMode = .openTasks
            self.state = state
            let icon = icon
            store = UbuntuSettingsStore(state: state, iconCount: { icon.count }, setIconCount: { icon.count = $0 })
        }
    }

    func testExportHasTheIconsNumberAndNoMacSettings() async {
        await MainActor.run {
            let text = Fixture().store.exportText(now: Date(timeIntervalSince1970: 0))
            XCTAssertTrue(text.hasPrefix("TaskMenu settings\nVersion: 1\n"))
            XCTAssertTrue(text.contains("Show in menu bar: Due today"))
            for name in ["Reduce transparency", "Editor width"] {
                XCTAssertFalse(text.contains(name), name)
            }
        }
    }

    func testImportChangesTheIconsNumberAndSkipsMacSettings() async throws {
        try await MainActor.run {
            let fixture = Fixture()
            let preview = try fixture.store.preview("""
                TaskMenu settings
                Version: 1
                Reduce transparency: on
                Keep on Top: off
                Show in menu bar: off
                Text size: 115%
                """)
            XCTAssertEqual(preview.changes.map(\.setting), ["Show in menu bar", "Keep on Top", "Text size"])
            XCTAssertEqual(preview.skipped, ["Reduce transparency (only for the Mac app)"])

            XCTAssertEqual(SettingsTransfer.apply(preview, to: fixture.store), 3)
            XCTAssertEqual(fixture.icon.count, .off)
            // The counts in the list menu need this one to stay on.
            XCTAssertEqual(fixture.state.menuBarCounterMode, .openTasks)
            XCTAssertEqual(fixture.state.windowTextScale, 1.15)
        }
    }

    func testOwnExportChangesNothing() async throws {
        try await MainActor.run {
            let store = Fixture().store
            let preview = try store.preview(store.exportText())
            XCTAssertEqual(preview.changes, [])
            XCTAssertEqual(preview.skipped, [])
        }
    }

    // MARK: - Updates

    private func checker(_ json: String, status: Int = 200) -> UbuntuUpdateChecker {
        UbuntuUpdateChecker { request in
            (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func release(_ tag: String, asset: String, draft: Bool = false, prerelease: Bool = false) -> String {
        """
        {"tag_name": "\(tag)", "html_url": "https://example.com/\(tag)", "name": "", "draft": \(draft),
         "prerelease": \(prerelease), "published_at": "2026-12-26T10:00:00Z", "assets": [{"name": "\(asset)"}]}
        """
    }

    func testUpdateIsTheNewestReleaseWithAnUbuntuPackage() async throws {
        let ubuntu = "taskmenu-ubuntu-x86_64.tar.gz"
        let releases = "[" + [
            release("v3.0.0", asset: "TaskMenu.dmg"), release("v2.9.0", asset: ubuntu, prerelease: true),
            release("v2.8.0", asset: ubuntu, draft: true), release("v1.8.0", asset: ubuntu), release("v1.10.0", asset: ubuntu),
        ].joined(separator: ",") + "]"
        let found = try await checker(releases).latestUpdate(currentVersion: "1.7.0")
        XCTAssertEqual(found?.version, "1.10.0")
        XCTAssertEqual(found?.displayVersion, "v1.10.0")
        XCTAssertEqual(found?.releaseURL.absoluteString, "https://example.com/v1.10.0")
        let same = try await checker(releases).latestUpdate(currentVersion: "1.10.0")
        XCTAssertNil(same)
        let none = try await checker("[]").latestUpdate(currentVersion: "1.7.0")
        XCTAssertNil(none)
    }

    func testUpdateCheckFailuresAreErrorsAndDevelopmentBuildsDoNotAsk() async throws {
        do {
            _ = try await checker("{}", status: 403).latestUpdate(currentVersion: "1.7.0")
            XCTFail("should have failed")
        } catch UpdateCheckError.serverError(let status) {
            XCTAssertEqual(status, 403)
        }
        let development = try await checker("{}", status: 403).latestUpdate(currentVersion: "dev")
        XCTAssertNil(development)
    }

    @MainActor
    private func updates(_ defaults: UserDefaults) -> SoftwareUpdateService {
        SoftwareUpdateService(checker: TestingUpdateChecker(), defaults: defaults, currentVersion: "1.7.0")
    }

    @MainActor
    func testAnUpdateIsOfferedOnceADayUntilItIsAnswered() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "UbuntuSettingsTests.\(UUID().uuidString)"))
        let service = updates(defaults)
        let first = await service.checkIfNeeded()
        XCTAssertEqual(first?.version, "9.9.9")
        let soon = await service.checkIfNeeded()
        XCTAssertNil(soon)
        // After a restart the day still counts.
        let restarted = updates(defaults)
        let sameDay = await restarted.checkIfNeeded()
        XCTAssertNil(sameDay)
        let tomorrow = Date().addingTimeInterval(SoftwareUpdateService.checkInterval + 60)
        let next = await restarted.checkIfNeeded(now: tomorrow)
        let release = try XCTUnwrap(next)
        restarted.markAnswered(release)
        let answered = await restarted.checkIfNeeded(now: tomorrow)
        XCTAssertNil(answered)
    }

    @MainActor
    func testTurningUpdateChecksOffSurvivesTheUpgrade() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "UbuntuSettingsTests.\(UUID().uuidString)"))
        defaults.set(false, forKey: "automaticUpdateChecksEnabled")
        let service = updates(defaults)
        let isOn = service.automaticallyChecksForUpdates
        XCTAssertFalse(isOn)
        let release = await service.checkIfNeeded()
        XCTAssertNil(release)
        let again = updates(defaults).automaticallyChecksForUpdates
        XCTAssertFalse(again)
    }

    func testVersionComesFromTheInstalledFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try "VERSION = 1.7.0\nCOMMIT = 2d92225\n".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(InstalledVersion(file: file).version, "1.7.0")
        XCTAssertEqual(InstalledVersion(file: file).commit, "2d92225")
        XCTAssertNil(InstalledVersion(file: file.appendingPathExtension("missing")).version)
    }

    func testAgeOfTheLastCheck() async {
        await MainActor.run {
            let now = Date()
            let ages = [20, 61, 2 * 3600, 49 * 3600].map { UpdatesSection.age(of: now.addingTimeInterval(-Double($0)), now: now) }
            XCTAssertEqual(ages, ["just now", "1 minute ago", "2 hours ago", "2 days ago"])
        }
    }

    // MARK: - Status line

    func testStatusMarksShowTheKindAndTheProgressOfASync() async {
        await MainActor.run {
            let line = PendingEditPresentation.statusLine(
                isOffline: false, savedAt: nil, now: Date(), queuedCount: 3,
                progress: PendingEditSyncProgress(completed: 1, total: 4), conflictCount: 0, isSigningOut: false, justSynced: false
            )
            XCTAssertEqual(line.map { StatusMarks.Mark.line($0.kind).fraction }, 0.25)
            XCTAssertNil(StatusMarks.Mark.line(.offline).fraction)
            XCTAssertNil(StatusMarks.Mark.problem.fraction)
            XCTAssertEqual(StatusMarks.Mark.problem.style, .error)
            XCTAssertEqual(StatusMarks.Mark.line(.conflicts).style, .warning)
        }
    }

    // MARK: - App links

    func testAppLinksAreLinksOnlyWithAnAppToOpenThem() {
        let resolver = TaskAppLinkResolver { $0.scheme == "claude" ? "Claude & Co" : nil }
        XCTAssertEqual(
            NotesMarkup.linked("See claude://chat/1 now", appResolver: resolver),
            "See <a href=\"claude://chat/1\" title=\"Open in Claude &amp;amp; Co\">claude://chat/1</a> now"
        )
        // No app for it, and one that is not on the Mac's list.
        XCTAssertEqual(NotesMarkup.linked("slack://a ssh://b", appResolver: resolver), "slack://a ssh://b")
        XCTAssertEqual(
            NotesMarkup.linked("https://a.example", appResolver: resolver), "<a href=\"https://a.example\">https://a.example</a>"
        )
    }
}
