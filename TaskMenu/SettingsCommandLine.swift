import Foundation

// STUB: API only, so the tests compile and fail. Implemented in the next commit.

enum SettingsCommand: Equatable, Sendable {
    case export
    case importSettings(apply: Bool)
    case usageError(String)
}

@MainActor
enum SettingsCommandLine {
    static func command(arguments: [String]) -> SettingsCommand? { nil }

    static func isAnotherInstanceRunning(
        bundleIdentifier: String?,
        currentPID: pid_t,
        runningPIDs: (String) -> [pid_t]
    ) -> Bool {
        false
    }

    static func run(
        _ command: SettingsCommand,
        store: any SettingsTransferStore,
        readInput: () -> Data,
        writeOutput: (String) -> Void,
        writeError: (String) -> Void,
        isAnotherInstanceRunning: () -> Bool,
        now: Date
    ) -> Int32 {
        0
    }
}
