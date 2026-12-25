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
    /// The open field for new subtasks.
    @State private var composer: SubtaskComposer?
    @State private var composerFrame = CGRect.zero
    /// Of a `TaskCheckbox`.
    @ScaledMetric(relativeTo: .body) private var checkboxWidth: CGFloat = 28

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
            ForEach(TaskListRow.rows(droppedRows ?? active, addingUnder: composer?.parentID(in: state))) {
                switch $0 {
                case .task(let entry):
                    row(entry, isParent: parentIDs.contains(entry.task.id), mixesAccounts: mixesAccounts)
                case .newSubtask:
                    if let composer { subtaskField(composer, mixesAccounts: mixesAccounts) }
                }
            }
                // With the field among them the rows are not in their places.
                .onMove(perform: canDrag && composer == nil ? { move(active, from: $0, to: $1, isHeld: held != nil) } : nil)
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
        .simultaneousGesture(
            SpatialTapGesture(coordinateSpace: .global).onEnded { tap in
                if !composerFrame.contains(tap.location) { closeComposer() }
            },
            including: composer == nil ? .subviews : .all
        )
        .onChange(of: state.primaryPane.selectedListId) { closeComposer() }
        .onChange(of: state.primaryPane.selectedViewID) { closeComposer() }
        .onChange(of: state.searchText) { closeComposer() }
        .onDisappear { closeComposer() }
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
        .holdsLayout(while: addsTask || taskToDelete != nil || composer != nil)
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
        // In a stack: beside the lists of an iPad a lone one stands upright.
        .listRowBackground(VStack(spacing: 0) {
            Divider()
            Spacer(minLength: 0)
        })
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
                linksTitle: true,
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
        .contextMenu { menu(for: entry) }
    }

    // MARK: - New subtasks

    private func subtaskField(_ composer: SubtaskComposer, mixesAccounts: Bool) -> some View {
        @Bindable var composer = composer
        return HStack(spacing: 9) {
            FoldButton(isFolded: nil, title: "") {}
                .padding(.trailing, -5)
            if mixesAccounts {
                Color.clear.frame(width: 16, height: 1).padding(.trailing, -5)
            }
            Image(systemName: "plus").foregroundStyle(.tint).frame(width: checkboxWidth).accessibilityHidden(true)
            SubtaskField(title: $composer.title) {
                withAnimation { composer.add(in: state) }
            } close: {
                closeComposer()
            }
        }
        .padding(.leading, TaskRowMetrics.indent)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { composerFrame = $0 }
        .listRowInsets(TaskRowMetrics.insets)
        .listRowSeparator(.hidden)
        .selectionDisabled()
    }

    private func openComposer(under entry: TaskListTaskEntry) {
        closeComposer()
        guard let opened = SubtaskComposer(under: entry, in: state) else { return }
        withAnimation {
            // Its subtasks, the new one too, would stay out of sight.
            if state.collapsedTaskIDs.contains(entry.task.id) { state.toggleCollapsed(entry.task.id) }
            composer = opened
        }
    }

    /// What was typed is added, not lost.
    private func closeComposer() {
        guard let composer else { return }
        composer.add(in: state)
        withAnimation { self.composer = nil }
    }

    @ViewBuilder
    private func menu(for entry: TaskListTaskEntry) -> some View {
        let task = entry.task
        // A search could hide the new subtask at once.
        if SubtaskComposer.canAdd(under: entry), !state.isSearching {
            Button("Add Subtask", systemImage: "plus") { openComposer(under: entry) }
        }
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
