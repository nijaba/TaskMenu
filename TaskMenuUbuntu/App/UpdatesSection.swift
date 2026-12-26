import Adwaita
import Foundation

/// The version in Settings, with the check for a newer one, and the links.
@MainActor
final class UpdatesSection {
    private(set) lazy var widget = makeWidget()
    private let state: AppState
    private let status = SettingsDialog.text()
    private let check = Button(label: "Check Now")
    private let download = Button(label: "Download").cssClass(.suggestedAction)
    private let checksByItself = Switch()
    private var isShowing = false

    init(state: AppState) { self.state = state }

    private func makeWidget() -> Widget {
        check.onClicked { [state] in Task { await state.checkForUpdatesManually() } }
        download.onClicked { [state] in
            guard let update = state.latestAvailableUpdate else { return }
            state.markUpdateAlertShown(for: update)
            UpdateQuestion.open(update.releaseURL)
        }
        checksByItself.onActiveChanged { [weak self] (isOn: Bool) in
            guard let self, !isShowing else { return }
            state.automaticUpdateChecksEnabled = isOn
        }
        let version = InstalledVersion.shared.version == nil
            ? "Development build" : "Version \(state.currentAppVersionDisplay)"
        let buttons = Box(orientation: .horizontal, spacing: 8)
        buttons.appendAll([download, check])
        let row = SettingsDialog.row(version, buttons, wraps: false)
        return SettingsDialog.section("Updates", [
            row, status, SettingsDialog.row("Automatically check for updates", checksByItself),
        ])
    }

    /// Reads what it shows from `state`, inside the dialog's observation.
    func show() {
        isShowing = true
        defer { isShowing = false }
        checksByItself.active = state.automaticUpdateChecksEnabled
        check.label = state.isCheckingForUpdates ? "Checking…" : "Check Now"
        check.sensitive = !state.isCheckingForUpdates
        download.visible = state.latestAvailableUpdate != nil
        let failure = state.isCheckingForUpdates ? nil : state.updateCheckErrorMessage
        if failure == nil { status.removeCSSClass(.error) } else { status.addCSSClass(.error) }
        if failure == nil { status.addCSSClass(.dimLabel) } else { status.removeCSSClass(.dimLabel) }
        status.text = if state.isCheckingForUpdates {
            "Checking for updates…"
        } else if let failure {
            "Update check failed: \(failure)"
        } else if let update = state.latestAvailableUpdate {
            "\(update.displayVersion) is available."
        } else if let date = state.lastUpdateCheckDate {
            "Up to date · checked \(Self.age(of: date, now: Date()))"
        } else {
            "Not checked yet"
        }
    }

    static func age(of date: Date, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        let (count, unit) = minutes < 60 ? (minutes, "minute") : minutes < 24 * 60
            ? (minutes / 60, "hour") : (minutes / (24 * 60), "day")
        return count < 1 ? "just now" : "\(count) \(unit)\(count == 1 ? "" : "s") ago"
    }

    /// The pages the Mac's Settings links to.
    static func makeAbout() -> Widget {
        let links = [
            ("GitHub", "https://github.com/crazytan/TaskMenu"), ("Discord", "https://discord.gg/2QaR8xVJJm"),
            ("Support", Constants.supportURL.absoluteString), ("Privacy", Constants.privacyURL.absoluteString),
            ("Buy Me a Coffee", "https://buymeacoffee.com/crazytan"),
        ]
        let label = SettingsDialog.text()
        label.markup = links.map { "<a href=\"\(PangoMarkup.escape($1))\">\($0)</a>" }.joined(separator: "   ")
        return SettingsDialog.section("About", [label])
    }
}

/// Looks for updates once a day, and offers one that is there.
@MainActor
enum UpdateQuestion {
    static func run(state: AppState, window: ApplicationWindow) async {
        while !Task.isCancelled {
            if let release = await state.checkForUpdatesIfNeeded() {
                // Not over an app that is only an icon in the top bar.
                while !window.visible { try? await Task.sleep(for: .seconds(30)) }
                await ask(about: release, state: state, window: window)
            }
            // The state itself waits a day between two checks.
            try? await Task.sleep(for: .seconds(60 * 60))
        }
    }

    private static func ask(about release: AppUpdateRelease, state: AppState, window: ApplicationWindow) async {
        let answer = await Questions.ask(
            "TaskMenu \(release.version) is available",
            detail: "You are using TaskMenu \(state.currentAppVersion). Download the latest release from GitHub?",
            choices: [
                .init(id: "skip", title: "Skip This Version"), .init(id: "download", title: "Download", appearance: .suggested),
            ],
            cancelTitle: "Later", over: window
        )
        // "Later" asks again after the next check.
        guard answer != Questions.cancel else { return }
        state.markUpdateAlertShown(for: release)
        if answer == "download" { open(release.releaseURL) }
    }

    static func open(_ page: URL) { UriLauncher(uri: page.absoluteString).launch() }
}
