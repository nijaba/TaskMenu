import Foundation

/// The launch switches of the testing mode, named like the Mac app's. Every
/// one of them needs `--testing-window`; a normal launch ignores them.
struct LaunchOptions: Equatable {
    var isTesting = false
    /// `--signed-out`: the sign-in screen.
    var isSignedOut = false
    /// `--demo`: straight into demo mode.
    var isDemo = false
    /// `--offline`: every Google call fails like a lost connection.
    var isOffline = false
    /// `--accounts 2`: a second fake account, `work@example.com`.
    var hasTwoAccounts = false
    /// `--settings`: opens Settings.
    var opensSettings = false
    /// `--list <id>`: opens that seeded list once the lists have loaded.
    var listID: String?

    static let unitTestHost = LaunchOptions(isTesting: true, isSignedOut: true)
}

extension LaunchOptions {
    init(arguments: [String]) {
        guard arguments.contains("--testing-window") else { return }
        func value(of flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            return arguments[index + 1]
        }
        isTesting = true
        isSignedOut = arguments.contains("--signed-out")
        isDemo = arguments.contains("--demo")
        isOffline = arguments.contains("--offline")
        hasTwoAccounts = value(of: "--accounts") == "2"
        opensSettings = arguments.contains("--settings")
        listID = value(of: "--list")
    }
}
