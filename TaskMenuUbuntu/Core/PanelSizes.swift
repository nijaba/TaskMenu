import Foundation

/// The panel's usual sizes, by the names the Mac's popover has them. It can
/// be dragged smaller here.
enum TaskMenuMetrics {
    static func minimumPopoverSize(sideBySide: Bool) -> CGSize {
        CGSize(width: sideBySide ? 2 * 380 + 1 : 380, height: 520)
    }

    /// Room for the panes and the line under them, and never smaller than
    /// with one list.
    static func minimumPopoverSize(panes: WindowPaneLayout) -> CGSize {
        let usual = minimumPopoverSize(sideBySide: false)
        return CGSize(
            width: max(panes.minimumSize.width, Double(usual.width)),
            height: max(panes.minimumSize.height + statusLineHeight, Double(usual.height))
        )
    }

    static let statusLineHeight = 36.0
}

/// The panel has a size for one list, for two and for panes, as on the Mac.
enum PanelMode: Equatable {
    case one, two, panes
}

@MainActor
extension AppState {
    var panelMode: PanelMode { popoverShowsPanes ? .panes : sideBySideListsEnabled ? .two : .one }

    /// The size it was dragged to, no bigger than `screen`; the usual one until
    /// then. Panes start with the size of what they replace, or what they need.
    func panelSize(screen: CGSize) -> CGSize {
        let size: CGSize
        if popoverShowsPanes {
            let replaced = popoverSize(sideBySide: sideBySideListsEnabled) ?? .zero
            let needed = TaskMenuMetrics.minimumPopoverSize(panes: windowPaneLayout)
            size = popoverPanesSize
                ?? CGSize(width: max(replaced.width, needed.width), height: max(replaced.height, needed.height))
        } else {
            size = popoverSize(sideBySide: sideBySideListsEnabled)
                ?? TaskMenuMetrics.minimumPopoverSize(sideBySide: sideBySideListsEnabled)
        }
        return CGSize(width: min(size.width, screen.width), height: min(size.height, screen.height))
    }

    func setPanelSize(_ size: CGSize, for mode: PanelMode) {
        switch mode {
        case .one: setPopoverSize(size, sideBySide: false)
        case .two: setPopoverSize(size, sideBySide: true)
        case .panes: setPopoverPanesSize(size)
        }
    }

    /// Runs a pane command. A dragged panel grows if the panes it shows, a new
    /// one included, no longer fit.
    func changePanelPanes(hidden: [TaskListPaneID], _ change: () -> Void) {
        let before = windowPaneLayout
        change()
        guard windowPaneLayout != before, let size = popoverPanesSize else { return }
        var hidden = hidden
        while !hidden.isEmpty, windowPaneLayout.hiding(hidden).listLeaves.isEmpty { hidden.removeLast() }
        let needed = TaskMenuMetrics.minimumPopoverSize(panes: windowPaneLayout.hiding(hidden))
        guard needed.width > size.width || needed.height > size.height else { return }
        setPopoverPanesSize(CGSize(width: max(size.width, needed.width), height: max(size.height, needed.height)))
    }

    /// Versions before the panes kept one size, and beside it the width from
    /// before the second list, 0 without one.
    func takeOverPanelSize(from defaults: UserDefaults) {
        let keys = ["ubuntuPanelWidth", "ubuntuPanelHeight", "ubuntuPanelOneListWidth"]
        let sides = keys.map { defaults.integer(forKey: $0) }
        keys.forEach { defaults.removeObject(forKey: $0) }
        guard sides[0] > 0, sides[1] > 0 else { return }
        setPopoverSize(CGSize(width: sides[2] > 0 ? sides[2] : sides[0], height: sides[1]), sideBySide: false)
        if sides[2] > 0 { setPopoverSize(CGSize(width: sides[0], height: sides[1]), sideBySide: true) }
    }
}
