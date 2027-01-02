import Adwaita
import Foundation
import Observation

/// How the app sits in the desktop: its icon in the top bar, with the task
/// panel under it or else a menu, and whether it starts at login.
@MainActor
@Observable
final class DesktopPresence {
    private static let iconKey = "ubuntuTopBarIcon"
    private static let iconCountKey = "ubuntuTopBarCount"
    private static let frostKey = "ubuntuFrostedBackground"
    @ObservationIgnored private let state: AppState
    @ObservationIgnored private let application: Application
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let loginItem = LoginItem()
    /// Both get the desktop's leave to come to the front, if it gave one.
    @ObservationIgnored var open: @MainActor (_ token: String?) -> Void = { _ in }
    @ObservationIgnored var newTask: @MainActor (_ token: String?) -> Void = { _ in }
    @ObservationIgnored var openSettings: @MainActor (_ token: String?) -> Void = { _ in }
    @ObservationIgnored var openSupport: @MainActor (_ token: String?) -> Void = { _ in }
    @ObservationIgnored var quit: @MainActor () -> Void = {}
    private var icon: TopBarIcon?
    private var panel: TaskPanel?
    @ObservationIgnored private var hadPanel = false
    @ObservationIgnored private var observing: Observing?

    var wantsIcon: Bool {
        didSet {
            defaults.set(wantsIcon, forKey: Self.iconKey)
            if wantsIcon { panel?.show() } else { panel?.hide() }
            showIcon()
        }
    }

    /// The number beside the icon. Not `AppState.menuBarCounterMode`, which
    /// stays on here for the counts in the list menu.
    var iconCount: MenuBarCounterMode {
        didSet { defaults.set(iconCount.rawValue, forKey: Self.iconCountKey) }
    }

    /// Whether windows are see-through and blur what is behind, where the
    /// add-on can. Kept here only: the Mac's Reduce Transparency is synced.
    var wantsFrost: Bool {
        didSet { defaults.set(wantsFrost, forKey: Self.frostKey) }
    }

    /// What stands beside the icon; empty for nothing.
    var iconText: String {
        let count = state.pendingTaskCount(for: iconCount)
        return count > 0 ? String(count) : ""
    }

    private(set) var startsAtLogin: Bool
    private(set) var loginError: String?

    init(application: Application, state: AppState, defaults: UserDefaults) {
        self.application = application
        self.state = state
        self.defaults = defaults
        wantsIcon = defaults.object(forKey: Self.iconKey) as? Bool ?? true
        iconCount = defaults.string(forKey: Self.iconCountKey).flatMap(MenuBarCounterMode.init(rawValue:)) ?? .openTasks
        wantsFrost = defaults.bool(forKey: Self.frostKey)
        startsAtLogin = loginItem.isOn
    }

    /// Whether the app stays reachable without its window.
    var isIconShown: Bool { isPanelShown || icon?.isShown ?? false }

    /// Whether a click on the icon opens the task panel.
    var isPanelShown: Bool { panel?.isShown ?? false }

    /// Under the icon by a right click, as on the Mac.
    var panelItems: [TopBarIcon.Item] {
        [
            .init(title: "Settings…") { [weak self] in self?.openSettings($0) },
            .init(title: ""),
            .init(title: "Quit TaskMenu") { [weak self] _ in self?.quit() },
        ]
    }

    func start(panel: TaskPanel?) {
        self.panel = panel
        icon = TopBarIcon(application: application, items: [
            .init(title: "Open TaskMenu") { [weak self] in self?.open($0) },
            .init(title: "New Task…") { [weak self] in self?.newTask($0) },
            .init(title: ""),
        ] + panelItems)
        if wantsIcon { panel?.show() }
        observing = Observing { [weak self] in self?.showIcon() }
        // Nothing changes in the lists when "Scheduled today" does at midnight.
        Task { [weak self] in
            var day = Calendar.current.startOfDay(for: Date())
            while let self {
                self.showIcon()
                // Today and the overdue tasks are others then, too.
                let today = Calendar.current.startOfDay(for: Date())
                if today != day { state.updateViewsForNewDay() }
                day = today
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// The one with a menu, unless the panel's is there.
    private func showIcon() {
        icon?.label = iconText
        panel?.label = iconText
        // At the start the add-on has yet to answer.
        guard let icon, panel?.isSettled ?? true else { return }
        if isPanelShown {
            hadPanel = true
            icon.place()
        }
        if !wantsIcon || isPanelShown {
            icon.hide()
        } else if !hadPanel {
            icon.show()
        } else if icon.isPlaced {
            // The add-on is off, or the screen was just unlocked and it is
            // about to come back.
            Task {
                try? await Task.sleep(for: .seconds(1))
                if wantsIcon, !isPanelShown, icon.isPlaced { icon.show() }
            }
        }
    }

    func setStartsAtLogin(_ isOn: Bool) {
        do {
            try loginItem.set(isOn)
            loginError = nil
        } catch {
            loginError = "Could not change it: \(error.localizedDescription)"
        }
        startsAtLogin = loginItem.isOn
    }
}
