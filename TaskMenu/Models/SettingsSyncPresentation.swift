import Foundation

/// The settings sync in words, the same in both apps' Settings.
@MainActor
enum SettingsSyncPresentation {
    static let deleteQuestion = "Delete the synced settings from Google Tasks?"
    static let deleteExplanation = """
        This deletes the \u{201C}\(SettingsSync.listTitle)\u{201D} list and turns the sync off on all your devices. \
        Each device keeps the settings it has.
        """

    static func status(of sync: SettingsSync) -> String {
        guard let record = sync.record else {
            return sync.note ?? """
                Keeps your saved views, account names and settings the same on every device where this is on. They are \
                kept in a list named \u{201C}\(SettingsSync.listTitle)\u{201D} in your Google Tasks, which TaskMenu \
                hides and Google\u{2019}s own apps show. Sign-ins are not included.
                """
        }
        switch sync.problem {
        case .waitingForConnection: return "Waiting for a connection. Changes are kept until then."
        case .accountUnavailable: return "Waiting: the account that holds the settings needs to sign in here."
        case .failed(let reason): return "\(reason) TaskMenu will try again."
        case nil: break
        }
        guard let date = record.lastSync else { return "Syncing…" }
        return "Last synced \(date.formatted(date: .abbreviated, time: .shortened)). "
            + "To share them with another device, turn this on there with the same account."
    }

    /// What needs attention: a list that couldn't be deleted, else lines
    /// that couldn't be read.
    static func mistakes(of sync: SettingsSync) -> String? {
        if let error = sync.deleteError { return error }
        guard sync.isOn, !sync.mistakes.isEmpty else { return nil }
        let shown = sync.mistakes.prefix(5).joined(separator: "\n")
        let rest = sync.mistakes.count > 5 ? "\nand \(sync.mistakes.count - 5) more" : ""
        return "Not understood in \u{201C}\(SettingsSync.listTitle)\u{201D}, and left as it is:\n" + shown + rest
    }

    static func canDeleteList(of accountID: String, in sync: SettingsSync) -> Bool {
        sync.foundLists[accountID]?.isEmpty == false
    }
}
