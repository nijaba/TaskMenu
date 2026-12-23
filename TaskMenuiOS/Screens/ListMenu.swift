import SwiftUI

/// The "…" menu of the shown list: sorting, completed tasks, and renaming or
/// deleting the list.
struct ListMenu: View {
    @Bindable var state: AppState
    @Binding var showsCompleted: Bool
    @State private var renames = false
    @State private var newTitle = ""
    /// The list being renamed: the one on screen can change meanwhile.
    @State private var listToRename: TaskList?
    @State private var deletion: TaskListDeletionSummary?

    var body: some View {
        Menu("List Options", systemImage: "ellipsis") {
            Picker("Sort by", selection: $state.taskSortOrder) {
                ForEach(TaskSortOrder.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.inline)
            Section {
                Toggle("Reverse order", isOn: $state.isTaskSortReversed)
                Toggle("Show completed", isOn: $showsCompleted)
            }
            if let list = state.selectedList {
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
            deletion.map(TaskListManagementPresentation.deleteConfirmationTitle) ?? "",
            isPresented: Binding { deletion != nil } set: { if !$0 { deletion = nil } },
            presenting: deletion
        ) { summary in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await state.deleteTaskList(summary.listID) } }
        } message: { summary in
            Text(TaskListManagementPresentation.deleteConfirmationDetail(for: summary))
        }
    }
}

/// The "…" menu of the shown saved view. Its settings belong to the view.
struct ViewMenu: View {
    let state: AppState
    let view: SavedView
    @State private var edits = false
    @State private var confirmsDeletion = false

    private var pane: TaskListPane { state.primaryPane }

    var body: some View {
        Menu("View Options", systemImage: "ellipsis") {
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
            Section {
                Button("Edit View…") { edits = true }
                Button("Delete View…", role: .destructive) { confirmsDeletion = true }
            }
        }
        .holdsLayout(while: edits || confirmsDeletion)
        .sheet(isPresented: $edits) { ViewEditor(state: state, view: view) { _ in } }
        .alert(SavedViewPresentation.deleteTitle(view), isPresented: $confirmsDeletion) {
            Button("Cancel", role: .cancel) {}
            Button("Delete View", role: .destructive) { state.deleteView(view.id) }
        } message: {
            Text(SavedViewPresentation.deleteDetail)
        }
    }
}
