import XCTest
@testable import TaskMenu

final class PendingEditPresentationTests: XCTestCase {
    private func task(_ title: String, completed: Bool = false) -> TaskItem {
        var task = TaskItem(
            id: "t1",
            title: title,
            notes: nil,
            status: .needsAction,
            due: nil,
            selfLink: nil,
            parent: nil,
            position: nil,
            updated: "2026-12-10T10:00:00.000Z"
        )
        task.isCompleted = completed
        return task
    }

    // MARK: Status line

    /// One status line replaces the offline error strip and the sync strip.
    private let now = Date(timeIntervalSince1970: 1_797_500_000)

    private func line(
        offline: Bool = false,
        savedAt: Date? = nil,
        queued: Int = 0,
        progress: PendingEditSyncProgress? = nil,
        conflicts: Int = 0,
        signingOut: Bool = false,
        justSynced: Bool = false,
        compact: Bool = false
    ) -> PendingEditPresentation.StatusLine? {
        PendingEditPresentation.statusLine(
            isOffline: offline,
            savedAt: savedAt,
            now: now,
            calendar: Calendar.current,
            queuedCount: queued,
            progress: progress,
            conflictCount: conflicts,
            isSigningOut: signingOut,
            justSynced: justSynced,
            compact: compact
        )
    }

    private func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    func testNoLineWhenOnlineWithNothingToSay() {
        XCTAssertNil(line())
    }

    func testOfflineWithNothingWaitingSaysWhenTheTasksWereSaved() {
        let savedAt = now.addingTimeInterval(-25 * 60)
        XCTAssertEqual(
            line(offline: true, savedAt: savedAt),
            .init(kind: .offline, text: "Offline · showing tasks saved at \(time(savedAt))", action: nil)
        )
    }

    func testASaveFromAnotherDayNamesTheDay() {
        let savedAt = now.addingTimeInterval(-3 * 86_400)
        let day = savedAt.formatted(date: .abbreviated, time: .omitted)
        XCTAssertEqual(
            line(offline: true, savedAt: savedAt)?.text,
            "Offline · showing tasks saved \(day), \(time(savedAt))"
        )
    }

    func testOfflineWithoutASavedCopySaysOffline() {
        XCTAssertEqual(line(offline: true), .init(kind: .offline, text: "Offline", action: nil))
    }

    func testOfflineWithChangesWaitingCountsThemAndKeepsTheSavedTime() {
        let savedAt = now.addingTimeInterval(-60)
        XCTAssertEqual(
            line(offline: true, savedAt: savedAt, queued: 3)?.text,
            "Offline · 3 changes waiting · saved \(time(savedAt))"
        )
        XCTAssertEqual(line(offline: true, queued: 1)?.text, "Offline · 1 change waiting")
        XCTAssertEqual(line(offline: true, queued: 1)?.kind, .offline)
    }

    func testOfflineWithConflictsStillOffersReview() {
        XCTAssertEqual(line(offline: true, queued: 2, conflicts: 1)?.action, .review)
    }

    func testAReplayShowsProgressAheadOfEverythingElse() {
        XCTAssertEqual(
            line(queued: 3, progress: PendingEditSyncProgress(completed: 1, total: 4), conflicts: 2),
            .init(kind: .syncing(fractionCompleted: 0.25), text: "Syncing 2 of 4 changes…", action: nil)
        )
        XCTAssertEqual(
            line(progress: PendingEditSyncProgress(completed: 0, total: 1))?.text,
            "Syncing 1 of 1 change…"
        )
    }

    func testSyncAndSignOutOffersToCancel() {
        XCTAssertEqual(
            line(offline: true, queued: 3, signingOut: true),
            .init(kind: .offline, text: "Offline · signing out after 3 changes sync", action: .cancelSignOut)
        )
        XCTAssertEqual(
            line(queued: 2, progress: PendingEditSyncProgress(completed: 0, total: 2), signingOut: true)?.action,
            .cancelSignOut
        )
    }

    func testOnlineWithChangesWaiting() {
        XCTAssertEqual(
            line(queued: 2),
            .init(kind: .waiting, text: "2 changes waiting to sync", action: nil)
        )
    }

    func testConflictsAloneOfferReview() {
        XCTAssertEqual(
            line(conflicts: 1),
            .init(kind: .conflicts, text: "1 change conflicts with an edit made elsewhere", action: .review)
        )
        XCTAssertEqual(line(conflicts: 2)?.text, "2 changes conflict with edits made elsewhere")
    }

    func testAFinishedSyncSaysSoUntilSomethingElseHappens() {
        XCTAssertEqual(line(justSynced: true), .init(kind: .synced, text: "All changes synced", action: nil))
        XCTAssertEqual(line(offline: true, justSynced: true)?.kind, .offline)
        XCTAssertEqual(line(queued: 1, justSynced: true)?.kind, .waiting)
    }

    func testTheTinyLayoutGetsTheShortWording() {
        let savedAt = now.addingTimeInterval(-60)
        XCTAssertEqual(line(offline: true, savedAt: savedAt, compact: true)?.text, "Offline")
        XCTAssertEqual(line(offline: true, savedAt: savedAt, queued: 3, compact: true)?.text, "Offline · 3 waiting")
        XCTAssertEqual(line(queued: 2, compact: true)?.text, "2 waiting")
        XCTAssertEqual(
            line(progress: PendingEditSyncProgress(completed: 1, total: 3), compact: true)?.text,
            "Syncing 2 of 3…"
        )
        XCTAssertEqual(line(conflicts: 2, compact: true)?.text, "2 conflicts")
        XCTAssertEqual(line(justSynced: true, compact: true)?.text, "Synced")
    }

    func testAWaitingSignOutAlwaysShowsALine() {
        XCTAssertEqual(
            line(signingOut: true),
            .init(kind: .waiting, text: "Signing out after the last change", action: .cancelSignOut)
        )
    }

    // MARK: Conflict alerts

    func testChangedElsewhereOffersKeepMineAndShowsGooglesVersion() {
        let conflict = PendingEditConflict(
            edit: PendingEdit(kind: .update(listID: "l", before: task("Buy milk"), after: task("Buy oat milk"))),
            serverTask: task("Buy soy milk"),
            reason: .changedElsewhere
        )

        let alert = PendingEditPresentation.conflictAlert(for: conflict)

        XCTAssertEqual(alert.messageText, "“Buy oat milk” was changed on another device")
        XCTAssertEqual(
            alert.informativeText,
            "Your change: Title: Buy milk → Buy oat milk.\nGoogle Tasks now has: “Buy soy milk”."
        )
        XCTAssertEqual(alert.keepMineTitle, "Keep Mine")
        XCTAssertEqual(alert.keepGooglesTitle, "Keep Google's")
        XCTAssertEqual(alert.laterTitle, "Later")
    }

    /// With the same title, the question would not show what else is there.
    func testChangedElsewhereNamesTheOtherFieldsChangedThere() {
        var server = task("Buy milk", completed: true)
        server.notes = "Two litres"
        server.due = "2026-12-30T00:00:00.000Z"
        let conflict = PendingEditConflict(
            edit: PendingEdit(kind: .update(listID: "l", before: task("Buy milk"), after: task("Buy oat milk"))),
            serverTask: server,
            reason: .changedElsewhere
        )

        XCTAssertEqual(
            PendingEditPresentation.conflictAlert(for: conflict).informativeText,
            "Your change: Title: Buy milk → Buy oat milk.\nGoogle Tasks now has: “Buy milk”."
                + "\nAlso changed there: notes, scheduled date, marked completed."
        )
    }

    func testAWidgetCompletionDoesNotClaimTheNotesChanged() {
        var server = task("Buy soy milk")
        server.notes = "Two litres"
        let conflict = PendingEditConflict(
            edit: PendingEdit(kind: .complete(listID: "l", task: task("Buy milk"))),
            serverTask: server,
            reason: .changedElsewhere
        )

        XCTAssertFalse(PendingEditPresentation.conflictAlert(for: conflict).informativeText.contains("notes"))
    }

    func testAnEditOfATaskDeletedElsewhereCanRecreateIt() {
        let conflict = PendingEditConflict(
            edit: PendingEdit(kind: .update(listID: "l", before: task("Call Sam"), after: task("Call Sam", completed: true))),
            serverTask: nil,
            reason: .deletedElsewhere
        )

        let alert = PendingEditPresentation.conflictAlert(for: conflict)

        XCTAssertEqual(alert.messageText, "“Call Sam” was deleted on another device")
        XCTAssertEqual(
            alert.informativeText,
            "Your change: Marked completed.\nKeep Mine adds the task back with your change."
        )
        XCTAssertEqual(alert.keepMineTitle, "Keep Mine")
        XCTAssertEqual(alert.keepGooglesTitle, "Keep Google's")
    }

    func testAMoveOfATaskDeletedElsewhereCanOnlyBeDiscarded() {
        let conflict = PendingEditConflict(
            edit: PendingEdit(kind: .move(
                listID: "l",
                task: task("Call Sam"),
                parentID: nil,
                previousID: nil,
                destinationListID: nil
            )),
            serverTask: nil,
            reason: .deletedElsewhere
        )

        let alert = PendingEditPresentation.conflictAlert(for: conflict)

        XCTAssertEqual(alert.messageText, "“Call Sam” was deleted on another device")
        XCTAssertEqual(alert.informativeText, "Your change: Reordered.\nThe task no longer exists, so this change can't be saved.")
        XCTAssertNil(alert.keepMineTitle)
        XCTAssertEqual(alert.keepGooglesTitle, "Discard")
    }

    func testAFailedEditOffersToTryAgain() {
        let conflict = PendingEditConflict(
            edit: PendingEdit(kind: .delete(listID: "l", task: task("Call Sam"))),
            serverTask: nil,
            reason: .failed(message: "Server error 500: Backend error")
        )

        let alert = PendingEditPresentation.conflictAlert(for: conflict)

        XCTAssertEqual(alert.messageText, "“Call Sam” could not be saved")
        XCTAssertEqual(alert.informativeText, "Your change: Deleted.\nGoogle Tasks said: Server error 500: Backend error")
        XCTAssertEqual(alert.keepMineTitle, "Try Again")
        XCTAssertEqual(alert.keepGooglesTitle, "Discard")
    }

    // MARK: Sign-out confirmation

    func testSignOutConfirmationOffersToSyncFirst() {
        let one = PendingEditPresentation.signOutConfirmation(queuedCount: 1, conflictCount: 0, action: "Sign Out")
        XCTAssertEqual(one.messageText, "Sign out and discard 1 unsynced change?")
        XCTAssertEqual(
            one.informativeText,
            "It hasn't reached Google Tasks yet. Sync and Sign Out sends it first; Sign Out Anyway deletes it from \(PendingEditPresentation.deviceName)."
        )
        XCTAssertEqual(one.syncFirstTitle, "Sync and Sign Out")
        XCTAssertEqual(one.discardTitle, "Sign Out Anyway")
        XCTAssertEqual(one.cancelTitle, "Cancel")

        let three = PendingEditPresentation.signOutConfirmation(queuedCount: 2, conflictCount: 1, action: "Disconnect")
        XCTAssertEqual(three.messageText, "Disconnect and discard 3 unsynced changes?")
        XCTAssertEqual(
            three.informativeText,
            "They haven't reached Google Tasks yet. Sync and Disconnect sends them first; Disconnect Anyway deletes them from \(PendingEditPresentation.deviceName)."
        )
        XCTAssertEqual(three.syncFirstTitle, "Sync and Disconnect")
        XCTAssertEqual(three.discardTitle, "Disconnect Anyway")
    }

    func testWithOnlyConflictsThereIsNothingToSyncFirst() {
        let conflictsOnly = PendingEditPresentation.signOutConfirmation(queuedCount: 0, conflictCount: 2, action: "Sign Out")
        XCTAssertEqual(conflictsOnly.messageText, "Sign out and discard 2 unsynced changes?")
        XCTAssertEqual(
            conflictsOnly.informativeText,
            "They conflict with edits made elsewhere. Review them first, or Sign Out Anyway to delete them from \(PendingEditPresentation.deviceName)."
        )
        XCTAssertNil(conflictsOnly.syncFirstTitle)
        XCTAssertEqual(conflictsOnly.discardTitle, "Sign Out Anyway")
    }

    func testOtherAccountQuestionSaysWhoseChangesGo() {
        let alert = PendingEditPresentation.otherAccountAlert(
            for: OtherAccountEdits(count: 3, ownerEmail: "me@example.com", currentEmail: "work@example.com")
        )
        XCTAssertEqual(alert.title, "Delete 3 unsynced changes?")
        XCTAssertEqual(
            alert.message,
            "They were made by me@example.com and haven't reached Google Tasks yet. "
                + "Signing in as work@example.com deletes them from \(PendingEditPresentation.deviceName). "
                + "Cancel signs out and keeps them for me@example.com."
        )
        XCTAssertEqual(alert.buttons.map(\.title), ["Cancel", "Sign In Anyway"])
        XCTAssertEqual(alert.buttons.map(\.role), [.cancel, .destructive])

        let unknown = PendingEditPresentation.otherAccountAlert(
            for: OtherAccountEdits(count: 1, ownerEmail: nil, currentEmail: "work@example.com")
        )
        XCTAssertEqual(unknown.title, "Delete 1 unsynced change?")
        XCTAssertTrue(unknown.message.hasPrefix("It was made by another account and hasn't reached"))
    }

}
