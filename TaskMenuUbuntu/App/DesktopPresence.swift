import Adwaita
import Foundation
import Observation

/// How the app sits in the desktop: its icon in the top bar, and whether it
/// starts at login.
@MainActor
@Observable
final class DesktopPresence {
    private static let iconKey = "ubuntuTopBarIcon"
    private static let iconCountKey = "ubuntuTopBarCount"
    @ObservationIgnored private let state: AppState
    @ObservationIgnored private let application: Application
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let loginItem = LoginItem()
    /// Both get the desktop's leave to come to the front, if it gave one.
    @ObservationIgnored var open: @MainActor (_ token: String?) -> Void = { _ in }
    @ObservationIgnored var newTask: @MainActor (_ token: String?) -> Void = { _ in }
    @ObservationIgnored var quit: @MainActor () -> Void = {}
    private var icon: TopBarIcon?
    @ObservationIgnored private var observing: Observing?

    var wantsIcon: Bool {
        didSet {
            defaults.set(wantsIcon, forKey: Self.iconKey)
            if wantsIcon { icon?.show() } else { icon?.hide() }
        }
    }

    /// The number beside the icon. Not `AppState.menuBarCounterMode`, which
    /// stays on here for the counts in the list menu.
    var iconCount: MenuBarCounterMode {
        didSet { defaults.set(iconCount.rawValue, forKey: Self.iconCountKey) }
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
        startsAtLogin = loginItem.isOn
    }

    /// Whether the app stays reachable without its window.
    var isIconShown: Bool { icon?.isShown ?? false }

    func start() {
        icon = TopBarIcon(application: application, items: [
            .init(title: "Open TaskMenu") { [weak self] in self?.open(self?.icon?.takeToken()) },
            .init(title: "New Task…") { [weak self] in self?.newTask(self?.icon?.takeToken()) },
            .init(title: ""),
            .init(title: "Quit") { [weak self] in self?.quit() },
        ])
        observing = Observing { [weak self] in self?.showCount() }
        if wantsIcon { icon?.show() }
        // Nothing changes in the lists when "Scheduled today" does at midnight.
        Task { [weak self] in
            while let self {
                self.showCount()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func showCount() { icon?.label = iconText }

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
