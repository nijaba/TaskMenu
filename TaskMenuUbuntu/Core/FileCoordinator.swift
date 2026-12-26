import Foundation

/// Foundation's file coordination, as far as the shared code uses it: turns
/// on a lock file per document (`flock`), also between processes.
final class NSFileCoordinator {
    struct ReadingOptions: OptionSet { let rawValue: Int }
    struct WritingOptions: OptionSet { let rawValue: Int }

    func coordinate(readingItemAt url: URL, options: ReadingOptions, error: inout NSError?, byAccessor body: (URL) -> Void) {
        withLock(LOCK_SH, on: url, body)
    }

    func coordinate(writingItemAt url: URL, options: WritingOptions, error: inout NSError?, byAccessor body: (URL) -> Void) {
        withLock(LOCK_EX, on: url, body)
    }

    private func withLock(_ mode: Int32, on url: URL, _ body: (URL) -> Void) {
        let lockURL = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).lock")
        let file = open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        defer { if file >= 0 { close(file) } }
        if file >= 0 { flock(file, mode) }
        body(url)
    }
}
