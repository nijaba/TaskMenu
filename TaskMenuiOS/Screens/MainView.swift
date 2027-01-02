import SwiftUI

/// The lists and the tasks of one of them, laid out as `MainLayout` says. A
/// task's details open in a sheet, or on iPad in place of the tasks.
struct MainView: View {
    let state: AppState
    let options: LaunchOptions
    let openRequests: OpenRequests
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    /// The highlighted list or view. Nil on iPhone while the lists screen shows.
    @State private var selection: Selection?
    /// The task whose details are open and, on iPad, the subtasks opened from
    /// it, by the first ID each had.
    @State private var path: [String] = []
    /// New Task on the home screen: its list starts with a row to type in.
    @State private var wantsNewTask = false
    @State private var showsSettings = false
    @State private var requested: Selection?
    @State private var requestedTaskID: String?
    @State private var openTask = OpenTask()
    @State private var picks = TaskPicks()
    @State private var hold = LayoutHold()
    @Environment(KeyCommands.self) private var keys: KeyCommands?
    /// The layout on screen; nil until the first one is chosen.
    @State private var heldLayout: MainLayout?
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var windowSize = CGSize.zero
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    /// `selection` when the app was last used, for the next launch.
    @AppStorage("lastShownList") private var lastShown: String?
    /// Until the lists are there for the first time.
    @State private var isLaunching = true

    init(state: AppState, options: LaunchOptions, openRequests: OpenRequests) {
        self.state = state
        self.options = options
        self.openRequests = openRequests
        _showsSettings = State(initialValue: options.opensSettings)
        _requested = State(initialValue: options.showsView
            ? .view(TestingWindowAccountProvider.seededView.id)
            : options.listID.map(Selection.list))
        _requestedTaskID = State(initialValue: options.taskID)
    }

    private var selectedTaskID: String? {
        get { path.first }
        nonmutating set { path = newValue.map { [state.firstID(ofTask: $0)] } ?? [] }
    }

    var body: some View {
        // A container of its own: on a `Group` the modifiers below would go to
        // each layout, and a change of layout would close the open task.
        ZStack {
            switch layout {
            case .stack: stack
            case .pair: pair
            case .panes: panes
            }
        }
        .environment(hold)
        .modifier(KeyInput(
            keys: keys, isActive: takesKeys, showsList: showsList, perform: perform
        ))
        .onChange(of: state.syncedTaskIDs) { picks.follow(state.syncedTaskIDs) }
        .onChange(of: state.selection) { picks.clear() }
        // Without the keyboard, which would make a window look wide.
        .background {
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size, initial: true) { _, size in windowSize = size }
            }
            .ignoresSafeArea()
        }
        .onChange(of: hasRoomForSidebar, initial: true) { _, hasRoom in
            columnVisibility = hasRoom ? .all : .detailOnly
        }
        // Control Center and the app switcher only make the app inactive: a
        // subtask being typed stays in its field.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { openTask.save(in: state, addsSubtask: phase == .background) }
        }
        .onChange(of: fittingLayout, initial: true) { adoptLayout() }
        .onChange(of: hold.isHeld) {
            adoptLayout()
            openTarget()
        }
        // Going back leaves nothing selected, also after a tile, which is no
        // row the list could deselect.
        .onChange(of: compactColumn) { _, column in
            if layout == .stack, column == .sidebar { selection = nil }
        }
        .onChange(of: path) { _, path in openTask.close(allBut: Set(path), in: state) }
        .onDisappear { openTask.close(allBut: [], in: state) }
        .sheet(isPresented: $showsSettings) { SettingsScreen(state: state) }
        .asksAboutSettingsSync(state, isBlocked: showsSettings)
        // Signing out there counts what is not saved yet.
        .onChange(of: showsSettings) { _, isShown in if isShown { openTask.save(in: state) } }
        .onChange(of: selection) { previous, selection in
            lastShown = selection?.stored
            if selection == nil { picks.clear() }
            guard let selection else {
                if layout == .stack { selectedTaskID = nil }
                return
            }
            if layout == .stack { compactColumn = .detail }
            // It covers most of the list.
            if layout == .panes, !hasRoomForSidebar { columnVisibility = .detailOnly }
            guard selection != state.selection else {
                if previous == nil { state.resetSearch() }
                openRequestedTask()
                return
            }
            selectedTaskID = nil
            Task { await state.show(selection) }
        }
        // The list on screen can go away (deleted elsewhere, account removed);
        // `AppState` then moves to another one.
        .onChange(of: state.selection, initial: true) { followSelection() }
        .onChange(of: state.tasks) {
            closeMissingTasks()
            openRequestedTask()
        }
        // A view can hide the open task, so `tasks` alone is not enough.
        .onChange(of: path.last.map { state.openTask($0) == nil }) { closeMissingTasks() }
        .onChange(of: state.taskLists, initial: true) {
            openRequested()
            openTarget()
        }
        .onChange(of: openRequests.target) {
            guard openRequests.target != nil else { return }
            // The details close first; `hold` then opens the target.
            selectedTaskID = nil
            openTarget()
        }
    }

    // MARK: - Layouts

    /// Collapses to the home screen, which pushes the tasks.
    private var stack: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            home
        } detail: {
            tasks()
        }
    }

    /// iPhone on its side.
    private var pair: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                NavigationStack { home }
                    .frame(width: proxy.size.width * 0.42)
                Divider().ignoresSafeArea()
                NavigationStack { tasks() }
            }
        }
    }

    private static let sidebarWidth: CGFloat = 320

    private var hasRoomForSidebar: Bool {
        MainLayout.hasRoomForSidebar(in: windowSize, sidebarWidth: Self.sidebarWidth)
    }

    private var panes: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            home.navigationSplitViewColumnWidth(Self.sidebarWidth)
        } detail: {
            NavigationStack(path: $path) {
                tasks().navigationDestination(for: String.self) { details($0).id($0) }
            }
        }
    }

    private func details(_ id: String) -> some View {
        TaskDetailPage(
            state: state, pane: state.primaryPane, openTask: openTask, id: id, isFirst: id == path.first, isPushed: true
        ) { task in
            let next = state.firstID(ofTask: task.id)
            // Back to the parent it was opened from, not another copy of it.
            if let index = path.firstIndex(of: next) { path.removeSubrange((index + 1)...) } else { path.append(next) }
        } leave: {
            // Only itself: another task can be open by now.
            if let index = path.firstIndex(of: id) { path.removeSubrange(index...) }
        } close: {
            path = []
        }
    }

    private func perform(_ command: KeyCommand) {
        if command == .settings { showsSettings = true }
    }

    private var home: some View {
        HomeScreen(
            state: state,
            selection: Binding { selection } set: {
                // The list that shows already: back to it from a task.
                if $0 == selection { selectedTaskID = nil }
                selection = $0
            },
            showsSettings: $showsSettings,
            isSidebar: layout == .panes,
            showsChevrons: layout == .stack,
            addTask: addTask,
            open: open
        )
    }

    /// Into the list for new tasks, ready to type.
    private func addTask() {
        guard let list = state.newTaskList else { return }
        go(to: .list(list.id))
        wantsNewTask = true
    }

    /// A search result, in its list.
    private func open(_ found: FoundTask) {
        // On iPad the search field stays in sight beside the details, and its
        // keyboard would cover half of them.
        if layout == .panes {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        let isInShownList = selection == .list(found.list.id)
        go(to: .list(found.list.id))
        openDetails(of: found.task.id, isInShownList: isInShownList)
    }

    /// On iPad another list in the sidebar empties the stack beside it, so
    /// there the task waits for that.
    private func openDetails(of id: String, isInShownList: Bool) {
        // The sidebar can cover the details, also when its list stays.
        if layout == .panes, !hasRoomForSidebar { columnVisibility = .detailOnly }
        guard layout == .panes, !isInShownList else { return selectedTaskID = id }
        selectedTaskID = nil
        let list = selection
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            if selection == list, selectedTaskID == nil { selectedTaskID = id }
        }
    }

    /// At once from the saved tasks. `AppState` goes first, so that following
    /// `selection` finds nothing to change.
    private func go(to target: Selection) {
        openTask.save(in: state)
        state.showSaved(target)
        selection = target
        Task { await state.refreshTasks() }
    }

    @ViewBuilder
    private func tasks() -> some View {
        if state.selection != nil {
            TaskListScreen(
                state: state, pane: state.primaryPane, openTask: openTask, picks: picks,
                selectedTaskID: Binding { selectedTaskID } set: { selectedTaskID = $0 },
                wantsNewTask: $wantsNewTask,
                hasOpenRequest: openRequests.target != nil,
                pushesDetails: layout == .panes
            )
        } else if !state.isOffline, state.isLoading || state.isShowingInitialTaskLoad {
            ProgressView()
        } else if state.taskLists.isEmpty, state.isOffline || state.errorMessage != nil {
            // The sidebar, which says it too, is hidden in portrait.
            CantLoadView(title: "Can't Load Your Lists") { await state.refreshEverything() }
        } else {
            ContentUnavailableView("No List Selected", systemImage: "list.bullet")
        }
    }

    /// Not under a sheet or a question, which has keys of its own.
    private var takesKeys: Bool { !showsSettings && !hold.isHeld }

    private var showsList: Bool {
        state.selection != nil && (layout != .stack || selection != nil) && (layout != .panes || path.isEmpty)
    }

    private var fittingLayout: MainLayout { MainLayout(horizontal: sizeClass, vertical: verticalSizeClass) }

    private var layout: MainLayout { heldLayout ?? fittingLayout }

    private func adoptLayout() {
        guard !hold.isHeld, heldLayout != fittingLayout else { return }
        // The new stack opens on the screen that was in use.
        compactColumn = selection != nil ? .detail : .sidebar
        heldLayout = fittingLayout
        followSelection()
    }

    // MARK: - Following the selection

    private func followSelection() {
        if isLaunching, state.selection != nil {
            isLaunching = false
            reopenLastList()
        }
        guard layout != .stack || selection != nil else { return }
        selection = state.selection
    }

    /// Only the stack can also be on the lists screen; the other layouts
    /// always show a list. What a widget or reminder opens goes first.
    private func reopenLastList() {
        guard layout == .stack, selection == nil, requested == nil, openRequests.target == nil,
              state.reopens(lastShown) else { return }
        selection = state.selection
        compactColumn = .detail
    }

    private func closeMissingTasks() {
        guard state.selection != nil, path.contains(where: { state.openTask($0) == nil }) else { return }
        path.removeAll { state.openTask($0) == nil }
    }

    /// The list or view of a tapped reminder or widget, and the task if it
    /// was one. A task that is done or gone by now opens just the list. An
    /// open sheet is finished first: it may belong to the view on screen.
    private func openTarget() {
        guard !state.taskLists.isEmpty, let target = openRequests.take(isHeld: hold.isHeld) else { return }
        switch target.selection {
        case .list(let id): guard state.taskLists.contains(where: { $0.id == id }) else { return }
        case .view(let id): guard state.view(withID: id) != nil else { return }
        }
        openTask.save(in: state)
        showsSettings = false
        let isInShownList = selection == target.selection
        let taskID = { target.taskID.flatMap { state.openTask($0)?.task.id } }
        // At once from the saved tasks. `AppState` goes first, so that
        // following `selection` finds nothing to change.
        state.showSaved(target.selection)
        selection = target.selection
        let knownID = taskID()
        if let knownID { openDetails(of: knownID, isInShownList: isInShownList) } else { selectedTaskID = nil }
        Task {
            await state.refreshTasks()
            // Not known until now, unless the user went elsewhere meanwhile.
            if knownID == nil, selection == target.selection, selectedTaskID == nil { selectedTaskID = taskID() }
        }
    }

    private func openRequestedTask() {
        guard let id = requestedTaskID, requested == nil, state.openTask(id) != nil else { return }
        requestedTaskID = nil
        // The list can be new as well.
        openDetails(of: id, isInShownList: false)
    }

    private func openRequested() {
        guard let requested, !state.taskLists.isEmpty else { return }
        if case .list(let id) = requested, !state.taskLists.contains(where: { $0.id == id }) { return }
        self.requested = nil
        selection = requested
    }
}

/// Takes the keys while nothing covers the lists.
private struct KeyInput: ViewModifier {
    let keys: KeyCommands?
    let isActive: Bool
    let showsList: Bool
    let perform: (KeyCommand) -> Void

    func body(content: Content) -> some View {
        content
            .background { if let keys { KeyCatcher(keys: keys) } }
            .onChange(of: isActive, initial: true) { keys?.isActive = isActive }
            .onChange(of: showsList, initial: true) { keys?.showsList = showsList }
            .onDisappear { keys?.isActive = false }
            .onChange(of: keys?.pressCount) { keys?.take(where: \.isForMainScreen).forEach(perform) }
    }
}
