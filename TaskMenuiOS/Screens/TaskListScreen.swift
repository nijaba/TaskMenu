import SwiftUI

/// The tasks of one list or saved view.
struct TaskListScreen: View {
    @Bindable var state: AppState
    let openTask: OpenTask
    @Binding var selectedTaskID: String?
    /// Set where the lists are one step back, on an iPhone on its side.
    var showLists: (() -> Void)?
    /// Keeps the button at the bottom off a divider below it.
    var bottomGap: CGFloat = 0
    @AppStorage("showsCompletedTasks") private var listsShowCompleted = true
    @State private var addsTask = false
    @State private var taskToDelete: TaskItem?
    /// The rows as just dropped, for one update. The list shows that order by
    /// itself and only leaves it when its data changes, so a refused drop
    /// would stay on screen.
    @State private var droppedRows: [TaskListTaskEntry]?
    @State private var tickPause = TickPause()

    var body: some View {
        let view = state.shownView
        let held = tickPause.rows(for: TickPause.Shown(state: state, showsCompleted: showsCompleted))
        let rows = held ?? TaskRows(state: state, showsCompleted: showsCompleted)
        List(selection: $selectedTaskID) {
            Section {
                ForEach(droppedRows ?? rows.active, id: \.task.id) { row($0) }
                    .onMove(perform: canDrag ? { move(rows.active, from: $0, to: $1, isHeld: held != nil) } : nil)
            } header: {
                header.textCase(nil)
            }
            if !rows.completed.isEmpty {
                Section("Completed · \(rows.completed.count)") {
                    ForEach(rows.completed, id: \.task.id) { row($0) }
                }
            }
        }
        // A middle column is plain by default.
        .listStyle(.insetGrouped)
        .onChange(of: droppedRows?.map(\.task.id)) { withAnimation { droppedRows = nil } }
        .overlay { if rows.isEmpty { emptyState } }
        .refreshable { await state.refreshShownList() }
        .searchable(text: $state.searchText, prompt: view == nil ? "Search this list" : "Search this view")
        .navigationTitle(state.paneTitle(state.primaryPane))
        .toolbar {
            if let showLists {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Lists", systemImage: "chevron.backward", action: showLists)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                if let view {
                    ViewMenu(state: state, view: view)
                } else {
                    ListMenu(state: state, showsCompleted: $listsShowCompleted)
                }
            }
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
                .disabled(state.listsForNewTask.isEmpty)
                .padding(.trailing, 20)
            }
            .padding(.bottom, bottomGap)
        }
        .holdsLayout(while: addsTask || taskToDelete != nil)
        .sheet(isPresented: $addsTask) { NewTaskSheet(state: state) }
        .deleteConfirmation(
            of: taskToDelete,
            isPresented: Binding { taskToDelete != nil } set: { if !$0 { taskToDelete = nil } }
        ) { [taskToDelete] in
            guard let taskToDelete else { return }
            openTask.save(in: state)
            await state.deleteTask(taskToDelete)
        }
    }

    private var showsCompleted: Bool { state.shownView?.showsCompleted ?? listsShowCompleted }

    private func toggle(_ task: TaskItem) {
        tickPause.toggle(task, in: state, showsCompleted: showsCompleted)
    }

    @ViewBuilder
    private var header: some View {
        if let summary = state.viewSummary {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary)
                if let note = state.viewResolution(in: state.primaryPane)?.note {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } else if let account = state.paneAccount(state.primaryPane) ?? state.accounts.first {
            Text(account.displayName)
        }
    }

    // MARK: - Rows

    private func row(_ entry: TaskListTaskEntry) -> some View {
        let task = entry.task
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            TaskCheckbox(task: task) { toggle(task) }
            TaskRowText(
                task: task,
                showsNotes: state.notesPreviewEnabled,
                formatsNotes: state.markdownNotesEnabled,
                isPending: state.isPending(taskID: task.id),
                listTag: entry.listTag,
                account: entry.account
            )
        }
        .padding(.leading, CGFloat(entry.indentLevel) * 28)
        .moveDisabled(task.isCompleted)
        .swipeActions(edge: .leading) {
            Button(task.isCompleted ? "Not Done" : "Done", systemImage: task.isCompleted ? "circle" : "checkmark") {
                toggle(task)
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
        // They work on one list's order, so not in a view.
        if canDrag, state.shownView == nil {
            ForEach(TaskMoveCommand.allCases.filter { applies($0, to: task) }, id: \.self) { command in
                Button(command.title) { Task { await state.moveTask(task, by: command) } }
            }
        }
        let destinations = task.parent == nil ? state.moveDestinationLists(for: task, in: state.primaryPane) : []
        if !destinations.isEmpty {
            Menu("Move to List", systemImage: "list.bullet") {
                ForEach(destinations) { list in
                    Button(list.title) {
                        openTask.save(in: state)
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

    private func move(_ rows: [TaskListTaskEntry], from source: IndexSet, to offset: Int, isHeld: Bool) {
        var dropped = rows
        dropped.move(fromOffsets: source, toOffset: offset)
        droppedRows = dropped
        // Held rows are not in their real places.
        guard !isHeld, let source = source.first,
              let destination = taskDropDestination(
                in: rows, from: source, to: offset,
                reversed: state.shownView == nil && state.isTaskSortReversed,
                listIDs: state.shownView == nil ? nil : state.primaryPane.viewListIDByTaskID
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
        case .noLists:
            ContentUnavailableView(
                "No Lists", systemImage: "square.stack", description: Text("Pick lists in “…” > Edit View.")
            )
        case .signInAgain(let account):
            ContentUnavailableView(
                "Sign In Again", systemImage: "person.crop.circle.badge.exclamationmark",
                description: Text("\(account) needs to sign in again. Open Settings.")
            )
        case .notLoaded:
            CantLoadView(title: state.shownView == nil ? "Can't Load This List" : "Can't Load This View") { await state.refreshShownList() }
        }
    }
}
