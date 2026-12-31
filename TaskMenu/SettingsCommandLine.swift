import AppKit

/// What a settings command-line launch asks for.
enum SettingsCommand: Equatable, Sendable {
    /// `--export-settings`: print the settings JSON to stdout.
    case export
    /// `--import-settings [--yes]`: read JSON from stdin, print the preview,
    /// and apply it only with `--yes`.
    case importSettings(apply: Bool)
    /// Conflicting arguments; printed to stderr, exit 1.
    case usageError(String)
}

/// `TaskMenu.app/Contents/MacOS/TaskMenu --export-settings` and
/// `--import-settings [--yes]`, in every build. Handled at the very start of
/// `main()`, before `NSApplication`, the status item, or `AppState` exist, so
/// these launches never show UI and never touch the network or the Keychain.
/// They read and write the app's own UserDefaults domain, which works inside
/// the sandbox; stdin/stdout/stderr are the only other I/O.
@MainActor
enum SettingsCommandLine {
    static let exportFlag = "--export-settings"
    static let importFlag = "--import-settings"
    static let confirmFlag = "--yes"

    /// nil for a normal launch.
    static func command(arguments: [String]) -> SettingsCommand? {
        let wantsExport = arguments.contains(exportFlag)
        let wantsImport = arguments.contains(importFlag)
        switch (wantsExport, wantsImport) {
        case (true, true):
            return .usageError("Use either \(exportFlag) or \(importFlag), not both.")
        case (true, false):
            return .export
        case (false, true):
            return .importSettings(apply: arguments.contains(confirmFlag))
        case (false, false):
            return nil
        }
    }

    /// Whether another process with this bundle identifier is running (a
    /// running TaskMenu would write its own values back over an import).
    /// `runningPIDs` is injectable for tests.
    static func isAnotherInstanceRunning(
        bundleIdentifier: String?,
        currentPID: pid_t,
        runningPIDs: (String) -> [pid_t]
    ) -> Bool {
        guard let bundleIdentifier else { return false }
        return runningPIDs(bundleIdentifier).contains { $0 != currentPID }
    }

    /// Runs `command` and returns the process exit status: 0 on success, 1 for
    /// bad input or usage, 2 when another instance is running.
    static func run(
        _ command: SettingsCommand,
        store: any SettingsTransferStore,
        readInput: () -> Data,
        writeOutput: (String) -> Void,
        writeError: (String) -> Void,
        isAnotherInstanceRunning: () -> Bool,
        now: Date
    ) -> Int32 {
        switch command {
        case .usageError(let message):
            writeError("TaskMenu: \(message)\n")
            return 1

        case .export:
            writeOutput(SettingsTransfer.exportJSON(store.currentAppSettings, now: now) + "\n")
            return 0

        case .importSettings(let apply):
            guard !isAnotherInstanceRunning() else {
                writeError("TaskMenu: Quit TaskMenu before importing settings; the running app would overwrite them.\n")
                return 2
            }
            guard let text = String(data: readInput(), encoding: .utf8) else {
                writeError("TaskMenu: \(SettingsTransferError.invalidJSON.message)\n")
                return 1
            }
            let preview: SettingsImportPreview
            do {
                preview = try SettingsTransfer.preview(text, against: store)
            } catch let error as SettingsTransferError {
                writeError("TaskMenu: \(error.message)\n")
                return 1
            } catch {
                writeError("TaskMenu: \(error.localizedDescription)\n")
                return 1
            }
            writeOutput(preview.text + "\n")
            if apply {
                let count = SettingsTransfer.apply(preview, to: store)
                writeOutput("Applied \(count) \(count == 1 ? "setting" : "settings").\n")
            } else if !preview.changes.isEmpty {
                writeError("Nothing applied. Run again with \(confirmFlag) to apply.\n")
            }
            return 0
        }
    }

    /// Runs `command` against the real defaults domain and standard streams.
    static func runLive(_ command: SettingsCommand) -> Int32 {
        let status = run(
            command,
            store: UserDefaultsSettingsStore(userDefaults: .standard),
            readInput: { FileHandle.standardInput.readDataToEndOfFile() },
            writeOutput: { FileHandle.standardOutput.write(Data($0.utf8)) },
            writeError: { FileHandle.standardError.write(Data($0.utf8)) },
            isAnotherInstanceRunning: {
                isAnotherInstanceRunning(
                    bundleIdentifier: Bundle.main.bundleIdentifier,
                    currentPID: ProcessInfo.processInfo.processIdentifier,
                    runningPIDs: { identifier in
                        NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                            .map(\.processIdentifier)
                    }
                )
            },
            now: Date()
        )
        // Make sure a value written by --import-settings --yes reaches disk
        // before the process exits.
        UserDefaults.standard.synchronize()
        return status
    }
}
