import Foundation

/// Minimized, versioned DTOs written to the shared App Group container so
/// `TaskMenuWidget` can render without the app running. These are a
/// deliberately narrow projection of `AppState`'s task/list data — never
/// encode `TaskItem`/`TaskList` (or `AppState`) directly, and never add a
/// field carrying notes, account email, OAuth tokens/expirations, raw API
/// response bodies, or notification identifiers. See
/// `TaskMenu/WidgetSupport/README.md` and
/// `scratch/issue-11-desktop-widget/CONTRACT.md`.
struct TaskWidgetSnapshot: Codable, Sendable, Equatable {
    /// Schema version of this snapshot shape. `TaskWidgetSnapshotStore`
    /// treats a stored version greater than
    /// `TaskWidgetConstants.currentSchemaVersion` as unreadable and falls
    /// back to `.empty` rather than throwing into the widget.
    let schemaVersion: Int
    var generatedAt: Date
    var authentication: TaskWidgetAuthenticationState
    var defaultListID: String?
    var lists: [TaskWidgetListSnapshot]
    var accountLooks: [TaskWidgetAccountLook]? = nil
    /// Saved views a widget can show; nil in snapshots written before them.
    var views: [TaskWidgetViewSnapshot]? = nil
    /// Names a sign-in whose account ID is not known yet (`TaskWidgetAccountKey`),
    /// copied to completions that have to wait. Nil once the lists carry an
    /// `accountID`, or with no email known.
    var accountKey: String?

    init(
        schemaVersion: Int = TaskWidgetConstants.currentSchemaVersion,
        generatedAt: Date,
        authentication: TaskWidgetAuthenticationState,
        defaultListID: String?,
        lists: [TaskWidgetListSnapshot]
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.authentication = authentication
        self.defaultListID = defaultListID
        self.lists = lists
    }

    /// A safe, empty snapshot: no lists, signed out. Returned for a missing
    /// file, corrupt JSON, an unsupported future schema, or after an
    /// explicit sign-out/disconnect/demo-exit clear.
    static func empty(generatedAt: Date = Date()) -> TaskWidgetSnapshot {
        TaskWidgetSnapshot(
            generatedAt: generatedAt,
            authentication: .signedOut,
            defaultListID: nil,
            lists: []
        )
    }
}

/// Whether a valid Google session is available to the widget. Deliberately
/// coarser than `AppState`'s auth state: the widget never needs to
/// distinguish OAuth error reasons, only whether it can trust the cache and
/// whether it should ask the user to open TaskMenu.
enum TaskWidgetAuthenticationState: String, Codable, Sendable, Equatable {
    case signedOut
    case signedIn
}

/// One Google Task list's minimized, open-task-only cache.
struct TaskWidgetListSnapshot: Codable, Sendable, Equatable, Identifiable {
    let id: String
    var title: String
    /// When this list's tasks were last confirmed fresh from Google. Used by
    /// `TaskWidgetSnapshotStore.replaceList(_:requestStartedAt:)` for
    /// stale-write protection and by the widget for a "Last updated"
    /// treatment.
    var refreshedAt: Date?
    /// When the network request that produced `refreshedAt`/`tasks` began.
    /// Distinct from `refreshedAt` (the completion time) so a slower request
    /// that started earlier can be rejected even if it completes later.
    var refreshStartedAt: Date?
    var tasks: [TaskWidgetTaskSnapshot]
    /// The Google account (stable ID, never the email) the list belongs to.
    /// `nil` in snapshots written before several accounts, read as the
    /// default account's.
    var accountID: String?

    init(
        id: String,
        title: String,
        refreshedAt: Date? = nil,
        refreshStartedAt: Date? = nil,
        tasks: [TaskWidgetTaskSnapshot] = [],
        accountID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.refreshedAt = refreshedAt
        self.refreshStartedAt = refreshStartedAt
        self.tasks = tasks
        self.accountID = accountID
    }
}

/// One open task, minimized to what the widget can legitimately show or
/// needs to route a completion request: no `notes`.
struct TaskWidgetTaskSnapshot: Codable, Sendable, Equatable, Identifiable {
    let id: String
    var title: String
    var status: TaskItem.TaskStatus
    /// Raw Google due-date wire string (`yyyy-MM-ddT00:00:00.000Z`), parsed
    /// with `TaskItem.dueDate(in:)`/`DateFormatting` semantics by
    /// `TaskWidgetProjection`. Kept as the wire string here, not a `Date`,
    /// so the store never has to guess a time zone before it is displayed.
    var due: String?
    var parent: String?
    var position: String?
    /// Google's `updated` timestamp (RFC 3339), read only by the Last modified
    /// sort. Optional so snapshots written before it existed still decode.
    var updated: String?

    init(
        id: String,
        title: String,
        status: TaskItem.TaskStatus = .needsAction,
        due: String? = nil,
        parent: String? = nil,
        position: String? = nil,
        updated: String? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.due = due
        self.parent = parent
        self.position = position
        self.updated = updated
    }
}

/// One account's color and icon for the widget header, published only when
/// TaskMenu has two or more accounts. Never the account's email or short
/// name.
struct TaskWidgetAccountLook: Codable, Sendable, Equatable {
    var accountID: String
    /// "#RRGGBB".
    var colorHex: String
    /// An SF Symbol name from `AccountIcon.presets`.
    var iconName: String

    /// 0...1 components of `colorHex`; nil when it is not "#RRGGBB".
    var rgb: (red: Double, green: Double, blue: Double)? {
        let digits = colorHex.hasPrefix("#") ? colorHex.dropFirst() : Substring(colorHex)
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return (
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

extension TaskWidgetSnapshot {
    /// The look of `accountID`, when TaskMenu published one.
    func accountLook(for accountID: String?) -> TaskWidgetAccountLook? {
        guard let accountID else { return nil }
        return accountLooks?.first { $0.accountID == accountID }
    }
}

extension TaskWidgetTaskSnapshot {
    /// The task as far as the widget knows it: no notes.
    func taskItem(id: String) -> TaskItem {
        TaskItem(
            id: id,
            title: title,
            notes: nil,
            status: status,
            due: due,
            selfLink: nil,
            parent: parent,
            position: position,
            updated: updated
        )
    }
}
