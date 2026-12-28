import SwiftUI

/// The "…" menu of the shown list: sorting, completed tasks, and renaming or
/// deleting the list.
struct ListMenu: View {
    let state: AppState
    let pane: TaskListPane
    @Binding var showsCompleted: Bool
    var showsTwoLists: Binding<Bool>?
    let select: () -> Void
    @State private var renames = false
    @State private var newTitle = ""
    /// The list being renamed: the one on screen can change meanwhile.
    @State private var listToRename: TaskList?
    @State private var deletion: TaskListDeletionSummary?

    var body: some View {
        Menu("List Options", systemImage: "ellipsis") {
            Button("Select Tasks", systemImage: "checkmark.circle", action: select)
            Picker("Sort by", selection: Binding { pane.sortOrder } set: { state.setSortOrder($0, in: pane) }) {
                ForEach(TaskSortOrder.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.inline)
            Section {
                Toggle("Reverse order", isOn: Binding { pane.isSortReversed } set: { state.setSortReversed($0, in: pane) })
                Toggle("Show completed", isOn: $showsCompleted)
            }
            TwoListsToggle(isOn: showsTwoLists)
            if let list = state.selectedList(in: pane) {
                Section {
                    Button("Rename List…") {
                        listToRename = list
                        newTitle = list.title
                        renames = true
                    }
                    .disabled(!state.canManageTaskList(list.id))
                    Button("Delete List…", role: .destructive) {
                        // Google is asked first how much would be deleted.
                        Task { deletion = await state.deletionSummary(forList: list.id) }
                    }
                    .disabled(!state.canDeleteTaskList(list.id))
                } footer: {
                    if state.isDefaultTaskList(list.id) {
                        Text(TaskListManagementPresentation.defaultListDeleteNote)
                    }
                }
            }
        }
        .holdsLayout(while: renames || deletion != nil)
        .alert("Rename List", isPresented: $renames, presenting: listToRename) { list in
            TextField("Name", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { Task { await state.renameTaskList(list.id, to: newTitle) } }
        }
        .alert(
            deletion.map { TaskListManagementPresentation.deleteAlert(for: $0).title } ?? "",
            isPresented: Binding { deletion != nil } set: { if !$0 { deletion = nil } },
            presenting: deletion
        ) { summary in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await state.deleteTaskList(summary.listID) } }
        } message: { summary in
            Text(TaskListManagementPresentation.deleteAlert(for: summary).message)
        }
    }
}

/// The "…" menu of the shown saved view. Its settings belong to the view.
struct ViewMenu: View {
    let state: AppState
    let pane: TaskListPane
    let view: SavedView
    var showsTwoLists: Binding<Bool>?
    let select: () -> Void
    /// The view being edited or deleted: the one on screen can change meanwhile.
    @State private var viewToEdit: SavedView?
    @State private var viewToDelete: SavedView?

    var body: some View {
        Menu("View Options", systemImage: "ellipsis") {
            Button("Select Tasks", systemImage: "checkmark.circle", action: select)
            Picker("Sort by", selection: Binding { view.sort } set: { state.setViewSort($0, in: pane) }) {
                ForEach(SavedViewSort.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.inline)
            Section {
                Toggle("Reverse order", isOn: Binding { view.isSortReversed } set: {
                    state.setViewSortReversed($0, in: pane)
                })
                Toggle("Show completed", isOn: Binding { view.showsCompleted } set: {
                    state.setViewShowsCompleted($0, in: pane)
                })
            }
            TwoListsToggle(isOn: showsTwoLists)
            Section {
                Button("Edit View…") { viewToEdit = view }
                Button("Delete View…", role: .destructive) { viewToDelete = view }
            }
        }
        .holdsLayout(while: viewToEdit != nil || viewToDelete != nil)
        .sheet(item: $viewToEdit) { ViewEditor(state: state, view: $0) { _ in } }
        .alert(
            viewToDelete.map(SavedViewPresentation.deleteTitle) ?? "",
            isPresented: Binding { viewToDelete != nil } set: { if !$0 { viewToDelete = nil } },
            presenting: viewToDelete
        ) { view in
            Button("Cancel", role: .cancel) {}
            Button("Delete View", role: .destructive) { state.deleteView(view.id) }
        } message: { _ in
            Text(SavedViewPresentation.deleteDetail)
        }
    }
}

/// Only on an iPad, in a window with room for both.
private struct TwoListsToggle: View {
    let isOn: Binding<Bool>?

    var body: some View {
        if let isOn {
            Section { Toggle("Show Two Lists", systemImage: "rectangle.split.2x1", isOn: isOn) }
        }
    }
}
