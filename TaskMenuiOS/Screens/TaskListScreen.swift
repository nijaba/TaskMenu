import SwiftUI

/// The tasks of one list or saved view.
struct TaskListScreen: View {
    @Bindable var state: AppState
    let openTask: OpenTask
    let picks: TaskPicks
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
    @State private var tasksToDelete: [TaskItem] = []
    @State private var isSearchOpen = false
    @Environment(KeyCommands.self) private var keys: KeyCommands?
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
        let held = tickPause.rows(for: TickPause.Shown(state: state, showsCompleted: showsCompleted))
        let rows = held ?? TaskRows(state: state, showsCompleted: showsCompleted)
        // A search shows every match.
        let active = state.isSearching ? rows.active : rows.active(folding: state.collapsedTaskIDs)
        let shown = active.map(\.task) + (expandsCompleted || state.isSearching ? rows.completed.map(\.task) : [])
        list(rows, active: active, isHeld: held != nil)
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
        .searchable(text: $state.searchText, isPresented: $isSearchOpen, prompt: searchPrompt)
        .navigationTitle(picks.isSelecting ? selectionTitle(shown) : state.paneTitle(state.primaryPane))
        .navigationBarBackButtonHidden(picks.isSelecting)
        .navigationBarTitleDisplayMode(.inline)
        .barSubtitle(picks.isSelecting ? nil : subtitle)
        .onChange(of: selectedTaskID) { if selectedTaskID != nil { picks.clear() } }
        .onChange(of: keys?.pressCount) { performKeys(on: shown) }
        .toolbar { toolbar(shown) }
        .safeAreaInset(edge: .bottom) { bottomBar(shown) }
        .holdsLayout(while: addsTask || !tasksToDelete.isEmpty || composer != nil)
        .sheet(isPresented: $addsTask) { NewTaskSheet(state: state) }
        .deleteConfirmation(
            of: tasksToDelete,
            isPresented: asksToDelete
        ) { [tasksToDelete] in
            if picks.isSelecting { withAnimation { picks.clear() } }
            openTask.save(in: state)
            _ = await state.deleteTasks(tasksToDelete)
        }
    }

    private func list(_ rows: TaskRows, active: [TaskListTaskEntry], isHeld: Bool) -> some View {
        let parentIDs = state.isSearching ? [] : rows.parentIDs
        let mixesAccounts = (rows.active + rows.completed).contains { $0.account != nil }
        return ScrollViewReader { proxy in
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
                .onMove(perform: canDrag && composer == nil && !picks.isSelecting
                    ? { move(active, from: $0, to: $1, isHeld: isHeld) }
                    : nil)
                if !rows.completed.isEmpty {
                    completedHeader(count: rows.completed.count)
                    if expandsCompleted || state.isSearching {
                        ForEach(rows.completed, id: \.task.id) {
                            row($0, isParent: false, mixesAccounts: mixesAccounts)
                        }
                    }
                }
            }
            .onChange(of: picks.cursor) { if let cursor = picks.cursor { withAnimation { proxy.scrollTo(cursor) } } }
        }
    }

    @ToolbarContentBuilder
    private func toolbar(_ shown: [TaskItem]) -> some ToolbarContent {
        if picks.isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                let all = Set(shown.map(\.id))
                let hasAll = !all.isEmpty && all.isSubset(of: picks.ids)
                Button(hasAll ? "Deselect All" : "Select All") { picks.startSelecting(hasAll ? [] : all) }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { withAnimation { picks.clear() } }
            }
        } else if let showLists {
            ToolbarItem(placement: .topBarLeading) {
                Button("Lists", systemImage: "chevron.backward", action: showLists)
            }
        }
        if !picks.isSelecting {
            ToolbarItem(placement: .primaryAction) {
                if let view = state.shownView {
                    ViewMenu(state: state, view: view, select: select)
                } else {
                    ListMenu(state: state, showsCompleted: $listsShowCompleted, select: select)
                }
            }
        }
    }

    /// The status and "+", or the actions on the selected tasks.
    @ViewBuilder
    private func bottomBar(_ shown: [TaskItem]) -> some View {
        if picks.isSelecting {
            let tasks = picks.targets(in: shown, openTask: nil)
            SelectionBar(tasks: tasks, destinations: destinations(for: tasks)) { done in
                withAnimation { picks.clear() }
                Task { _ = await state.setTasksCompleted(done, tasks) }
            } move: { list in
                move(tasks, to: list)
            } delete: {
                tasksToDelete = tasks
            }
            .padding(.bottom, bottomGap)
        } else {
            HStack(spacing: 0) {
                StatusFooter(state: state)
                    .frame(maxWidth: .infinity)
                Button { addsTask = true } label: {
                    Image(systemName: "plus").font(.title2.weight(.semibold)).frame(width: 32, height: 32)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .accessibilityLabel("New Task")
                .disabled(state.listsForNewTask.isEmpty)
                .padding(.trailing, 20)
            }
            .padding(.bottom, bottomGap)
        }
    }

    private var searchPrompt: String { state.shownView == nil ? "Search this list" : "Search this view" }

    private var asksToDelete: Binding<Bool> {
        Binding { !tasksToDelete.isEmpty } set: { if !$0 { tasksToDelete = [] } }
    }

    // MARK: - Selecting

    private func selectionTitle(_ rows: [TaskItem]) -> String {
        let count = picks.targets(in: rows, openTask: nil).count
        return count == 0 ? "Select Tasks" : "\(count) selected"
    }

    private func select() {
        closeComposer()
        withAnimation { picks.startSelecting() }
    }

    /// Subtasks only move with their parent.
    private func destinations(for tasks: [TaskItem]) -> [TaskList] {
        guard tasks.contains(where: { $0.parent == nil }) else { return [] }
        return state.bulkMoveDestinations(for: tasks, in: state.primaryPane)
    }

    private func move(_ tasks: [TaskItem], to list: TaskList) {
        withAnimation { picks.clear() }
        openTask.save(in: state)
        Task { _ = await state.moveTasks(tasks, toList: list.id) }
    }

    // MARK: - Keyboard

    private func performKeys(on rows: [TaskItem]) {
        guard let keys else { return }
        for command in keys.take(where: { $0 != .settings }) { perform(command, on: rows) }
    }

    private func perform(_ command: KeyCommand, on rows: [TaskItem]) {
        let tasks = picks.targets(in: rows, openTask: selectedTaskID)
        switch command {
        case .settings: break
        case .newTask: if !state.listsForNewTask.isEmpty { addsTask = true }
        case .search: isSearchOpen = true
        case .refresh: Task { await state.refreshShownList() }
        case .previousTask: picks.moveCursor(by: -1, in: rows.map(\.id), openTask: selectedTaskID)
        case .nextTask: picks.moveCursor(by: 1, in: rows.map(\.id), openTask: selectedTaskID)
        case .open: if tasks.count == 1 { selectedTaskID = tasks[0].id }
        case .toggleDone:
            if picks.isSelecting {
                let done = marksDone(tasks)
                Task { _ = await state.setTasksCompleted(done, tasks) }
            } else {
                tasks.forEach(toggle)
            }
        case .delete: tasksToDelete = tasks
        case .selectAll:
            closeComposer()
            withAnimation { picks.startSelecting(Set(rows.map(\.id))) }
        case .endSelection: withAnimation { picks.clear() }
        default:
            // As in the menu: on one list's own order.
            guard let move = command.move, tasks.count == 1, canDrag, state.shownView == nil, applies(move, to: tasks[0])
            else { return }
            Task { await state.moveTask(tasks[0], by: move) }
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
            if picks.isSelecting {
                SelectionMark(isSelected: picks.isPicked(task.id), isSubtask: entry.indentLevel > 0)
            } else {
                TaskCheckbox(task: task, isSubtask: entry.indentLevel > 0) { toggle(task) }
            }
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
        // Takes every tap on the row, also on links and arrows.
        .overlay {
            if picks.isSelecting {
                Color.clear.contentShape(.rect)
                    .onTapGesture { picks.toggle(task.id) }
                    .accessibilityElement()
                    .accessibilityLabel(task.title)
                    .accessibilityAddTraits(picks.isPicked(task.id) ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction(.default) { picks.toggle(task.id) }
            }
        }
        .selectionDisabled(picks.isSelecting)
        .listRowBackground(picks.isPicked(task.id) ? Color.accentColor.opacity(0.16) : nil)
        .listRowInsets(TaskRowMetrics.insets)
        .listRowSeparator(.hidden)
        .moveDisabled(task.isCompleted)
        // Neither swipe does anything until its button is tapped.
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if !picks.isSelecting {
                Button(task.isCompleted ? "Not Done" : "Done", systemImage: task.isCompleted ? "circle" : "checkmark") {
                    toggle(task)
                }
                .tint(.accentColor)
            }
        }
        // No destructive role: that would take the row away before the question
        // is answered.
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !picks.isSelecting {
                Button("Delete", systemImage: "trash") { tasksToDelete = [task] }.tint(.red)
            }
        }
        .contextMenu { if !picks.isSelecting { menu(for: entry) } }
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
        Button("Delete…", systemImage: "trash", role: .destructive) { tasksToDelete = [task] }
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
