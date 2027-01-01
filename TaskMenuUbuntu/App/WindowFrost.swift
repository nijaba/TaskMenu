import Adwaita

/// The see-through background of a window, blurred behind as on the Mac. The
/// add-on for GNOME blurs; without it the background is solid, as text would be
/// hard to read. Off until asked for: some screens show glitches.
@MainActor
final class WindowFrost {
    static let styles = """
        window.frosted { background-color: alpha(@window_bg_color, 0.78); }
        window.frosted toolbarview, window.frosted headerbar, window.frosted .top-bar, window.frosted .bottom-bar,
        window.frosted navigation-view, window.frosted statuspage { background-color: transparent; }
        """

    private var observing: Observing?

    init(desktop: DesktopPresence, addOn: GnomeAddOn?, window: ApplicationWindow) {
        guard let addOn else { return }
        let path = addOn.path(of: window)
        observing = Observing { [weak window] in
            let isOn = desktop.wantsFrost
            guard addOn.isPresent else {
                window?.removeCSSClass("frosted")
                return
            }
            addOn.call("Frost", .path(path), .flag(isOn)) { answer in
                window?.setClass("frosted", isOn && answer != nil)
            }
        }
    }
}
