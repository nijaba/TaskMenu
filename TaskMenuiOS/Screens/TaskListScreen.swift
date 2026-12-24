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
    /// Whether the section with the completed tasks is open. As on the Mac it
    /// starts folded.
    @AppStorage("expandsCompletedTasks") private var expandsCompleted = false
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
        // A search shows every match.
        let active = state.isSearching ? rows.active : rows.active(folding: state.collapsedTaskIDs)
        let parentIDs = state.isSearching ? [] : rows.parentIDs
        let mixesAccounts = (rows.active + rows.completed).contains { $0.account != nil }
        List(selection: $selectedTaskID) {
            header
            ForEach(droppedRows ?? active, id: \.task.id) {
                row($0, isParent: parentIDs.contains($0.task.id), mixesAccounts: mixesAccounts)
            }
                .onMove(perform: canDrag ? { move(active, from: $0, to: $1, isHeld: held != nil) } : nil)
            if !rows.completed.isEmpty {
                completedHeader(count: rows.completed.count)
                if expandsCompleted || state.isSearching {
                    ForEach(rows.completed, id: \.task.id) {
                        row($0, isParent: false, mixesAccounts: mixesAccounts)
                    }
                }
            }
        }
        // One flat list without lines between the tasks, as on the Mac.
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 40)
        .contentMargins(.top, 0, for: .scrollContent)
        .onChange(of: droppedRows?.map(\.task.id)) { withAnimation { droppedRows = nil } }
        .overlay { if rows.isEmpty { emptyState } }
        .refreshable { await state.refreshShownList() }
        .searchable(text: $state.searchText, prompt: view == nil ? "Search this list" : "Search this view")
        .navigationTitle(state.paneTitle(state.primaryPane))
        .navigationBarTitleDisplayMode(.inline)
        .barSubtitle(subtitle)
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

    /// Under the title: a view's lists, or whose list this is where that is
    /// not clear.
    private var subtitle: String? {
        if let summary = state.viewSummary { return summary }
        guard state.hasMultipleAccounts else { return nil }
        return state.paneAccount(state.primaryPane)?.displayName
    }

    @ViewBuilder
    private var header: some View {
        // Bars have room for a second line only from iOS 26 on.
        let line = if #available(iOS 26, *) { String?.none } else { subtitle }
        let note = state.shownView == nil ? nil : state.viewResolution(in: state.primaryPane)?.note
        if line != nil || note != nil {
            VStack(alignment: .leading, spacing: 2) {
                if let line { Text(line) }
                if let note { Text(note) }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .listRowSeparator(.hidden)
            .selectionDisabled()
            .moveDisabled(true)
        }
    }

    private func completedHeader(count: Int) -> some View {
        let isOpen = expandsCompleted || state.isSearching
        return Button { withAnimation { expandsCompleted.toggle() } } label: {
            HStack(spacing: 4) {
                FoldChevron(isFolded: !isOpen)
                Text("Completed · \(count)").font(.subheadline)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(state.isSearching)
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
        .listRowInsets(TaskRowMetrics.insets)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear.overlay(alignment: .top) { Divider() })
        .selectionDisabled()
    }

    // MARK: - Rows

    private func row(_ entry: TaskListTaskEntry, isParent: Bool, mixesAccounts: Bool) -> some View {
        let task = entry.task
        return HStack(alignment: .firstTextBaseline, spacing: 9) {
            FoldButton(isFolded: isParent ? state.collapsedTaskIDs.contains(task.id) : nil, title: task.title) {
                withAnimation { state.toggleCollapsed(task.id) }
            }
            .padding(.trailing, -5)
            // Whose task this is, in a view that mixes accounts. Subtasks keep
            // the room, to stay indented under their parent.
            if mixesAccounts {
                Group {
                    if let account = entry.account { AccountIconImage(account: account) } else { Color.clear.frame(height: 1) }
                }
                .font(.footnote)
                .frame(width: 16)
                .padding(.trailing, -5)
            }
            TaskCheckbox(task: task, isSubtask: entry.indentLevel > 0) { toggle(task) }
            TaskRowText(
                task: task,
                showsNotes: state.notesPreviewEnabled,
                formatsNotes: state.markdownNotesEnabled,
                isPending: state.isPending(taskID: task.id),
                listTag: entry.listTag
            )
        }
        .padding(.leading, CGFloat(entry.indentLevel) * TaskRowMetrics.indent)
        .listRowInsets(TaskRowMetrics.insets)
        .listRowSeparator(.hidden)
        .moveDisabled(task.isCompleted)
        // Neither swipe does anything until its button is tapped.
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button(task.isCompleted ? "Not Done" : "Done", systemImage: task.isCompleted ? "circle" : "checkmark") {
                toggle(task)
            }
            .tint(.accentColor)
        }
        // No destructive role: that would take the row away before the question
        // is answered.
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
