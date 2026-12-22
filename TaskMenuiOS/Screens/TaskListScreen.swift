import SwiftUI

/// One list's tasks.
struct TaskListScreen: View {
    @Bindable var state: AppState
    let openTask: OpenTask
    @Binding var selectedTaskID: String?
    @AppStorage("showsCompletedTasks") private var showsCompleted = true
    @State private var addsTask = false
    @State private var taskToDelete: TaskItem?

    var body: some View {
        let rows = TaskRows(state: state, showsCompleted: showsCompleted)
        List(selection: $selectedTaskID) {
            Section {
                ForEach(rows.active, id: \.task.id) { row($0) }
                    .onMove(perform: canDrag ? { move(rows.active, from: $0, to: $1) } : nil)
            } header: {
                if let account = accountName { Text(account).textCase(nil) }
            }
            if !rows.completed.isEmpty {
                Section("Completed · \(rows.completed.count)") {
                    ForEach(rows.completed, id: \.task.id) { row($0) }
                }
            }
        }
        // A middle column is plain by default.
        .listStyle(.insetGrouped)
        .overlay { if rows.isEmpty { emptyState } }
        .refreshable { await state.refreshShownList() }
        .searchable(text: $state.searchText, prompt: "Search this list")
        .navigationTitle(state.selectedList?.title ?? "")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { ListMenu(state: state, showsCompleted: $showsCompleted) }
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 0) {
                StatusFooter(state: state)
                    .frame(maxWidth: .infinity)
                Button { addsTask = true } label: {
                    Image(systemName: "plus").font(.title2.weight(.semibold)).frame(width: 32, height: 32)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .keyboardShortcut("n")
                .accessibilityLabel("New Task")
                .padding(.trailing, 20)
            }
        }
        .sheet(isPresented: $addsTask) { NewTaskSheet(state: state) }
        .deleteConfirmation(
            of: taskToDelete,
            isPresented: Binding { taskToDelete != nil } set: { if !$0 { taskToDelete = nil } }
        ) { [taskToDelete] in
            guard let taskToDelete else { return }
            openTask.save?()
            await state.deleteTask(taskToDelete)
        }
    }

    private var accountName: String? {
        state.paneAccount(state.primaryPane)?.displayName ?? state.accounts.first?.displayName
    }

    // MARK: - Rows

    private func row(_ entry: TaskListTaskEntry) -> some View {
        let task = entry.task
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            TaskCheckbox(state: state, task: task)
            TaskRowText(
                task: task,
                showsNotes: state.notesPreviewEnabled,
                isPending: state.isPending(taskID: task.id)
            )
        }
        .padding(.leading, CGFloat(entry.indentLevel) * 28)
        .moveDisabled(task.isCompleted)
        .swipeActions(edge: .leading) {
            Button(task.isCompleted ? "Not Done" : "Done", systemImage: task.isCompleted ? "circle" : "checkmark") {
                Task { await state.toggleTask(task) }
            }
            .tint(.accentColor)
        }
        // Not a full swipe, and no destructive role: that would take the row
        // away before the question is answered.
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash") { taskToDelete = task }.tint(.red)
        }
        .contextMenu { menu(for: task) }
    }

    @ViewBuilder
    private func menu(for task: TaskItem) -> some View {
        if canDrag {
            ForEach(TaskMoveCommand.allCases.filter { applies($0, to: task) }, id: \.self) { command in
                Button(command.title) { Task { await state.moveTask(task, by: command) } }
            }
        }
        let destinations = task.parent == nil ? state.moveDestinationLists(for: task, in: state.primaryPane) : []
        if !destinations.isEmpty {
            Menu("Move to List", systemImage: "list.bullet") {
                ForEach(destinations) { list in
                    Button(list.title) {
                        openTask.save?()
                        Task { await state.moveTask(task, toList: list.id) }
                    }
                }
            }
        }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { taskToDelete = task }
    }

    private func applies(_ command: TaskMoveCommand, to task: TaskItem) -> Bool {
        taskMoveDestination(
            for: command, taskID: task.id, in: state.tasks, rootsReversed: state.isTaskSortReversed
        ) != nil
    }

    // MARK: - Dragging

    /// Search hides rows, so a drop between two results has no clear place.
    private var canDrag: Bool { state.canReorderTasks && !state.isSearching }

    private func move(_ rows: [TaskListTaskEntry], from source: IndexSet, to offset: Int) {
        guard let source = source.first,
              let destination = taskDropDestination(
                in: rows, from: source, to: offset, reversed: state.isTaskSortReversed
              )
        else { return }
        Task {
            await state.moveTask(rows[source].task, toParent: destination.parentID, after: destination.previousTaskID)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch EmptyTaskList.reason(in: state) {
        case .loading:
            ProgressView()
        case .noSearchResults:
            ContentUnavailableView.search(text: state.searchText)
        case .noTasks:
            ContentUnavailableView("No Tasks", systemImage: "checkmark.circle")
        case .notLoaded:
            CantLoadView(title: "Can't Load This List") { await state.refreshShownList() }
        }
    }
}
