import Foundation

/// Wording and choices for the offline edit queue's UI: the strip under the
/// list, the conflict review alerts, and the sign-out confirmation. Kept
/// free of AppKit so it can be tested.
enum PendingEditPresentation {
    #if os(macOS)
    static let deviceName = "this Mac"
    #else
    static let deviceName = "this device"
    #endif

    /// The marker on a task row, or a list in the picker, whose change has
    /// not reached Google yet.
    static let pendingMarkerSymbol = "icloud.and.arrow.up"
    static let pendingMarkerLabel = "Waiting to sync"

    /// The one status line under the list: offline, changes waiting, a
    /// sync in progress, conflicts to review, or a sync that just finished.
    /// Errors keep their own red strip.
    struct StatusLine: Equatable {
        enum Kind: Equatable {
            case offline
            case waiting
            case syncing(fractionCompleted: Double)
            case conflicts
            case synced
        }

        enum Action: Equatable {
            case review
            case cancelSignOut
        }

        var kind: Kind
        var text: String
        var action: Action?
    }

    /// Picks the line from the app's state; nil when there is nothing to say.
    /// `compact` is the Tiny window's short wording.
    static func statusLine(
        isOffline: Bool,
        savedAt: Date?,
        now: Date,
        calendar: Calendar = .current,
        queuedCount: Int,
        progress: PendingEditSyncProgress?,
        conflictCount: Int,
        isSigningOut: Bool,
        justSynced: Bool,
        compact: Bool = false
    ) -> StatusLine? {
        let review: StatusLine.Action? = conflictCount > 0 ? .review : nil
        let changes = { (count: Int) in count == 1 ? "1 change" : "\(count) changes" }

        if let progress {
            let current = min(progress.completed + 1, progress.total)
            let text = compact
                ? "Syncing \(current) of \(progress.total)…"
                : "Syncing \(current) of \(progress.total) \(progress.total == 1 ? "change" : "changes")…"
            return StatusLine(
                kind: .syncing(fractionCompleted: progress.fractionCompleted),
                text: text,
                action: isSigningOut ? .cancelSignOut : nil
            )
        }

        if isOffline {
            var parts = ["Offline"]
            if !compact {
                if isSigningOut, queuedCount > 0 {
                    parts.append("signing out after \(changes(queuedCount)) sync")
                } else if queuedCount > 0 {
                    parts.append("\(changes(queuedCount)) waiting")
                }
                if let savedAt, !isSigningOut {
                    // "07:15" today, "Dec 16, 07:15" on another day.
                    let isToday = calendar.isDate(savedAt, inSameDayAs: now)
                    let time = savedAt.formatted(date: .omitted, time: .shortened)
                    let when = isToday ? time : "\(savedAt.formatted(date: .abbreviated, time: .omitted)), \(time)"
                    parts.append(queuedCount > 0
                        ? "saved \(when)"
                        : "showing tasks saved \(isToday ? "at " : "")\(when)")
                }
            } else if queuedCount > 0 {
                parts.append("\(queuedCount) waiting")
            }
            return StatusLine(
                kind: .offline,
                text: parts.joined(separator: " · "),
                action: isSigningOut ? .cancelSignOut : review
            )
        }

        if isSigningOut, queuedCount > 0 {
            return StatusLine(
                kind: .waiting,
                text: compact ? "\(queuedCount) waiting" : "Signing out after \(changes(queuedCount)) sync",
                action: .cancelSignOut
            )
        }

        if isSigningOut {
            // Nothing queued, but a request is still on its way to Google.
            return StatusLine(kind: .waiting, text: compact ? "Signing out…" : "Signing out after the last change", action: .cancelSignOut)
        }

        if queuedCount > 0 {
            return StatusLine(
                kind: .waiting,
                text: compact ? "\(queuedCount) waiting" : "\(changes(queuedCount)) waiting to sync",
                action: review
            )
        }

        if conflictCount > 0 {
            let text: String
            if compact {
                text = conflictCount == 1 ? "1 conflict" : "\(conflictCount) conflicts"
            } else {
                text = conflictCount == 1
                    ? "1 change conflicts with an edit made elsewhere"
                    : "\(conflictCount) changes conflict with edits made elsewhere"
            }
            return StatusLine(kind: .conflicts, text: text, action: .review)
        }

        if justSynced {
            return StatusLine(kind: .synced, text: compact ? "Synced" : "All changes synced", action: nil)
        }
        return nil
    }

    struct ConflictAlert: Equatable {
        var messageText: String
        var informativeText: String
        /// Nil when the change cannot be sent anyway (a move or delete of a
        /// task Google no longer has).
        var keepMineTitle: String?
        var keepGooglesTitle: String
        var laterTitle: String
    }

    /// The alert, naming the account first when TaskMenu has several.
    static func conflictAlert(for conflict: PendingEditConflict, accountEmail: String?) -> ConflictAlert {
        var alert = conflictAlert(for: conflict)
        if let accountEmail {
            alert.informativeText = "Account: \(accountEmail)\n" + alert.informativeText
        }
        return alert
    }

    /// Added to Remove Account's confirmation when that account has changes
    /// that have not reached Google; removing it deletes them.
    static func removeAccountWarning(unsyncedCount: Int) -> String? {
        switch unsyncedCount {
        case ..<1: nil
        case 1: "1 change in this account hasn't reached Google Tasks yet and will be deleted from \(deviceName)."
        default: "\(unsyncedCount) changes in this account haven't reached Google Tasks yet and will be deleted from \(deviceName)."
        }
    }

    static func conflictAlert(for conflict: PendingEditConflict) -> ConflictAlert {
        let change = "Your change: \(conflict.changeDescription)."
        switch conflict.reason {
        case .changedElsewhere:
            var informative = change
            if let serverTask = conflict.serverTask {
                informative += "\nGoogle Tasks now has: “\(serverTask.title)”."
                let changes = changesElsewhere(for: conflict.edit, serverTask: serverTask)
                if !changes.isEmpty {
                    informative += "\nAlso changed there: \(changes.joined(separator: ", "))."
                }
            }
            return ConflictAlert(
                messageText: "“\(conflict.title)” was changed on another device",
                informativeText: informative,
                keepMineTitle: "Keep Mine",
                keepGooglesTitle: "Keep Google's",
                laterTitle: "Later"
            )
        case .deletedElsewhere:
            let canRecreate: Bool
            if case .update = conflict.edit.kind { canRecreate = true } else { canRecreate = false }
            return ConflictAlert(
                messageText: "“\(conflict.title)” was deleted on another device",
                informativeText: change + (canRecreate
                    ? "\nKeep Mine adds the task back with your change."
                    : "\nThe task no longer exists, so this change can't be saved."),
                keepMineTitle: canRecreate ? "Keep Mine" : nil,
                keepGooglesTitle: canRecreate ? "Keep Google's" : "Discard",
                laterTitle: "Later"
            )
        case let .failed(message):
            var informative = change + "\nGoogle Tasks said: \(message)"
            if case .createTask = conflict.edit.kind {
                informative += "\nIf its parent task or list is gone, Try Again adds it without the parent, or to your first list."
            }
            return ConflictAlert(
                messageText: "“\(conflict.title)” could not be saved",
                informativeText: informative,
                keepMineTitle: "Try Again",
                keepGooglesTitle: "Discard",
                laterTitle: "Later"
            )
        }
    }

    /// What Google's copy of a task has besides its title that the copy the
    /// change was made on did not.
    private static func changesElsewhere(for edit: PendingEdit, serverTask: TaskItem) -> [String] {
        guard let base = edit.serverBase else { return [] }
        var changes: [String] = []
        // The widget never has the notes and the deadline.
        let knowsAllFields = if case .complete = edit.kind { false } else { true }
        if knowsAllFields, (base.notes ?? "") != (serverTask.notes ?? "") { changes.append("notes") }
        if base.due != serverTask.due { changes.append("scheduled date") }
        if knowsAllFields, PendingEditQueue.changesDeadline(from: base, to: serverTask) { changes.append("deadline") }
        if base.isCompleted != serverTask.isCompleted {
            changes.append(serverTask.isCompleted ? "marked completed" : "marked not completed")
        }
        // Then only the subtasks can be why a delete was held back.
        if case .delete = edit.kind, changes.isEmpty, base.title == serverTask.title { changes.append("its subtasks") }
        return changes
    }

    /// Asked before another account's sign-in deletes unsent changes.
    static func otherAccountAlert(for edits: OtherAccountEdits) -> InAppAlert {
        let isOne = edits.count == 1
        let them = isOne ? "it" : "them"
        let made = isOne ? "It was made by" : "They were made by"
        let have = isOne ? "hasn't" : "haven't"
        return InAppAlert(
            icon: .warning,
            title: isOne ? "Delete 1 unsynced change?" : "Delete \(edits.count) unsynced changes?",
            message: "\(made) \(edits.ownerEmail ?? "another account") and \(have) reached Google Tasks yet. "
                + "Signing in as \(edits.currentEmail) deletes \(them) from \(deviceName). "
                + "Cancel signs out and keeps \(them) for \(edits.ownerEmail ?? "that account").",
            buttons: [.cancel, InAppAlert.Button(title: "Sign In Anyway", role: .destructive)]
        )
    }

    struct SignOutConfirmation: Equatable {
        var messageText: String
        var informativeText: String
        /// "Sync and Sign Out"; nil when nothing is queued (only conflicts).
        var syncFirstTitle: String?
        /// "Sign Out Anyway": discards the unsynced changes.
        var discardTitle: String
        var cancelTitle: String
    }

    static func signOutConfirmation(queuedCount: Int, conflictCount: Int, action: String) -> SignOutConfirmation {
        let total = queuedCount + conflictCount
        let isOne = total == 1
        let phrase = action == "Disconnect" ? "Disconnect" : "Sign out"
        let changes = isOne ? "1 unsynced change" : "\(total) unsynced changes"
        let them = isOne ? "it" : "them"
        let anyway = "\(action) Anyway"
        let informative: String
        let syncFirstTitle: String?
        if queuedCount > 0 {
            syncFirstTitle = "Sync and \(action)"
            informative = (isOne ? "It hasn't" : "They haven't")
                + " reached Google Tasks yet. \(syncFirstTitle ?? "") sends \(them) first; \(anyway) deletes \(them) from \(deviceName)."
        } else {
            syncFirstTitle = nil
            informative = (isOne ? "It conflicts" : "They conflict")
                + " with edits made elsewhere. Review \(them) first, or \(anyway) to delete \(them) from \(deviceName)."
        }
        return SignOutConfirmation(
            messageText: "\(phrase) and discard \(changes)?",
            informativeText: informative,
            syncFirstTitle: syncFirstTitle,
            discardTitle: anyway,
            cancelTitle: "Cancel"
        )
    }
}
