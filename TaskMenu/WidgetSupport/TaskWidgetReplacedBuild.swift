#if os(macOS)
import Foundation

/// A build of TaskMenu, as its Info.plist names it.
struct TaskWidgetBuild: Equatable, Sendable {
    let version: String
    let build: String

    init(version: String, build: String) {
        self.version = version
        self.build = build
    }

    init?(infoDictionary: [String: Any]?) {
        guard let version = infoDictionary?["CFBundleShortVersionString"] as? String,
              let build = infoDictionary?["CFBundleVersion"] as? String else { return nil }
        self.init(version: version, build: build)
    }

    /// Read from the disk each time: `Bundle` keeps what it read at launch.
    init?(installedAt bundleURL: URL) {
        guard let data = try? Data(contentsOf: bundleURL.appendingPathComponent("Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return nil }
        self.init(infoDictionary: plist as? [String: Any])
    }
}

/// Quits the Mac widget's process once another build of TaskMenu is installed
/// in its place. When the old app was renamed beside the new one, macOS keeps
/// the old process but refuses all it draws ("Bundle version did not match"),
/// so the widget would stay as it was. It still asks the old process for each
/// refresh, which is when to check; then macOS starts the new build's.
actor TaskWidgetReplacementGuard {
    static let shared = TaskWidgetReplacementGuard(
        running: TaskWidgetBuild(infoDictionary: Bundle.main.infoDictionary),
        bundleURL: Bundle.main.bundleURL,
        quit: { exit(EXIT_SUCCESS) }
    )

    private let running: TaskWidgetBuild?
    private let bundleURL: URL
    private let quit: @Sendable () -> Void
    private var ticks = 0

    init(running: TaskWidgetBuild?, bundleURL: URL, quit: @escaping @Sendable () -> Void) {
        self.running = running
        self.bundleURL = bundleURL
        self.quit = quit
    }

    /// Does nothing while a tick is being saved: the refresh after it checks
    /// again. Nor when the installed build can't be read, such as halfway
    /// through an update.
    func quitIfReplaced() {
        guard ticks == 0, let running, let installed = TaskWidgetBuild(installedAt: bundleURL),
              installed != running else { return }
        quit()
    }

    func whileTicking<Result: Sendable>(_ work: @Sendable () async throws -> Result) async rethrows -> Result {
        ticks += 1
        defer { ticks -= 1 }
        return try await work()
    }
}
#endif
