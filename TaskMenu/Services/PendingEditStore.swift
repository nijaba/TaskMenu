import Foundation

/// What `AppState` keeps across launches for the offline edit queue: the
/// queued edits and the conflicts still waiting for a decision.
struct PendingEditSnapshot: Codable, Sendable, Equatable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    /// The account the edits belong to, when known. Edits saved for another
    /// account are never replayed.
    var accountEmail: String?
    var queue: PendingEditQueue
    var conflicts: [PendingEditConflict]
    /// Edits an expired session left behind, while it is not known yet
    /// whether they belong to the account signed in now. Kept as they were,
    /// beside that account's own. Optional so older files still load.
    var kept: [PendingEditSnapshot]?
    /// Widget completions already taken into the queue, by id. They stay in
    /// the widget's file until Google has them, and must not be taken twice.
    var widgetCompletionIDs: [UUID]?

    var isEmpty: Bool { queue.isEmpty && conflicts.isEmpty }

    init(
        accountEmail: String?,
        queue: PendingEditQueue,
        conflicts: [PendingEditConflict],
        kept: [PendingEditSnapshot] = [],
        widgetCompletionIDs: [UUID] = []
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.accountEmail = accountEmail
        self.queue = queue
        self.conflicts = conflicts
        self.kept = kept.isEmpty ? nil : kept
        self.widgetCompletionIDs = widgetCompletionIDs.isEmpty ? nil : widgetCompletionIDs
    }
}

/// Edits an earlier session left unsent, found while another account signs in.
struct OtherAccountEdits: Equatable, Sendable {
    /// Queued edits, conflicts, and completions made in the widget.
    var count: Int
    /// Whose they are; nil when that is not known, or they are of several.
    var ownerEmail: String?
    var currentEmail: String
}

/// Persistence seam for `PendingEditSnapshot`. Synchronous for the same
/// reason as `TaskCacheStoring`: a save can never land after sign-out's
/// `clear()`.
protocol PendingEditStoring: Sendable {
    func load() -> PendingEditSnapshot?
    func save(_ snapshot: PendingEditSnapshot)
    /// Sign-out: removes everything saved, files set aside included.
    func clear()
    func clearQueue()
    /// One account's file, named by its account ID (never its email);
    /// `nil` is the single file saved before accounts.
    func load(accountID: String?) -> PendingEditSnapshot?
    func save(_ snapshot: PendingEditSnapshot, accountID: String?)
    func clear(accountID: String?)
    /// The queue was sent: removes the account's saved queue, but keeps
    /// anything set aside because it could not be read.
    func clearQueue(accountID: String?)
    /// Every account's file and the single file saved before accounts.
    func clearAll()
}

/// Stores that know only the single file (test doubles) keep working for a
/// session without an account ID.
extension PendingEditStoring {
    func load(accountID: String?) -> PendingEditSnapshot? { accountID == nil ? load() : nil }
    func save(_ snapshot: PendingEditSnapshot, accountID: String?) { if accountID == nil { save(snapshot) } }
    func clear(accountID: String?) { if accountID == nil { clear() } }
    func clearQueue(accountID: String?) { if accountID == nil { clearQueue() } else { clear(accountID: accountID) } }
    func clearQueue() { clear() }
    func clearAll() { clear() }
}

/// Default for tests and `--testing-window`: remembers nothing.
struct NoOpPendingEditStore: PendingEditStoring {
    func load() -> PendingEditSnapshot? { nil }
    func save(_ snapshot: PendingEditSnapshot) {}
    func clear() {}
}

/// One JSON file in Application Support, not Caches: these are the user's
/// unsent changes, and the system may purge Caches.
///
/// A file this version cannot read (damaged, or saved by a newer version
/// with another schema) is never deleted: it is renamed to
/// `PendingEdits-unreadable-<time>.json` beside it, so the edits it holds
/// can still be recovered, and the app starts a new queue. Sign-out's
/// `clear()` removes those files too.
struct FilePendingEditStore: PendingEditStoring {
    static let baseName = "PendingEdits"
    static let fileName = "PendingEdits.json"
    static let setAsidePrefix = "PendingEdits-unreadable-"
    /// Files set aside from one account's queue name it.
    private static let accountSetAsidePrefix = setAsidePrefix + "account-"

    private static func setAsidePrefix(accountID: String?) -> String {
        accountID.map { "\(accountSetAsidePrefix)\($0)-" } ?? setAsidePrefix
    }

    /// The single file saved before accounts.
    let fileURL: URL
    let directoryURL: URL

    init(directoryURL: URL? = nil) {
        let directory = directoryURL ?? Self.defaultDirectoryURL()
        self.directoryURL = directory
        self.fileURL = directory.appendingPathComponent(Self.fileName)
    }

    /// `PendingEdits.<accountID>.json`; nil for an ID that is not a plain
    /// Google account ID, so nothing can be written outside the directory.
    func fileURL(accountID: String?) -> URL? {
        guard let accountID else { return fileURL }
        guard GoogleAccountKeychain.isValidAccountID(accountID) else { return nil }
        return directoryURL.appendingPathComponent("\(Self.baseName).\(accountID).json")
    }

    static func defaultDirectoryURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "dev.crazytan.TaskMenu"
        return support.appendingPathComponent(bundleID, isDirectory: true)
    }

    func load() -> PendingEditSnapshot? { load(accountID: nil) }
    func save(_ snapshot: PendingEditSnapshot) { save(snapshot, accountID: nil) }
    func clear() { clear(accountID: nil) }

    func load(accountID: String?) -> PendingEditSnapshot? {
        guard let fileURL = fileURL(accountID: accountID),
              let data = try? Data(contentsOf: fileURL)
        else { return nil }
        guard let snapshot = try? JSONDecoder().decode(PendingEditSnapshot.self, from: data),
              snapshot.schemaVersion == PendingEditSnapshot.currentSchemaVersion
        else {
            setAside(accountID: accountID)
            return nil
        }
        return snapshot
    }

    /// Moves the queue file out of the way, keeping its contents.
    private func setAside(accountID: String?) {
        guard let fileURL = fileURL(accountID: accountID) else { return }
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let directory = fileURL.deletingLastPathComponent()
        var destination = directory.appendingPathComponent("\(Self.setAsidePrefix(accountID: accountID))\(stamp).json")
        var attempt = 1
        while FileManager.default.fileExists(atPath: destination.path) {
            attempt += 1
            destination = directory.appendingPathComponent("\(Self.setAsidePrefix(accountID: accountID))\(stamp)-\(attempt).json")
        }
        do {
            try FileManager.default.moveItem(at: fileURL, to: destination)
        } catch {
            // Left in place if it cannot be moved.
        }
    }

    func save(_ snapshot: PendingEditSnapshot, accountID: String?) {
        guard let fileURL = fileURL(accountID: accountID) else { return }
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            // The queue stays in memory; the next save tries again.
        }
    }

    func clearQueue() { clearQueue(accountID: nil) }

    func clearQueue(accountID: String?) {
        guard let fileURL = fileURL(accountID: accountID) else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }

    func clear(accountID: String?) {
        clearQueue(accountID: accountID)
        guard fileURL(accountID: accountID) != nil else { return }
        let prefix = Self.setAsidePrefix(accountID: accountID)
        removeFiles { name in
            name.hasPrefix(prefix) && (accountID != nil || !name.hasPrefix(Self.accountSetAsidePrefix))
        }
    }

    func clearAll() {
        removeFiles { name in
            name == Self.fileName || name.hasPrefix(Self.setAsidePrefix)
                || (name.hasPrefix(Self.baseName + ".") && name.hasSuffix(".json"))
        }
    }

    private func removeFiles(where matches: (String) -> Bool) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directoryURL.path)) ?? []
        for name in names where matches(name) {
            try? FileManager.default.removeItem(at: directoryURL.appendingPathComponent(name))
        }
    }
}
