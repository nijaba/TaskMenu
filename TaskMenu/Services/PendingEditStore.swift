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

    init(accountEmail: String?, queue: PendingEditQueue, conflicts: [PendingEditConflict]) {
        self.schemaVersion = Self.currentSchemaVersion
        self.accountEmail = accountEmail
        self.queue = queue
        self.conflicts = conflicts
    }
}

/// Persistence seam for `PendingEditSnapshot`. Synchronous for the same
/// reason as `TaskCacheStoring`: a save can never land after sign-out's
/// `clear()`.
protocol PendingEditStoring: Sendable {
    func load() -> PendingEditSnapshot?
    func save(_ snapshot: PendingEditSnapshot)
    func clear()
    /// One account's file, named by its account ID (never its email);
    /// `nil` is the single file saved before accounts.
    func load(accountID: String?) -> PendingEditSnapshot?
    func save(_ snapshot: PendingEditSnapshot, accountID: String?)
    func clear(accountID: String?)
    /// Every account's file and the single file saved before accounts.
    func clearAll()
}

/// Stores that know only the single file (test doubles) keep working for a
/// session without an account ID.
extension PendingEditStoring {
    func load(accountID: String?) -> PendingEditSnapshot? { accountID == nil ? load() : nil }
    func save(_ snapshot: PendingEditSnapshot, accountID: String?) { if accountID == nil { save(snapshot) } }
    func clear(accountID: String?) { if accountID == nil { clear() } }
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
struct FilePendingEditStore: PendingEditStoring {
    static let baseName = "PendingEdits"
    static let fileName = "PendingEdits.json"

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
            clear(accountID: accountID)
            return nil
        }
        return snapshot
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

    func clear(accountID: String?) {
        guard let fileURL = fileURL(accountID: accountID) else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }

    func clearAll() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directoryURL.path)) ?? []
        for name in names where name == Self.fileName
            || (name.hasPrefix(Self.baseName + ".") && name.hasSuffix(".json")) {
            try? FileManager.default.removeItem(at: directoryURL.appendingPathComponent(name))
        }
    }
}
