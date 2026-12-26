import Adwaita
import Foundation
import Observation

/// How the app sits in the desktop: its icon in the top bar, and whether it
/// starts at login.
@MainActor
@Observable
final class DesktopPresence {
    private static let iconKey = "ubuntuTopBarIcon"
    @ObservationIgnored private let application: Application
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let loginItem = LoginItem()
    @ObservationIgnored var open: @MainActor () -> Void = {}
    @ObservationIgnored var newTask: @MainActor () -> Void = {}
    @ObservationIgnored var quit: @MainActor () -> Void = {}
    private var icon: TopBarIcon?

    var wantsIcon: Bool {
        didSet {
            defaults.set(wantsIcon, forKey: Self.iconKey)
            if wantsIcon { icon?.show() } else { icon?.hide() }
        }
    }

    private(set) var startsAtLogin: Bool
    private(set) var loginError: String?

    init(application: Application, defaults: UserDefaults) {
        self.application = application
        self.defaults = defaults
        wantsIcon = defaults.object(forKey: Self.iconKey) as? Bool ?? true
        startsAtLogin = loginItem.isOn
    }

    /// Whether the app stays reachable without its window.
    var isIconShown: Bool { icon?.isShown ?? false }

    func start() {
        icon = TopBarIcon(application: application, items: [
            .init(title: "Open TaskMenu") { [weak self] in self?.open() },
            .init(title: "New Task…") { [weak self] in self?.newTask() },
            .init(title: ""),
            .init(title: "Quit") { [weak self] in self?.quit() },
        ])
        if wantsIcon { icon?.show() }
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
