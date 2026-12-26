import Foundation

/// The version and commit that install.sh writes beside the app; the Mac app
/// has them in its Info.plist.
struct InstalledVersion: Sendable {
    static let shared = InstalledVersion(file: installedFile)

    /// Nil for a build run without install.sh.
    let version: String?
    let commit: String?

    init(file: URL) {
        let values = InstalledConfig(files: [file])
        version = values["VERSION"]
        commit = values["COMMIT"]
    }

    private static var installedFile: URL {
        let program = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        return program.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("share/taskmenu/version")
    }
}
