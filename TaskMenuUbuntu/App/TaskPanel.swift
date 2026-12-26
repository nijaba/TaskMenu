import Adwaita
import Foundation
import Observation

/// The tasks under the icon in GNOME's top bar, as on the Mac: the add-on for
/// GNOME draws the icon and puts the panel's window under it. Without the
/// add-on `isShown` stays false.
@MainActor
@Observable
final class TaskPanel {
    /// Whether the add-on shows the icon.
    private(set) var isShown = false
    /// Whether it is known if it does.
    private(set) var isSettled = false
    /// The text beside the icon.
    @ObservationIgnored var label = "" {
        didSet { if label != oldValue, isWanted, addOn.isPresent { attach() } }
    }
    @ObservationIgnored private let addOn: GnomeAddOn
    @ObservationIgnored private let windowPath: String
    @ObservationIgnored private let items: [TopBarIcon.Item]
    @ObservationIgnored private var isWanted = false
    @ObservationIgnored private var observing: Observing?

    /// A click on the icon runs `clicked`, a right click shows `items`, and
    /// `dismissed` runs for a click on the desktop itself outside the panel.
    init(
        addOn: GnomeAddOn, window: ApplicationWindow, items: [TopBarIcon.Item],
        clicked: @escaping @MainActor () -> Void, dismissed: @escaping @MainActor () -> Void
    ) {
        self.addOn = addOn
        self.items = items
        windowPath = addOn.path(of: window)
        addOn.on("Clicked") { _ in clicked() }
        addOn.on("Dismissed") { _ in dismissed() }
        addOn.on("Chosen") { texts in
            guard texts.count == 2, let index = Int(texts[0]), items.indices.contains(index) else { return }
            items[index].action(texts[1])
        }
        // The add-on goes and comes back when the screen is locked.
        observing = Observing { [weak self] in
            guard let self, addOn.isSettled else { return }
            let isPresent = addOn.isPresent
            Task { self.addOnChanged(isPresent: isPresent) }
        }
    }

    private func addOnChanged(isPresent: Bool) {
        guard isPresent else {
            isShown = false
            isSettled = true
            return
        }
        // One of an earlier version has no menu.
        addOn.call("SetMenu", .pairs(items.enumerated().map { (String($0.offset), $0.element.title) }))
        if isWanted { attach() } else { isSettled = true }
    }

    func show() {
        guard !isWanted else { return }
        isWanted = true
        if addOn.isPresent { attach() }
    }

    func hide() {
        guard isWanted else { return }
        isWanted = false
        isShown = false
        if addOn.isPresent { addOn.call("Detach") }
    }

    private func attach() {
        addOn.call("Attach", .path(windowPath), .text(label)) { [weak self] answer in
            guard let self else { return }
            isShown = answer != nil && isWanted && addOn.isPresent
            isSettled = true
        }
    }
}
