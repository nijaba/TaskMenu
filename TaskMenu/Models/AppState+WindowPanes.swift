import Foundation

/// The resizable window's pane commands: split, close, move, dock, change a
/// pane's role and resize. Each keeps `WindowPaneLayout`'s rules (a list
/// always, an editor at most once), gives a new list pane a list, and makes
/// the pane it acts on the window's active list pane where that applies.
extension AppState {
    /// Split Right / Split Down: a new list pane beside `id`, showing the
    /// list after the one `id` shows. Returns the new pane's id.
    @discardableResult
    func splitWindowPane(_ id: TaskListPaneID, toward direction: WindowPaneDirection) -> TaskListPaneID? {
        var layout = windowPaneLayout
        let newID = TaskListPaneID.makeWindowPaneID()
        guard layout.insert(WindowPaneLeaf(paneID: newID, role: .list), beside: id, toward: direction) else { return nil }
        let source = windowPaneLayout.leaf(id)?.role == .list ? listPane(for: id) : listPane(for: activeWindowListPaneID)
        let pane = listPane(for: newID)
        windowPaneLayout = layout
        seedWindowListPane(pane, after: source.selectedListId ?? primaryPane.selectedListId)
        activeWindowListPaneID = newID
        return newID
    }

    /// Close Pane. A window-only list pane forgets its list and sort; the
    /// primary and secondary keep theirs for the popover.
    @discardableResult
    func closeWindowPane(_ id: TaskListPaneID) -> Bool {
        var layout = windowPaneLayout
        guard layout.close(id) else { return false }
        windowPaneLayout = layout
        forgetWindowPane(id)
        return true
    }

    /// Show as List / Show as Editor. A pane that becomes a list gets a
    /// list if it never had one.
    @discardableResult
    func setWindowPaneRole(_ id: TaskListPaneID, to role: WindowPaneRole) -> Bool {
        var layout = windowPaneLayout
        guard layout.setRole(id, to: role) else { return false }
        windowPaneLayout = layout
        if role == .list {
            seedWindowListPane(listPane(for: id), after: listPane(for: activeWindowListPaneID).selectedListId)
            activeWindowListPaneID = id
        }
        return true
    }

    /// Move Left/Right/Up/Down.
    @discardableResult
    func moveWindowPane(_ id: TaskListPaneID, toward direction: WindowPaneDirection) -> Bool {
        var layout = windowPaneLayout
        guard layout.move(id, toward: direction) else { return false }
        windowPaneLayout = layout
        return true
    }

    /// Move, with the pane it trades places with.
    @discardableResult
    func swapWindowPanes(_ id: TaskListPaneID, with other: TaskListPaneID) -> Bool {
        var layout = windowPaneLayout
        guard layout.swap(id, with: other) else { return false }
        windowPaneLayout = layout
        return true
    }

    /// A pane dragged by its header onto another pane's edge.
    @discardableResult
    func dockWindowPane(_ id: TaskListPaneID, beside target: TaskListPaneID, toward edge: WindowPaneDirection) -> Bool {
        var layout = windowPaneLayout
        guard layout.dock(id, beside: target, toward: edge) else { return false }
        windowPaneLayout = layout
        return true
    }

    /// A divider was dragged, with these panes hidden for want of room.
    func setWindowPaneFractions(_ fractions: [Double], atSplit path: [Int], hiding hidden: [TaskListPaneID] = []) {
        var layout = windowPaneLayout
        guard layout.setFractions(fractions, atSplit: path, hiding: hidden) else { return }
        windowPaneLayout = layout
    }

    /// A click, a key press or a selection in a list pane of the window.
    func activateWindowListPane(_ id: TaskListPaneID) {
        guard windowPaneLayout.leaf(id)?.role == .list, activeWindowListPaneID != id else { return }
        activeWindowListPaneID = id
    }
}
