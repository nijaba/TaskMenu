import Adwaita
import CAdwaita
import Foundation

/// The version in Settings, with the check for a newer one, and the links.
@MainActor
final class UpdatesSection {
    private(set) lazy var widget = makeWidget()
    private let state: AppState
    private let updates = SoftwareUpdateService.shared
    private let status = SettingsWindow.text()
    private let check = Button(label: "Check Now")
    private let isAutomatic = Switch()
    private var isShowing = false
    private let download = Button(label: "Download").cssClass(.suggestedAction)

    private lazy var settingsList = SettingsListSwitch(state: state)
    private lazy var aboutSettingsList = SettingsListSwitch(state: state)

    init(state: AppState) { self.state = state }

    private func makeWidget() -> Widget {
        isAutomatic.onActiveChanged { [weak self] (isOn: Bool) in
            guard let self, !isShowing else { return }
            updates.automaticallyChecksForUpdates = isOn
        }
        check.onClicked { [updates] in Task { await updates.checkNow() } }
        download.onClicked { [updates] in
            guard let update = updates.available else { return }
            updates.markAnswered(update)
            UpdateQuestion.open(update.releaseURL)
        }
        let buttons = Box(orientation: .horizontal, spacing: 8)
        buttons.appendAll([download, check])
        let version = SettingsWindow.row(Self.version(state), buttons, note: status)
        settingsList.followClicks(on: version)
        return SettingsWindow.section("Updates", [
            SettingsWindow.group([SettingsWindow.row("Automatically check for updates", isAutomatic), version]),
            settingsList.widget,
        ])
    }

    private static func version(_ state: AppState) -> String {
        InstalledVersion.shared.version == nil ? "Development build" : "Version \(state.currentAppVersionDisplay)"
    }

    /// Reads what it shows from `state`, inside the window's observation.
    func show() {
        settingsList.show()
        aboutSettingsList.show()
        isShowing = true
        isAutomatic.active = updates.automaticallyChecksForUpdates
        isShowing = false
        check.label = updates.isChecking ? "Checking…" : "Check Now"
        check.sensitive = !updates.isChecking
        download.visible = updates.available != nil
        let failure = updates.isChecking ? nil : updates.errorMessage
        if failure == nil { status.removeCSSClass(.error) } else { status.addCSSClass(.error) }
        if failure == nil { status.addCSSClass(.dimLabel) } else { status.removeCSSClass(.dimLabel) }
        status.text = if updates.isChecking {
            "Checking for updates…"
        } else if let failure {
            "Update check failed: \(failure)"
        } else if let update = updates.available {
            "\(update.displayVersion) is available."
        } else if let date = updates.lastCheckDate {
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

    /// `open` opens the Support window.
    static func makeSupport(open: @escaping @MainActor () -> Void) -> Widget {
        let tip = Button(label: "Leave a Tip…")
        tip.onClicked(open)
        let note = SettingsWindow.note(
            "TaskMenu is free and open source, built with help from its contributors. Tips help keep it going."
        )
        return SettingsWindow.group([SettingsWindow.row("Support TaskMenu", tip, note: note)])
    }

    /// The app's icon, name and version, which can be copied, over the links.
    func makeAbout() -> Widget {
        let icon = Image(icon: .custom(TaskMenuApp.id))
        icon.pixelSize = 72
        let version = Label(Self.version(state)).cssClass(.dimLabel)
        version.selectable = true
        // Else it is all selected as the page opens.
        gtk_widget_set_focusable(version.widgetPointer, 0)
        aboutSettingsList.followClicks(on: version)
        aboutSettingsList.widget.marginTop = 10
        aboutSettingsList.widget.marginBottom = 10
        let about = Box(orientation: .vertical, spacing: 6)
        about.appendAll([
            icon, Label("TaskMenu").cssClass(.title2), version, aboutSettingsList.widget, Self.makeLinks().halign(.center),
        ])
        return about
    }

    /// The pages the Mac's Settings links to.
    static func makeLinks() -> Widget {
        let links = [
            ("Support", Constants.supportURL.absoluteString), ("Discord", Constants.discordURL.absoluteString),
            ("GitHub", "https://github.com/crazytan/TaskMenu"), ("Privacy", Constants.privacyURL.absoluteString),
        ]
        let label = SettingsWindow.text()
        label.markup = links.map { "<a href=\"\(PangoMarkup.escape($1))\">\($0)</a>" }.joined(separator: "   ")
        return label
    }
}

/// The hidden switch under the version number, which five clicks on the version
/// bring up, already on. Off, it goes again.
@MainActor
final class SettingsListSwitch {
    let widget: Widget
    private let state: AppState
    private let toggle = Switch()
    private let note = SettingsWindow.text().cssClass(.dimLabel)
    private var clicks = VersionClicks()
    private var isShowing = false

    init(state: AppState) {
        self.state = state
        widget = SettingsWindow.group([SettingsWindow.row(SettingsSyncPresentation.showListTitle, toggle, note: note)])
        widget.visible = false
        toggle.onActiveChanged { [weak self] (isOn: Bool) in
            guard let self, !isShowing else { return }
            // Not from inside the switch's own signal: it hides the switch.
            Task { self.state.settingsSync.showsList = isOn }
        }
    }

    func followClicks(on version: Widget) {
        let click = GestureClick()
        click.button = 1
        // Before a selectable label takes them.
        click.propagationPhase = .capture
        click.onPressed { [weak self] _, _, _ in
            guard let self, clicks.click() else { return }
            state.settingsSync.showsList = true
        }
        version.addController(click)
    }

    func show() {
        isShowing = true
        defer { isShowing = false }
        let sync = state.settingsSync
        toggle.active = sync.showsList
        note.text = SettingsSyncPresentation.showListNote(of: sync)
        widget.visible = sync.showsList
    }
}

/// Looks for updates once a day, and offers one that is there.
@MainActor
enum UpdateQuestion {
    static func run(_ updates: SoftwareUpdateService, window: ApplicationWindow) async {
        while !Task.isCancelled {
            if let release = await updates.checkIfNeeded() {
                // Not over an app that is only an icon in the top bar.
                while !window.visible { try? await Task.sleep(for: .seconds(30)) }
                await ask(about: release, updates: updates, window: window)
            }
            // The service itself waits a day between two checks.
            try? await Task.sleep(for: .seconds(60 * 60))
        }
    }

    private static func ask(about release: AppUpdateRelease, updates: SoftwareUpdateService, window: ApplicationWindow) async {
        let answer = await Questions.ask(
            "TaskMenu \(release.version) is available",
            detail: "You are using TaskMenu \(updates.currentVersion). Download the latest release from GitHub?",
            choices: [
                .init(id: "skip", title: "Skip This Version"), .init(id: "download", title: "Download", appearance: .suggested),
            ],
            cancelTitle: "Later", over: window
        )
        // "Later" asks again after the next check.
        guard answer != Questions.cancel else { return }
        updates.markAnswered(release)
        if answer == "download" { open(release.releaseURL) }
    }

    static func open(_ page: URL) { UriLauncher(uri: page.absoluteString).launch() }
}
