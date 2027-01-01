import SwiftUI

/// The tasks of one list or view, which are typed right in the list.
struct TaskListScreen: View {
    let state: AppState
    @Bindable var pane: TaskListPane
    let openTask: OpenTask
    let picks: TaskPicks
    /// The task whose details are open.
    @Binding var selectedTaskID: String?
    /// Set to start typing a new task as soon as the list is there.
    @Binding var wantsNewTask: Bool
    /// Of two lists, the one used last gets the keys.
    var takesKeys = true
    /// Set where a second list has room.
    var showsTwoLists: Binding<Bool>?
    /// Set with two lists on screen: the title then picks what this one shows.
    var choose: ((Selection) -> Void)?
    @AppStorage("showsCompletedTasks") private var listsShowCompleted = true
    /// Whether the completed tasks show at the end.
    @AppStorage("expandsCompletedTasks") private var expandsCompleted = false
    @State private var tasksToDelete: [TaskItem] = []
    @State private var isSearchOpen = false
    /// Set to open search once its field is back in the bar.
    @State private var wantsSearch = false
    @State private var barShrink = BarShrink()
    @Environment(KeyCommands.self) private var keys: KeyCommands?
    @Environment(\.scenePhase) private var scenePhase
    /// The rows as just dropped, for one update. The list shows that order by
    /// itself and only leaves it when its data changes, so a refused drop
    /// would stay on screen.
    @State private var droppedRows: [TaskListTaskEntry]?
    @State private var tickPause = TickPause()
    /// The row being typed in.
    @State private var edit: InlineEdit?
    @State private var frames = RowFrames()
    /// Of the open task, which can be open before its row is in place.
    @State private var openRowFrame: CGRect?
    /// Where this screen is in the window: the details point at a row from there.
    @State private var origin = CGPoint.zero
    @Environment(\.windowWidth) private var windowWidth
    /// Whether the title in the list is scrolled away, so the bar shows it.
    @State private var isTitleHidden = false
    @FocusState private var isInNotes: Bool
    /// Of a `TaskCheckbox`.
    @ScaledMetric(relativeTo: .body) private var checkboxWidth: CGFloat = 28

    nonisolated private static let space = "task-list"

    var body: some View {
        let held = tickPause.rows(for: TickPause.Shown(state: state, pane: pane, showsCompleted: showsCompleted))
        let rows = held ?? TaskRows(state: state, pane: pane, showsCompleted: showsCompleted)
        // A search shows every match.
        let active = pane.isSearching ? rows.active : rows.active(folding: pane.collapsedTaskIDs)
        let shown = active.map(\.task) + (expandsCompleted || pane.isSearching ? rows.completed.map(\.task) : [])
        let list = laidOut(list(rows, active: active, isHeld: held != nil))
        withSheets(withBars(followingChanges(list, isEmpty: rows.isEmpty), shown: shown))
    }

    // `body` in parts: in one piece it takes the compiler too long.

    private func laidOut(_ content: some View) -> some View {
        content
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 40)
        .contentMargins(.top, 0, for: .scrollContent)
        .coordinateSpace(.named(Self.space))
        // The keyboard stays until the typing ends.
        .scrollDismissesKeyboard(edit == nil ? .automatic : .never)
        .onChange(of: droppedRows?.map(\.task.id)) { withAnimation { droppedRows = nil } }
        .simultaneousGesture(
            SpatialTapGesture(coordinateSpace: .global).onEnded { tap in
                if let id = editedRowID, frames.byRow[id]?.contains(tap.location) != true { endEditing() }
            },
            including: edit == nil ? .subviews : .all
        )
    }

    private func followingChanges(_ content: some View, isEmpty: Bool) -> some View {
        content
        .onChange(of: pane.searchText) { if pane.isSearching, edit?.isNew != true { endEditing() } }
        .onChange(of: state.selection(in: pane)) { _, selection in if edit?.shownIn != selection { endEditing() } }
        .onChange(of: scenePhase) { _, phase in if phase == .background { endEditing() } }
        .onChange(of: pane.tasks) { followEditedTask() }
        .onChange(of: wantsNewTask, initial: true) {
            guard wantsNewTask else { return }
            wantsNewTask = false
            startNewTask()
        }
        .onDisappear { endEditing() }
        .overlay { if isEmpty, edit == nil { emptyState } }
    }

    private func withBars(_ content: some View, shown: [TaskItem]) -> some View {
        content
        .shrinksBar($barShrink)
        .onChange(of: state.selection(in: pane)) { barShrink = BarShrink() }
        .refreshable { await state.refreshShownList(in: pane) }
        .searchable(text: $pane.searchText, isPresented: $isSearchOpen, prompt: searchPrompt)
        .navigationTitle(picks.isSelecting ? selectionTitle(shown) : barTitle)
        .navigationBarBackButtonHidden(picks.isSelecting)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(TitleMenu(state: state, pane: pane, choose: choose))
        .onChange(of: selectedTaskID) { if selectedTaskID != nil { picks.clear() } }
        .onChange(of: openTaskID) { _, id in openRowFrame = id.flatMap { frames.byRow[$0] } }
        .onChange(of: keys?.pressCount) { performKeys(on: shown) }
        .onChange(of: picks.wantsCursor) { picks.placeCursor(in: shown.map(\.id)) }
        .toolbar { toolbar(shown) }
        .toolbar { searchRow }
        .toolbar(isBarSmall ? .hidden : .automatic, for: BarStyle.placement)
        .onChange(of: isBarSmall) {
            guard wantsSearch, !isBarSmall else { return }
            wantsSearch = false
            Task { isSearchOpen = true }
        }
        .safeAreaInset(edge: .top) { if isBarSmall, !BarStyle.isPhone { smallTitle } }
        .safeAreaInset(edge: .bottom) { bottomBar(shown) }
        .holdsLayout(while: !tasksToDelete.isEmpty || edit != nil || selectedTaskID != nil)
    }

    private func withSheets(_ content: some View) -> some View {
        let details = detailsPlace
        return content
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin = $0 }
        .popover(
            item: openedTask,
            attachmentAnchor: .rect(.rect(details.anchor)),
            // The side of the details that has the arrow, on iOS: leading opens
            // them to the right of the anchor.
            arrowEdge: details.opensRight ? .leading : .trailing
        ) { opened in
            TaskDetails(state: state, pane: pane, openTask: openTask, taskID: opened.id) { selectedTaskID = nil }
                .frame(minWidth: 320, idealWidth: Self.detailsWidth, minHeight: 320, idealHeight: 680)
                .presentationCompactAdaptation(.sheet)
        }
        .deleteConfirmation(
            of: tasksToDelete,
            haveSubtasks: tasksToDelete.contains { task in
                state.listID(ofTaskID: task.id, in: pane).map { !state.subtasks(of: task.id, inList: $0).isEmpty } ?? false
            },
            isPresented: asksToDelete
        ) { [tasksToDelete] in
            if picks.isSelecting { withAnimation { picks.clear() } }
            openTask.save(in: state)
            _ = await state.deleteTasks(tasksToDelete, in: pane)
        }
    }

    private func list(_ rows: TaskRows, active: [TaskListTaskEntry], isHeld: Bool) -> some View {
        let parentIDs = pane.isSearching ? [] : rows.parentIDs
        let mixesAccounts = (rows.active + rows.completed).contains { $0.account != nil }
        let sections = TaskSection.make(
            droppedRows ?? active, in: state.viewWithHeadings(in: pane),
            listID: { state.listID(ofTaskID: $0, in: pane) },
            rowID: { state.firstID(ofTask: $0) },
            newRow: edit.flatMap { $0.isNew ? TaskSection.NewRow(listID: $0.listID, parentID: $0.parentID) : nil }
        )
        return ScrollViewReader { proxy in
            List {
                header
                ForEach(sections) { section in
                    if let heading = section.heading { headingRow(heading, isFirst: section.start == 0) }
                    ForEach(section.rows) {
                        switch $0 {
                        case .task(let entry, let id):
                            row(
                                entry, id: id, heading: section.heading,
                                isParent: parentIDs.contains(entry.task.id), mixesAccounts: mixesAccounts
                            )
                        case .newTask:
                            if let edit { newTaskRow(edit, mixesAccounts: mixesAccounts) }
                        }
                    }
                    // While typing the rows are not in their places.
                    .onMove(perform: canDrag && edit == nil && !picks.isSelecting
                        ? { source, offset in
                            move(
                                active, from: IndexSet(source.map { $0 + section.start }),
                                to: offset + section.start, isHeld: isHeld
                            )
                        }
                        : nil)
                }
                if !rows.completed.isEmpty {
                    completedHeader(count: rows.completed.count)
                    if expandsCompleted || pane.isSearching {
                        ForEach(rows.completed, id: \.task.id) {
                            row($0, id: $0.task.id, heading: nil, isParent: false, mixesAccounts: mixesAccounts)
                        }
                    }
                }
            }
            .onChange(of: picks.cursor) {
                if let cursor = picks.cursor { withAnimation { proxy.scrollTo(state.firstID(ofTask: cursor)) } }
            }
            // Its place can be far down the list, or change with its parent,
            // and every task added moves it down, under the keyboard at last.
            .onChange(of: edit.map { "\($0.isNew) \($0.parentID ?? "") \($0.listID) \($0.addedCount)" }) {
                if edit?.isNew == true { withAnimation { proxy.scrollTo(TaskListRow.newTaskID, anchor: .center) } }
            }
            .onChange(of: selectedTaskID, initial: true) {
                // Opened by a link: the details point at its row.
                if let id = selectedTaskID.map(state.firstID(ofTask:)), frames.byRow[id] == nil { proxy.scrollTo(id) }
            }
        }
    }

    // MARK: - Bars

    @ToolbarContentBuilder
    private func toolbar(_ shown: [TaskItem]) -> some ToolbarContent {
        if !picks.isSelecting, !barTitle.isEmpty, let account = state.titleAccount(in: pane) {
            // The bar's own title takes no image, so this takes its place. The
            // system still adds the arrow and the menu of `TitleMenu`.
            ToolbarItem(placement: .principal) {
                BarTitle(title: barTitle, account: account, opensMenu: choose != nil)
            }
        }
        if picks.isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                let all = Set(shown.map(\.id))
                let hasAll = !all.isEmpty && all.isSubset(of: picks.ids)
                Button(hasAll ? "Deselect All" : "Select All") { picks.startSelecting(hasAll ? [] : all) }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { withAnimation { picks.clear() } }
            }
        } else if edit != nil {
            ToolbarItem(placement: .confirmationAction) {
                // Not a checkmark: that would look like marking the task done.
                Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") { endEditing() }
            }
        } else {
            ToolbarItem(placement: .primaryAction) {
                if let view = state.savedView(in: pane) {
                    ViewMenu(state: state, pane: pane, view: view, showsTwoLists: showsTwoLists, select: select)
                } else {
                    ListMenu(state: state, pane: pane, showsCompleted: $listsShowCompleted, showsTwoLists: showsTwoLists, select: select)
                }
            }
            if !BarStyle.isPhone, canAddTasks {
                ToolbarItem(placement: .primaryAction) { newTaskButton }
            }
        }
    }

    /// Search and New Task in one row at the bottom, on iPhone.
    @ToolbarContentBuilder
    private var searchRow: some ToolbarContent {
        if #available(iOS 26, *), BarStyle.floats {
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            if canAddTasks, !picks.isSelecting, edit == nil {
                ToolbarSpacer(.fixed, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) { newTaskButton }
            }
        }
    }

    private var newTaskButton: some View {
        Button("New Task", systemImage: "plus", action: startNewTask)
            .tint(.accentColor)
            .disabled(state.listsForNewTask(in: pane).isEmpty)
    }

    private var canAddTasks: Bool { show != .completed }

    /// A search keeps its field in sight, also once the keyboard is gone.
    private var isBarSmall: Bool {
        barShrink.isSmall && edit == nil && !picks.isSelecting && !isSearchOpen && !pane.isSearching
    }

    /// A hidden field can't take the keyboard.
    private func openSearch() {
        guard isBarSmall else { return isSearchOpen = true }
        wantsSearch = true
        barShrink = BarShrink()
    }

    /// What is left of the top bar on iPad, as the address in Safari. A tap
    /// brings the bar back.
    private var smallTitle: some View {
        Button { barShrink = BarShrink() } label: {
            HStack(spacing: 4) {
                if let account = state.titleAccount(in: pane) { AccountIconImage(account: account) }
                Text(state.paneTitle(pane)).lineLimit(1)
            }
            .font(.footnote)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .frosted()
            .padding(.bottom, 4)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .accessibilityHint("Shows the buttons and search")
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .transition(.opacity)
    }

    /// The buttons for the row being typed in, the actions on the selected
    /// tasks, or what is left of the search row while scrolling.
    @ViewBuilder
    private func bottomBar(_ shown: [TaskItem]) -> some View {
        if picks.isSelecting {
            let tasks = picks.targets(in: shown, openTask: nil)
            SelectionBar(tasks: tasks, destinations: destinations(for: tasks)) { done in
                withAnimation { picks.clear() }
                Task { _ = await state.setTasksCompleted(done, tasks, in: pane) }
            } move: { list in
                move(tasks, to: list)
            } delete: {
                tasksToDelete = tasks
            }
        } else if let edit {
            editBar(edit)
        } else if isBarSmall, BarStyle.floats {
            SmallBar {
                if canAddTasks {
                    SmallBarButton(title: "New Task", symbol: "plus", action: startNewTask)
                        .disabled(state.listsForNewTask(in: pane).isEmpty)
                }
                SmallBarButton(title: "Search", symbol: "magnifyingglass") {
                    openSearch()
                }
            }
        } else if BarStyle.isPhone, !BarStyle.floats, canAddTasks {
            HStack {
                NewTaskButton(action: startNewTask).disabled(state.listsForNewTask(in: pane).isEmpty)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }

    private var fixedView: FixedView? { state.fixedView(in: pane) }
    /// Which tasks the view shows; nil in a list.
    private var show: SavedViewFilter? { state.savedView(in: pane)?.show }

    private var barTitle: String {
        // With two lists the title is also the menu of lists.
        choose != nil || isTitleHidden ? state.paneTitle(pane) : ""
    }

    private var searchPrompt: String { state.savedView(in: pane) == nil ? "Search this list" : "Search this view" }

    private var asksToDelete: Binding<Bool> {
        Binding { !tasksToDelete.isEmpty } set: { if !$0 { tasksToDelete = [] } }
    }

    // MARK: - Details

    /// By the first ID a task had, so that the details stay open when Google
    /// gives it its real one.
    private struct OpenedTask: Identifiable {
        let id: String
    }

    private var openTaskID: String? { selectedTaskID.map(state.firstID(ofTask:)) }

    private var openedTask: Binding<OpenedTask?> {
        Binding {
            openTaskID.map(OpenedTask.init)
        } set: {
            if $0 == nil { selectedTaskID = nil }
        }
    }

    /// Beside the start of the open task's row, so that its title stays in
    /// sight; to the left of the row where there is no room for that, as in the
    /// right one of two lists.
    private var detailsPlace: (anchor: CGRect, opensRight: Bool) {
        // `frames` is not observed: `openRowFrame` has the details follow their
        // row, and stay where it was when it goes, as a ticked one does.
        let lastFrame = openRowFrame
        guard var row = openTaskID.flatMap({ frames.byRow[$0] ?? lastFrame }) else {
            return (CGRect(x: 0, y: 0, width: 200, height: 60), true)
        }
        let room = windowWidth - row.minX - Self.detailsWidth - 40
        let opensRight = room >= 160
        if opensRight { row.size.width = min(row.width, room) }
        return (row.offsetBy(dx: -origin.x, dy: -origin.y), opensRight)
    }

    private static let detailsWidth: CGFloat = 400

    private func openDetails(of task: TaskItem) {
        endEditing()
        selectedTaskID = task.id
    }

    // MARK: - Typing

    private var editedRowID: String? {
        guard let edit else { return nil }
        return edit.isNew ? TaskListRow.newTaskID : state.firstID(ofTask: edit.editor.original.id)
    }

    private func startEditing(_ task: TaskItem) {
        guard edit?.edits(task.id, in: state) != true else { return }
        endEditing()
        picks.clear()
        guard let listID = state.listID(ofTaskID: task.id, in: pane) else { return }
        edit = InlineEdit(task: task, listID: listID, shownIn: state.selection(in: pane))
    }

    private func startNewTask() { startNewTask(under: nil) }

    private func startNewTask(under parent: TaskItem?) {
        endEditing()
        picks.clear()
        // A search could hide the new task at once.
        let filter = state.savedView(in: pane)?.searchText ?? ""
        if pane.searchText != filter { pane.searchText = filter }
        isSearchOpen = false
        guard let new = state.newInlineEdit(in: pane, parentID: parent?.id) else { return }
        withAnimation {
            // Its subtasks, the new one too, would stay out of sight.
            if let parent { pane.expandTask(parent.id) }
            edit = new
        }
    }

    /// What was typed is saved, not lost.
    private func endEditing() {
        guard let edit else { return }
        self.edit = nil
        withAnimation { _ = edit.save(in: state, isLast: state.addsAtEnd(in: pane)) }
    }

    /// Return in a new row adds the task and leaves an empty row for the next.
    private func submit(_ edit: InlineEdit) -> Bool {
        withAnimation { edit.save(in: state, isLast: state.addsAtEnd(in: pane)) }
    }

    /// A refresh changed the task being typed in, or it is gone.
    private func followEditedTask() {
        guard let edit, !edit.isNew else { return }
        if let task = state.locateTask(edit.editor.original.id, lastListID: edit.listID).task {
            edit.editor.follow(task)
        } else {
            self.edit = nil
        }
    }

    private func editBar(_ edit: InlineEdit) -> some View {
        let listID = state.syncedListIDs[edit.listID] ?? edit.listID
        let task = edit.isNew ? nil : state.currentTask(edit.editor.original.id, inList: listID)
        let lists = edit.isNew
            ? (edit.parentID == nil ? state.listsForNewTask(in: pane) : [])
            : task.map { $0.parent == nil ? state.moveDestinationLists(for: $0, in: pane) : [] } ?? []
        return EditBar(
            editor: edit.editor,
            showsNotes: edit.showsNotes,
            toggleNotes: {
                edit.showsNotes.toggle()
                isInNotes = edit.showsNotes
            },
            indentation: indentation(of: edit, task: task),
            listTitle: state.taskLists.first { $0.id == listID }?.title,
            lists: ListSections.make(taskLists: lists, accounts: state.accounts).filter { !$0.lists.isEmpty }
        ) { list in
            if let task {
                endEditing()
                move([task], to: list)
            } else {
                withAnimation { edit.setList(list.id) }
            }
        }
    }

    private func indentation(of edit: InlineEdit, task: TaskItem?) -> EditBar.Indentation? {
        if edit.isNew {
            if edit.parentID != nil {
                return EditBar.Indentation(isOut: true) { withAnimation { edit.setParent(nil) } }
            }
            guard let parentID = state.parentForNewLastRow(in: pane) else { return nil }
            return EditBar.Indentation(isOut: false) {
                pane.expandTask(parentID)
                withAnimation { edit.setParent(parentID) }
            }
        }
        guard let task, let command = indentCommand(for: task) else { return nil }
        return EditBar.Indentation(isOut: command == .moveOutOfParent) { move(task, by: command) }
    }

    // MARK: - Selecting

    private func selectionTitle(_ rows: [TaskItem]) -> String {
        let count = picks.targets(in: rows, openTask: nil).count
        return count == 0 ? "Select Tasks" : "\(count) selected"
    }

    private func select() {
        endEditing()
        withAnimation { picks.startSelecting() }
    }

    /// Subtasks only move with their parent.
    private func destinations(for tasks: [TaskItem]) -> [TaskList] {
        guard tasks.contains(where: { $0.parent == nil }) else { return [] }
        return state.bulkMoveDestinations(for: tasks, in: pane)
    }

    private func move(_ tasks: [TaskItem], to list: TaskList) {
        withAnimation { picks.clear() }
        openTask.save(in: state)
        Task { _ = await state.moveTasks(tasks, toList: list.id, from: pane) }
    }

    // MARK: - Keyboard

    private func performKeys(on rows: [TaskItem]) {
        guard takesKeys, let keys else { return }
        for command in keys.take(where: { !$0.isForMainScreen }) { perform(command, on: rows) }
    }

    private func perform(_ command: KeyCommand, on rows: [TaskItem]) {
        let tasks = picks.targets(in: rows, openTask: selectedTaskID)
        switch command {
        case .settings: break
        case .newTask: startNewTask()
        case .search: openSearch()
        case .refresh: Task { await state.refreshShownList(in: pane) }
        case .previousTask: picks.moveCursor(by: -1, in: rows.map(\.id), openTask: selectedTaskID)
        case .nextTask: picks.moveCursor(by: 1, in: rows.map(\.id), openTask: selectedTaskID)
        case .open: if tasks.count == 1 { selectedTaskID = tasks[0].id }
        case .toggleDone:
            if picks.isSelecting {
                let done = marksDone(tasks)
                Task { _ = await state.setTasksCompleted(done, tasks, in: pane) }
            } else {
                tasks.forEach(toggle)
            }
        case .delete: tasksToDelete = tasks
        case .selectAll:
            endEditing()
            withAnimation { picks.startSelecting(Set(rows.map(\.id))) }
        case .endSelection: withAnimation { picks.clear() }
        default:
            // As in the menu: on one list's own order.
            guard let move = command.move, tasks.count == 1, canDrag, state.savedView(in: pane) == nil, applies(move, to: tasks[0])
            else { return }
            self.move(tasks[0], by: move)
        }
    }

    private var showsCompleted: Bool { state.savedView(in: pane)?.showsCompleted ?? listsShowCompleted }

    /// In the row being typed in, this also saves the text and ends the typing.
    private func toggle(_ task: TaskItem) {
        var saved: TaskItem?
        if let edit, edit.edits(task.id, in: state) {
            self.edit = nil
            saved = edit.editor.save(in: state)
        }
        tickPause.toggle(task, in: state, pane: pane, showsCompleted: showsCompleted, saved: saved)
    }

    /// The title and, under it, whose list this is, in the list itself, so it
    /// can be large and in the view's color.
    @ViewBuilder
    private var header: some View {
        let note = state.savedView(in: pane) == nil ? nil : state.viewResolution(in: pane)?.note
        VStack(alignment: .leading, spacing: 2) {
            if choose == nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let account = state.titleAccount(in: pane) { AccountIconImage(account: account).font(.title2) }
                    Text(state.paneTitle(pane))
                        .font(.largeTitle.bold())
                        .foregroundStyle(fixedView?.color ?? .primary)
                        .accessibilityAddTraits(.isHeader)
                }
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .named(Self.space)).maxY < 0 } action: {
                        isTitleHidden = $0
                    }
                    // The list lets go of the row once it is out of sight, and
                    // of all rows when another screen covers it.
                    .onAppear { isTitleHidden = false }
                    .onDisappear { isTitleHidden = true }
            }
            if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
            StatusBanner(state: state).padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 6, trailing: 16))
        .listRowSeparator(.hidden)
        .moveDisabled(true)
    }

    /// A saved view's lists, or the list's account where there are several.
    private var subtitle: String? {
        if let summary = state.viewSummary(in: pane) { return summary }
        guard fixedView == nil, state.hasMultipleAccounts else { return nil }
        return state.paneAccount(pane)?.displayName
    }

    private func headingRow(_ heading: FixedViewHeading, isFirst: Bool) -> some View {
        let list: TaskList? = if case .list(let id) = heading { state.taskLists.first { $0.id == id } } else { nil }
        let title: String = if case .list = heading {
            list.map { list in
                SavedViewPresentation.rowTag(
                    for: list, among: state.ordinaryLists,
                    accountName: list.accountID.flatMap(state.accountDisplayName(forAccountID:))
                )
            } ?? ""
        } else {
            heading.title() ?? ""
        }
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let account = list.flatMap(state.accountNamed(with:)) { AccountIconImage(account: account) }
            Text(title).accessibilityAddTraits(.isHeader)
        }
        .font(.title3.bold())
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowInsets(EdgeInsets(top: isFirst ? 6 : 20, leading: 16, bottom: 4, trailing: 16))
        .listRowSeparator(.hidden)
        .moveDisabled(true)
    }

    private func completedHeader(count: Int) -> some View {
        let isOpen = expandsCompleted || pane.isSearching
        return HStack {
            Text("\(count) completed").foregroundStyle(.secondary)
            Spacer()
            if !pane.isSearching {
                Button(isOpen ? "Hide" : "Show") { withAnimation { expandsCompleted.toggle() } }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(isOpen ? "Hide completed tasks" : "Show completed tasks")
            }
        }
        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
        .listRowSeparator(.hidden)
        .moveDisabled(true)
    }

    // MARK: - Rows

    private func row(
        _ entry: TaskListTaskEntry, id: String, heading: FixedViewHeading?, isParent: Bool, mixesAccounts: Bool
    ) -> some View {
        let task = entry.task
        let edited = edit?.edits(task.id, in: state) == true ? edit : nil
        return rowLayout(id: id, indentLevel: entry.indentLevel, account: entry.account, mixesAccounts: mixesAccounts) {
            if picks.isSelecting {
                SelectionMark(isSelected: picks.isPicked(task.id), isSubtask: entry.indentLevel > 0)
            } else {
                TaskCheckbox(task: task, isSubtask: entry.indentLevel > 0) { toggle(task) }
            }
        } text: {
            if let edited {
                editedText(edited, task: task, entry: entry)
            } else {
                TaskRowText(
                    task: task,
                    showsNotes: state.notesPreviewEnabled,
                    formatsNotes: state.markdownNotesEnabled,
                    linksTitle: true,
                    showsDate: showsDate(under: heading),
                    isPending: isWaiting(task),
                    listTag: heading.isList ? nil : entry.listTag,
                    tagAccount: state.tagAccount(for: task, in: pane)
                )
                .contentShape(.rect)
                .onTapGesture { startEditing(task) }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Edits the title")
                .accessibilityAction(.default) { startEditing(task) }
                .accessibilityAction(named: "Details") { openDetails(of: task) }
            }
        } end: {
            if edited != nil {
                infoButton { openDetails(of: task) }
            } else if isParent {
                FoldButton(isFolded: pane.collapsedTaskIDs.contains(task.id), title: task.title) {
                    withAnimation { pane.toggleCollapsed(task.id) }
                }
            }
            // The iPad has the room to show the way in on every row.
            if edited == nil, !BarStyle.isPhone {
                if picks.isSelecting {
                    // Keeps its room, so that no title wraps anew. No button,
                    // which VoiceOver would still find.
                    Image(systemName: "info.circle").font(.title3).hidden()
                } else {
                    infoButton("Details of \(task.title)") { openDetails(of: task) }.tint(.secondary)
                }
            }
        }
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
        .listRowBackground(picks.isPicked(task.id) ? Color.accentColor.opacity(0.16) : nil)
        .moveDisabled(task.isCompleted)
        // Neither swipe does anything until its button is tapped.
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if !picks.isSelecting, let command = indentCommand(for: task) {
                Button(
                    command == .makeSubtask ? "Indent" : "Outdent",
                    systemImage: command == .makeSubtask ? "increase.indent" : "decrease.indent"
                ) { move(task, by: command) }
                    .tint(.accentColor)
            }
        }
        // No destructive role: that would take the row away before the question
        // is answered.
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !picks.isSelecting {
                Button("Delete", systemImage: "trash") { tasksToDelete = [task] }.tint(.red)
                Button("Details", systemImage: "info.circle") { openDetails(of: task) }.tint(Color(.systemGray))
            }
        }
        .contextMenu { if !picks.isSelecting, edited == nil { menu(for: entry) } }
    }

    private func newTaskRow(_ edit: InlineEdit, mixesAccounts: Bool) -> some View {
        rowLayout(
            id: TaskListRow.newTaskID, indentLevel: edit.parentID == nil ? 0 : 1, account: nil,
            mixesAccounts: mixesAccounts
        ) {
            SelectionMark(isSelected: false, isSubtask: edit.parentID != nil)
        } text: {
            editedText(edit, task: edit.editor.original, entry: nil)
        } end: {
            if edit.hasTitle {
                infoButton {
                    edit.save(in: state, isLast: state.addsAtEnd(in: pane)) { selectedTaskID = $0.id }
                    self.edit = nil
                }
            }
        }
        .moveDisabled(true)
    }

    /// A circle, the text over the rest of the width, and what goes at the end.
    private func rowLayout<Mark: View, RowText: View, End: View>(
        id: String,
        indentLevel: Int,
        account: AccountSummary?,
        mixesAccounts: Bool,
        @ViewBuilder mark: () -> Mark,
        @ViewBuilder text: () -> RowText,
        @ViewBuilder end: () -> End
    ) -> some View {
        let accountWidth: CGFloat = mixesAccounts ? 16 + TaskRowMetrics.spacing : 0
        let indent = CGFloat(indentLevel) * TaskRowMetrics.indent
        let textStart = indent + accountWidth + checkboxWidth + TaskRowMetrics.spacing
        return HStack(alignment: .firstTextBaseline, spacing: TaskRowMetrics.spacing) {
            // Whose task this is, in a view that mixes accounts. Subtasks keep
            // the room, to stay indented under their parent.
            if mixesAccounts {
                Group {
                    if let account { AccountIconImage(account: account) } else { Color.clear.frame(height: 1) }
                }
                .font(.footnote)
                .frame(width: 16)
            }
            mark()
            text()
            end()
        }
        .padding(.leading, indent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .alignmentGuide(.listRowSeparatorLeading) { _ in textStart }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [frames] in
            frames.byRow[id] = $0
            if id == openTaskID { openRowFrame = $0 }
        }
        .onDisappear { [frames] in frames.byRow[id] = nil }
        .listRowInsets(TaskRowMetrics.insets)
    }

    /// The title and notes as fields, over the date and list as they will be.
    private func editedText(_ edit: InlineEdit, task: TaskItem, entry: TaskListTaskEntry?) -> some View {
        @Bindable var editor = edit.editor
        let baseline = RowTitleField.firstBaseline
        return VStack(alignment: .leading, spacing: 2) {
            RowTitleField(title: Bindable(edit).title, placeholder: edit.isNew ? "New Task" : "Title") {
                submit(edit)
            } close: {
                endEditing()
            }
            // The list keeps the field of a closed row for the next one, and
            // a field takes the keyboard only when it is new.
            .id(edit.id)
            .alignmentGuide(.firstTextBaseline) { _ in baseline }
            if edit.showsNotes {
                TextField("Notes", text: $editor.notes, axis: .vertical)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .focused($isInNotes)
                    .onAppear { isInNotes = true }
            }
            TaskRowDetails(
                task: edit.shown(task),
                showsNotes: state.notesPreviewEnabled && !edit.showsNotes,
                formatsNotes: state.markdownNotesEnabled,
                isPending: !edit.isNew && isWaiting(task),
                listTag: entry?.listTag,
                tagAccount: state.tagAccount(for: task, in: pane)
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func infoButton(_ label: String = "Details", action: @escaping () -> Void) -> some View {
        // On iPad the row is lower than a finger: the space around counts too.
        let room: CGFloat = BarStyle.isPhone ? 0 : 8
        return Button(action: action) {
            Image(systemName: "info.circle")
                .font(.title3)
                .padding(room)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .padding(-room)
        .accessibilityLabel(label)
    }

    /// Only while it can't be sent: online that is a matter of a second.
    private func isWaiting(_ task: TaskItem) -> Bool { state.isOffline && state.isPending(taskID: task.id) }

    /// The heading of a single day says the date already.
    private func showsDate(under heading: FixedViewHeading?) -> Bool {
        switch heading {
        case .today, .tomorrow, .day: false
        case .overdue, .list, nil: true
        }
    }

    @ViewBuilder
    private func menu(for entry: TaskListTaskEntry) -> some View {
        let task = entry.task
        Button("Details", systemImage: "info.circle") { openDetails(of: task) }
        // Google has one level of subtasks, and none under a done task.
        if entry.section == .active, entry.indentLevel == 0, task.parent == nil, !task.isCompleted, show.map({ $0 == .all || $0 == .open }) ?? true {
            Button("Add Subtask", systemImage: "plus") { startNewTask(under: task) }
        }
        // They work on one list's order, so not in a view.
        if canDrag, state.savedView(in: pane) == nil {
            ForEach(TaskMoveCommand.allCases.filter { applies($0, to: task) }, id: \.self) { command in
                Button(command.title) { move(task, by: command) }
            }
        }
        let destinations = task.parent == nil ? state.moveDestinationLists(for: task, in: pane) : []
        if !destinations.isEmpty {
            Menu("Move to List", systemImage: "list.bullet") {
                ForEach(destinations) { list in
                    Button(list.title) { move([task], to: list) }
                }
            }
        }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { tasksToDelete = [task] }
    }

    private func applies(_ command: TaskMoveCommand, to task: TaskItem) -> Bool {
        taskMoveDestination(
            for: command, taskID: task.id, in: pane.tasks, rootsReversed: pane.isSortReversed
        ) != nil
    }

    /// Indent or outdent, whichever `task` can do; only on a list's own order.
    private func indentCommand(for task: TaskItem) -> TaskMoveCommand? {
        guard canDrag, state.savedView(in: pane) == nil else { return nil }
        return [.makeSubtask, .moveOutOfParent].first { applies($0, to: task) }
    }

    private func move(_ task: TaskItem, by command: TaskMoveCommand) {
        Task { await state.moveTask(task, by: command, in: pane) }
        // It would go out of sight under a folded parent.
        if command == .makeSubtask, let parentID = taskMoveDestination(
            for: command, taskID: task.id, in: pane.tasks, rootsReversed: pane.isSortReversed
        )?.parentID { pane.expandTask(parentID) }
    }

    // MARK: - Dragging

    /// Search hides rows, so a drop between two results has no clear place.
    private var canDrag: Bool { state.canReorderTasks(in: pane) && !pane.isSearching }

    private func move(_ rows: [TaskListTaskEntry], from source: IndexSet, to offset: Int, isHeld: Bool) {
        var dropped = rows
        dropped.move(fromOffsets: source, toOffset: offset)
        droppedRows = dropped
        // Held rows are not in their real places.
        guard !isHeld, let source = source.first,
              let destination = taskDropDestination(
                in: rows, from: source, to: offset,
                reversed: state.savedView(in: pane) == nil && pane.isSortReversed,
                listIDs: state.savedView(in: pane) == nil ? nil : pane.viewListIDByTaskID
              )
        else { return }
        Task {
            await state.moveTask(rows[source].task, toParent: destination.parentID, after: destination.previousTaskID, in: pane)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch EmptyTaskList.reason(in: state, pane: pane) {
        case .loading:
            ProgressView()
        case .noSearchResults:
            ContentUnavailableView.search(text: pane.searchText)
        case .noTasks:
            if show == .completed {
                ContentUnavailableView("No Completed Tasks", systemImage: "checkmark.circle")
            } else {
                ContentUnavailableView("No Tasks", systemImage: "checkmark.circle")
            }
        case .noLists:
            ContentUnavailableView(
                "No Lists", systemImage: "square.stack", description: Text("The lists of this view are gone.")
            )
        case .signInAgain(let account):
            ContentUnavailableView(
                "Sign In Again", systemImage: "person.crop.circle.badge.exclamationmark",
                description: Text("\(account) needs to sign in again. Open Settings.")
            )
        case .notLoaded:
            CantLoadView(title: state.savedView(in: pane) == nil ? "Can't Load This List" : "Can't Load This View") { await state.refreshShownList(in: pane) }
        }
    }
}

/// Where the rows are, for the taps beside the edited one and for the arrow
/// of the details. Not observed: it changes with every scroll.
@MainActor
private final class RowFrames {
    /// In the window: in the list's own space, a tap and a row differ by the
    /// height of the bar above.
    var byRow: [String: CGRect] = [:]
}

private extension FixedViewHeading? {
    var isList: Bool { if case .list? = self { true } else { false } }
}

/// The title in the bar with its account's icon, in place of the system's.
struct BarTitle: View {
    let title: String
    let account: AccountSummary
    /// For VoiceOver: the system opens the menu.
    var opensMenu = false

    var body: some View {
        HStack(spacing: 5) {
            AccountIconImage(account: account).font(.subheadline)
            Text(title).font(.headline).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(account.displayName)")
        .accessibilityAddTraits(opensMenu ? [.isHeader, .isButton] : .isHeader)
    }
}

/// The lists and views under the title of one of two lists.
private struct TitleMenu: ViewModifier {
    let state: AppState
    let pane: TaskListPane
    let choose: ((Selection) -> Void)?

    func body(content: Content) -> some View {
        if let choose {
            content.toolbarTitleMenu { PaneChoices(state: state, pane: pane, choose: choose) }
        } else {
            content
        }
    }
}

private struct PaneChoices: View {
    let state: AppState
    let pane: TaskListPane
    let choose: (Selection) -> Void

    var body: some View {
        Picker("Views", selection: selection) {
            ForEach(FixedView.allCases, id: \.self) {
                Label(state.view($0).name, systemImage: $0.symbolName).tag(Selection.view($0.id) as Selection?)
            }
        }
        .pickerStyle(.inline)
        if !state.isDemoMode, !state.savedViews.isEmpty {
            Picker("Saved Views", selection: selection) {
                ForEach(state.savedViews) { Text($0.name).tag(Selection.view($0.id) as Selection?) }
            }
            .pickerStyle(.inline)
        }
        ForEach(ListSections.make(taskLists: state.taskLists, accounts: state.accounts)) { section in
            // This menu shows no headings, so the account goes with the name.
            Picker(section.title ?? "Lists", selection: selection) {
                ForEach(section.lists) { list in
                    Group {
                        let title = state.title(of: list, namesAccount: state.hasMultipleAccounts)
                        if let account = section.account { AccountLabel(title, account: account) } else if state.settingsSync.isSettingsList(list.id) {
                            Label(title, systemImage: "gearshape")
                        } else {
                            Text(title)
                        }
                    }
                    .tag(Selection.list(list.id) as Selection?)
                }
            }
            .pickerStyle(.inline)
        }
    }

    private var selection: Binding<Selection?> {
        Binding { state.selection(in: pane) } set: { if let selection = $0 { choose(selection) } }
    }
}
