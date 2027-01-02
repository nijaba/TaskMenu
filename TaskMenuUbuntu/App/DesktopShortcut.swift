import Adwaita
import CAdwaita
import Observation

/// The shortcut that opens TaskMenu from any app. Only the add-on for GNOME can
/// take one; the setting waits for it.
@MainActor
@Observable
final class DesktopShortcut: GlobalHotKeyRegistering {
    /// Whether there is an add-on that can.
    private(set) var isPossible = false
    /// GNOME or another app has the keys.
    private(set) var isTaken = false
    @ObservationIgnored private let addOn: GnomeAddOn?
    @ObservationIgnored private var shortcut: GlobalShortcut?
    @ObservationIgnored private var observing: Observing?
    /// Runs with the desktop's leave to come to the front.
    @ObservationIgnored var pressed: @MainActor (_ token: String?) -> Void = { _ in }

    init(addOn: GnomeAddOn?) {
        self.addOn = addOn
        guard let addOn else { return }
        addOn.on("ShortcutPressed") { [weak self] in self?.pressed($0.first) }
        // Anew each time the add-on comes back.
        observing = Observing { [weak self] in
            let isPresent = addOn.isPresent
            Task { self?.addOnChanged(isPresent: isPresent) }
        }
    }

    private func addOnChanged(isPresent: Bool) {
        guard isPresent else {
            isPossible = false
            return
        }
        let accelerator = shortcut.flatMap(ShortcutKeys.accelerator)
        addOn?.call("GrabShortcut", .text(accelerator ?? "")) { [weak self] answer in
            self?.isPossible = answer != nil
            self?.isTaken = answer == false
        }
    }

    /// `pressed` runs instead of `onPress`, which has no token.
    func register(_ shortcut: GlobalShortcut, onPress _: @escaping @MainActor () -> Void) -> Bool {
        guard let accelerator = ShortcutKeys.accelerator(shortcut) else { return false }
        if let addOn, addOn.isPresent {
            // One of an earlier version has no answer.
            guard addOn.ask("GrabShortcut", .text(accelerator)) ?? true else { return false }
        }
        self.shortcut = shortcut
        isTaken = false
        return true
    }

    func unregister() {
        shortcut = nil
        isTaken = false
        if let addOn, addOn.isPresent { addOn.call("GrabShortcut", .text("")) }
    }
}

/// Shows the shortcut; a click waits for other keys. Escape keeps the old ones,
/// Backspace means none.
@MainActor
final class ShortcutButton {
    let button = Button()
    private let onChange: @MainActor (GlobalShortcut?) -> Void
    private var shortcut: GlobalShortcut?
    private var isWaiting = false

    init(onChange: @escaping @MainActor (GlobalShortcut?) -> Void) {
        self.onChange = onChange
        button.onClicked { [weak self] in
            guard let self else { return }
            isWaiting.toggle()
            showLabel()
        }
        let keys = EventControllerKey()
        gtk_event_controller_set_propagation_phase(keys.opaquePointer, GTK_PHASE_CAPTURE)
        keys.onKeyPressed { [weak self, weak keys] value, code, held in
            guard let self, let keys, isWaiting else { return false }
            pressed(value, code: code, held: held, group: gtk_event_controller_key_get_group(keys.opaquePointer))
            return true
        }
        button.addController(keys)
        let focus = EventControllerFocus()
        focus.onLeave { [weak self] in
            self?.isWaiting = false
            self?.showLabel()
        }
        button.addController(focus)
    }

    func show(_ shortcut: GlobalShortcut?) {
        self.shortcut = shortcut
        showLabel()
    }

    private func showLabel() {
        button.label = isWaiting ? "Press the keys…" : shortcut.map(ShortcutKeys.name) ?? "None"
    }

    private func pressed(_ value: UInt32, code: UInt32, held: GdkModifierType, group: UInt32) {
        func has(_ modifier: GdkModifierType) -> Bool { held.rawValue & modifier.rawValue != 0 }
        let isAlone = ![GDK_CONTROL_MASK, GDK_ALT_MASK, GDK_SHIFT_MASK, GDK_SUPER_MASK].contains(where: has)
        if isAlone, value == guint(GDK_KEY_Escape) {
            isWaiting = false
        } else if isAlone, [guint(GDK_KEY_BackSpace), guint(GDK_KEY_Delete)].contains(value) {
            isWaiting = false
            onChange(nil)
        } else {
            // What the key types without Shift.
            var plain: guint = 0
            gdk_display_translate_key(
                gdk_display_get_default(), code, GdkModifierType(rawValue: 0), Int32(group), &plain, nil, nil, nil
            )
            let text = Unicode.Scalar(gdk_keyval_to_unicode(plain)).map { String(Character($0)) } ?? ""
            guard let shortcut = ShortcutKeys.shortcut(
                key: code, typing: text, control: has(GDK_CONTROL_MASK), alt: has(GDK_ALT_MASK),
                shift: has(GDK_SHIFT_MASK), superKey: has(GDK_SUPER_MASK)
            ) else { return }
            isWaiting = false
            onChange(shortcut)
        }
        showLabel()
    }
}
