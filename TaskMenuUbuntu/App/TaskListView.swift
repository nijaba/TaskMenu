import Adwaita
import Foundation

/// The rows of one section, in a `ListBox`. Changes only the rows that differ
/// from the ones shown.
@MainActor
final class TaskSectionView {
    struct Actions {
        let open: @MainActor (_ id: String) -> Void
        let toggle: @MainActor (_ id: String) -> Void
        let fold: @MainActor (_ id: String) -> Void
        let menu: @MainActor (_ id: String, Widget, _ x: Int, _ y: Int) -> Void
        let delete: @MainActor (_ id: String) -> Void
    }

    let list = ListBox()
    private let actions: Actions
    private var rows: [String: TaskRowWidget] = [:]
    private var shownIDs: [String] = []

    init(actions: Actions) {
        self.actions = actions
        list.selectionMode = .none
        list.onRowActivated { [weak self] row in
            guard let self, shownIDs.indices.contains(row.index) else { return }
            actions.open(shownIDs[row.index])
        }
    }

    func show(_ models: [TaskRowModel], isTiny: Bool) {
        let ids = models.map(\.id)
        let kept = Set(ids)
        for id in shownIDs where !kept.contains(id) {
            if let row = rows.removeValue(forKey: id) { list.remove(row.widget) }
        }
        shownIDs.removeAll { !kept.contains($0) }
        for (index, model) in models.enumerated() {
            let row = rows[model.id] ?? makeRow(model.id)
            rows[model.id] = row
            if index >= shownIDs.count || shownIDs[index] != model.id {
                if let old = shownIDs.firstIndex(of: model.id) {
                    shownIDs.remove(at: old)
                    list.remove(row.widget)
                }
                shownIDs.insert(model.id, at: index)
                list.insert(row.widget, position: index)
            }
            row.update(model, isTiny: isTiny)
        }
        list.visible = !models.isEmpty
        list.setMargins(isTiny ? 0 : 12)
        list.removeCSSClass(isTiny ? "boxed-list" : "tiny-list")
        list.addCSSClass(isTiny ? "tiny-list" : "boxed-list")
    }

    private func makeRow(_ id: String) -> TaskRowWidget {
        let actions = actions
        let row = TaskRowWidget(
            onToggle: { actions.toggle(id) },
            onFold: { actions.fold(id) },
            onMenu: { actions.menu(id, $0, $1, $2) }
        )
        row.widget.addKeyboardShortcut(key: .delete) {
            actions.delete(id)
            return true
        }
        return row
    }
}
