import Foundation

/// What `AppState` saves so TaskMenu can open with the account's lists and
/// tasks before Google answers, or when there is no connection at all.
struct TaskCacheSnapshot: Codable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    /// The signed-in account the snapshot belongs to, when known. A snapshot
    /// saved for another account is never restored.
    var accountEmail: String?
    /// When the snapshot was written; shown while offline.
    var savedAt: Date
    var taskLists: [TaskList]
    /// Lists that were fully fetched, and those in `partialListIDs`. A
    /// placeholder for a list never fetched is not saved.
    var tasksByListID: [String: [TaskItem]]
    /// When each list's tasks were last fetched from Google. A list missing
    /// here (or a file saved before this existed) dates from `savedAt`.
    var savedAtByListID: [String: Date]?
    /// Lists never fetched whose saved tasks are only those moved into them.
    /// Optional so a file saved before this existed still loads.
    var partialListIDs: Set<String>?

    init(
        accountEmail: String?,
        savedAt: Date,
        taskLists: [TaskList],
        tasksByListID: [String: [TaskItem]],
        savedAtByListID: [String: Date]? = nil,
        partialListIDs: Set<String>? = nil
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.accountEmail = accountEmail
        self.savedAt = savedAt
        self.taskLists = taskLists
        self.tasksByListID = tasksByListID
        self.savedAtByListID = savedAtByListID
        self.partialListIDs = partialListIDs
    }

    /// When `listID`'s saved tasks were fetched.
    func savedAt(forList listID: String) -> Date {
        savedAtByListID?[listID] ?? savedAt
    }
}

/// Persistence seam for `TaskCacheSnapshot`. Synchronous on purpose:
/// `AppState` calls it on the main actor so a save can never land after the
/// `clear()` of a sign-out.
protocol TaskCacheStoring: Sendable {
    func load() -> TaskCacheSnapshot?
    func save(_ snapshot: TaskCacheSnapshot)
    func clear()
    /// One account's file, named by its account ID (never its email);
    /// `nil` is the single file saved before accounts.
    func load(accountID: String?) -> TaskCacheSnapshot?
    func save(_ snapshot: TaskCacheSnapshot, accountID: String?)
    func clear(accountID: String?)
    /// Every account's file and the single file saved before accounts.
    func clearAll()
}

/// Stores that know only the single file (test doubles) keep working for a
/// session without an account ID.
extension TaskCacheStoring {
    func load(accountID: String?) -> TaskCacheSnapshot? { accountID == nil ? load() : nil }
    func save(_ snapshot: TaskCacheSnapshot, accountID: String?) { if accountID == nil { save(snapshot) } }
    func clear(accountID: String?) { if accountID == nil { clear() } }
    func clearAll() { clear() }
}

/// Default for tests and `--testing-window`: remembers nothing.
struct NoOpTaskCacheStore: TaskCacheStoring {
    func load() -> TaskCacheSnapshot? { nil }
    func save(_ snapshot: TaskCacheSnapshot) {}
    func clear() {}
}

/// One JSON file in the app's Caches directory. The system may purge Caches,
/// which only costs an offline launch its saved tasks; Google stays the
/// source of truth. Unreadable, corrupt, or newer-schema files are treated
/// as missing and removed.
struct FileTaskCacheStore: TaskCacheStoring {
    static let baseName = "TaskCache"
    static let fileName = "TaskCache.json"

    /// The single file saved before accounts.
    let fileURL: URL
    let directoryURL: URL

    init(directoryURL: URL? = nil) {
        let directory = directoryURL ?? Self.defaultDirectoryURL()
        self.directoryURL = directory
        self.fileURL = directory.appendingPathComponent(Self.fileName)
    }

    /// `TaskCache.<accountID>.json`; nil for an ID that is not a plain
    /// Google account ID, so nothing can be written outside the directory.
    func fileURL(accountID: String?) -> URL? {
        guard let accountID else { return fileURL }
        guard GoogleAccountKeychain.isValidAccountID(accountID) else { return nil }
        return directoryURL.appendingPathComponent("\(Self.baseName).\(accountID).json")
    }

    static func defaultDirectoryURL() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "dev.crazytan.TaskMenu"
        return caches.appendingPathComponent(bundleID, isDirectory: true)
    }

    func load() -> TaskCacheSnapshot? { load(accountID: nil) }
    func save(_ snapshot: TaskCacheSnapshot) { save(snapshot, accountID: nil) }
    func clear() { clear(accountID: nil) }

    func load(accountID: String?) -> TaskCacheSnapshot? {
        guard let fileURL = fileURL(accountID: accountID),
              let data = try? Data(contentsOf: fileURL)
        else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(TaskCacheSnapshot.self, from: data),
              snapshot.schemaVersion == TaskCacheSnapshot.currentSchemaVersion
        else {
            clear(accountID: accountID)
            return nil
        }
        return snapshot
    }

    func save(_ snapshot: TaskCacheSnapshot, accountID: String?) {
        guard let fileURL = fileURL(accountID: accountID) else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            // A failed save only means the next offline launch shows older
            // (or no) saved tasks; never surface it as an error.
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
