import SwiftUI

/// Lists, tasks and the open task, laid out as `MainLayout` says.
struct MainView: View {
    let state: AppState
    let options: LaunchOptions
    let openRequests: OpenRequests
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    /// The highlighted list or view. Nil on iPhone while the lists screen shows.
    @State private var selection: Selection?
    @State private var selectedTaskID: String?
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
    @AppStorage("showsTaskBelowList") private var showsDetailBelow = false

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
        .modifier(KeyInput(keys: keys, isActive: takesKeys, showsList: showsList, showsSettings: $showsSettings))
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
        .onChange(of: scenePhase) { _, phase in if phase != .active { openTask.save(in: state) } }
        .onChange(of: fittingLayout, initial: true) { adoptLayout() }
        .onChange(of: hold.isHeld) {
            adoptLayout()
            openTarget()
        }
        .onChange(of: selectedTaskID.map(state.firstID(ofTask:))) { _, id in openTask.close(allBut: id, in: state) }
        .onDisappear { openTask.close(allBut: nil, in: state) }
        .sheet(isPresented: $showsSettings) { SettingsScreen(state: state) }
        .asksAboutSettingsSync(state, isBlocked: showsSettings)
        // Signing out there counts what is not saved yet.
        .onChange(of: showsSettings) { _, isShown in if isShown { openTask.save(in: state) } }
        .onChange(of: selection) { previous, selection in
            if selection == nil { picks.clear() }
            guard let selection else {
                // Back at the lists, also in one step from an open task.
                if layout == .stack { selectedTaskID = nil }
                return
            }
            // It covers most of a list that has the open task beside it.
            if layout == .panes, !hasRoomForSidebar, !(isUpright && showsDetailBelow) {
                columnVisibility = .detailOnly
            }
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
            followSelectedTask()
            openRequestedTask()
        }
        // A view can hide the open task, so `tasks` alone is not enough.
        .onChange(of: selectedTaskID.flatMap { state.openTask($0)?.task.id }) { followSelectedTask() }
        .onChange(of: state.taskLists, initial: true) {
            openRequested()
            openTarget()
        }
        .onChange(of: openRequests.target) { openTarget() }
    }

    // MARK: - Layouts

    /// Collapses to the lists screen, which pushes the other two.
    private var stack: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            lists
        } content: {
            tasks()
        } detail: {
            detail()
        }
    }

    /// Two of the three; opening a task moves on to the second two.
    private var pair: some View {
        let showsTask = selectedTaskID != nil && state.selection != nil
        return GeometryReader { proxy in
            HStack(spacing: 0) {
                if !showsTask {
                    NavigationStack { lists }
                        .frame(width: proxy.size.width * 0.42)
                        .transition(.move(edge: .leading))
                    Divider().ignoresSafeArea()
                }
                NavigationStack {
                    tasks(showLists: showsTask ? { selectedTaskID = nil } : nil)
                }
                if showsTask {
                    Divider().ignoresSafeArea()
                    NavigationStack { detail() }
                        .frame(width: proxy.size.width * 0.54)
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.default, value: showsTask)
        }
    }

    private static let sidebarWidth: CGFloat = 300

    private var isUpright: Bool { windowSize.height > windowSize.width }

    private var hasRoomForSidebar: Bool {
        MainLayout.hasRoomForSidebar(in: windowSize, sidebarWidth: Self.sidebarWidth)
    }

    private var panes: some View {
        // The open task has its own bar only outside the split view: inside,
        // the bars of both panes become one.
        TaskPanes(
            isDetailBelow: isUpright && showsDetailBelow,
            showsDetail: !(isUpright && showsDetailBelow) || selectedTaskID != nil,
            sidebarWidth: hasRoomForSidebar && columnVisibility != .detailOnly ? Self.sidebarWidth : 0
        ) {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                lists.navigationSplitViewColumnWidth(Self.sidebarWidth)
            } detail: {
                tasks(bottomGap: isUpright && showsDetailBelow && selectedTaskID != nil ? 14 : 0)
            }
        } detail: {
            NavigationStack { detail(isBelow: isUpright ? $showsDetailBelow : nil) }
        }
    }

    private var lists: some View {
        ListsScreen(
            state: state,
            selection: $selection,
            showsSettings: $showsSettings,
            // With no list to show, the task side has no status line.
            showsStatus: layout == .stack || state.selection == nil
        )
    }

    @ViewBuilder
    private func tasks(showLists: (() -> Void)? = nil, bottomGap: CGFloat = 0) -> some View {
        if state.selection != nil {
            TaskListScreen(
                state: state, openTask: openTask, picks: picks, selectedTaskID: $selectedTaskID,
                showLists: showLists, bottomGap: bottomGap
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

    @ViewBuilder
    private func detail(isBelow: Binding<Bool>? = nil) -> some View {
        if let selectedTaskID, let (task, listID) = state.openTask(selectedTaskID) {
            let id = state.firstID(ofTask: selectedTaskID)
            TaskDetailScreen(
                state: state, task: task, listID: listID, selectedTaskID: $selectedTaskID,
                draft: openTask.draft(id, task: task, listID: listID), isBelow: isBelow
            )
            .id(id)
        } else {
            ContentUnavailableView("No Task Selected", systemImage: "checkmark.circle")
        }
    }

    /// Not under a sheet or a question, which has keys of its own.
    private var takesKeys: Bool { !showsSettings && !hold.isHeld }

    private var showsList: Bool {
        state.selection != nil && (layout != .stack || (selection != nil && selectedTaskID == nil))
    }

    private var fittingLayout: MainLayout { MainLayout(horizontal: sizeClass, vertical: verticalSizeClass) }

    private var layout: MainLayout { heldLayout ?? fittingLayout }

    private func adoptLayout() {
        guard !hold.isHeld, heldLayout != fittingLayout else { return }
        // The new stack opens on the screen that was in use.
        compactColumn = selectedTaskID != nil ? .detail : selection != nil ? .content : .sidebar
        heldLayout = fittingLayout
        followSelection()
    }

    // MARK: - Following the selection

    private func followSelection() {
        guard layout != .stack || selection != nil else { return }
        selection = state.selection
    }

    /// The open task got its real ID from Google, or is gone.
    private func followSelectedTask() {
        guard let id = selectedTaskID, state.selection != nil else { return }
        let currentID = state.openTask(id)?.task.id
        if currentID != id { selectedTaskID = currentID }
    }

    /// The list or view of a tapped reminder or widget, and the task if it
    /// was one. A task that is done or gone by now opens just the list. An
    /// open sheet is finished first: it may belong to the view on screen.
    private func openTarget() {
        guard !state.taskLists.isEmpty, let target = openRequests.take(isHeld: hold.isHeld) else { return }
        switch target.selection {
        case .list(let id): guard state.taskLists.contains(where: { $0.id == id }) else { return }
        case .view(let id): guard state.savedViews.contains(where: { $0.id == id }) else { return }
        }
        openTask.save(in: state)
        showsSettings = false
        let taskID = { target.taskID.flatMap { state.openTask($0)?.task.id } }
        // At once from the saved tasks. `AppState` goes first, so that
        // following `selection` finds nothing to change.
        state.showSaved(target.selection)
        selection = target.selection
        selectedTaskID = taskID()
        Task {
            await state.refreshTasks()
            // Not known until now, unless the user went elsewhere meanwhile.
            if selection == target.selection, selectedTaskID == nil { selectedTaskID = taskID() }
        }
    }

    private func openRequestedTask() {
        guard let id = requestedTaskID, requested == nil, state.openTask(id) != nil else { return }
        requestedTaskID = nil
        selectedTaskID = id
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
    @Binding var showsSettings: Bool

    func body(content: Content) -> some View {
        content
            .background { if let keys { KeyCatcher(keys: keys) } }
            .onChange(of: isActive, initial: true) { keys?.isActive = isActive }
            .onChange(of: showsList, initial: true) { keys?.showsList = showsList }
            .onDisappear { keys?.isActive = false }
            .onChange(of: keys?.pressCount) {
                guard let keys, !keys.take(where: { $0 == .settings }).isEmpty else { return }
                showsSettings = true
            }
    }
}
