import Adwaita
import Observation

/// Keep on Top: the window stays over the others and on every workspace, but
/// behind another app's window that fills the screen. Only the add-on for GNOME
/// can do this.
@MainActor
@Observable
final class WindowOnTop {
    /// Whether there is an add-on that can.
    private(set) var isPossible = false
    @ObservationIgnored private var observing: Observing?

    init(state: AppState, addOn: GnomeAddOn?, window: ApplicationWindow) {
        guard let addOn else { return }
        let path = addOn.path(of: window)
        observing = Observing { [weak self] in
            let isOn = state.windowKeepsOnTop
            guard addOn.isPresent else {
                Task { self?.isPossible = false }
                return
            }
            addOn.call("KeepOnTop", .path(path), .flag(isOn)) { self?.isPossible = $0 != nil }
        }
    }
}
