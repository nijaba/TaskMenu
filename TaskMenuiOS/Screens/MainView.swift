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
    /// The list on the right, where two are shown.
    @State private var secondTaskID: String?
    @State private var secondPicks = TaskPicks()
    @State private var isSecondInUse = false
    @State private var requestedSecondListID: String?
    @State private var hold = LayoutHold()
    @Environment(KeyCommands.self) private var keys: KeyCommands?
    /// The layout on screen; nil until the first one is chosen.
    @State private var heldLayout: MainLayout?
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var windowSize = CGSize.zero
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    @AppStorage("showsTaskBelowList") private var showsDetailBelow = false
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
        _requestedSecondListID = State(initialValue: options.secondListID)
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
            keys: keys, isActive: takesKeys, showsList: showsList, showsTwoLists: showsTwoLists, perform: perform
        ))
        .modifier(FollowsOpenTask(state: state, pane: state.secondaryPane, taskID: $secondTaskID, picks: secondPicks))
        .onChange(of: showsTwoLists) { isSecondInUse = false }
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
        .onChange(of: openTaskIDs) { _, ids in openTask.close(allBut: ids, in: state) }
        .onDisappear { openTask.close(allBut: [], in: state) }
        .sheet(isPresented: $showsSettings) { SettingsScreen(state: state) }
        .asksAboutSettingsSync(state, isBlocked: showsSettings)
        // Signing out there counts what is not saved yet.
        .onChange(of: showsSettings) { _, isShown in if isShown { openTask.save(in: state) } }
        .onChange(of: selection) { previous, selection in
            lastShown = selection?.stored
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
            isDetailBelow: isUpright && showsDetailBelow && !showsTwoLists,
            showsTwoLists: showsTwoLists,
            showsDetail: showsTwoLists || !(isUpright && showsDetailBelow) || selectedTaskID != nil,
            sidebarWidth: hasRoomForSidebar && columnVisibility != .detailOnly ? Self.sidebarWidth : 0
        ) {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                lists.navigationSplitViewColumnWidth(Self.sidebarWidth)
            } detail: {
                if showsTwoLists {
                    listSide(isSecond: false)
                } else {
                    tasks(bottomGap: isUpright && showsDetailBelow && selectedTaskID != nil ? 14 : 0)
                }
            }
            // Else it keeps a task that was pushed over the first of two lists.
            .id(showsTwoLists)
        } detail: {
            if showsTwoLists {
                listSide(isSecond: true)
            } else {
                NavigationStack { detail(isBelow: isUpright ? $showsDetailBelow : nil) }
            }
        }
    }

    // MARK: - Two lists

    private var hasRoomForTwoLists: Bool { layout == .panes && MainLayout.hasRoomForTwoLists(in: windowSize) }

    /// In a window that got too narrow only the first shows, until there is
    /// room again.
    private var showsTwoLists: Bool {
        hasRoomForTwoLists && state.sideBySideListsEnabled && !state.taskLists.isEmpty
    }

    private var twoListsSwitch: Binding<Bool>? {
        guard hasRoomForTwoLists else { return nil }
        return Binding { state.sideBySideListsEnabled } set: { state.sideBySideListsEnabled = $0 }
    }

    /// One of the two, which an open task covers.
    private func listSide(isSecond: Bool) -> some View {
        let taskID = isSecond ? $secondTaskID : $selectedTaskID
        return NavigationStack {
            tasks(isSecond: isSecond)
                .navigationDestination(isPresented: Binding { taskID.wrappedValue != nil } set: {
                    if !$0 { taskID.wrappedValue = nil }
                }) { detail(isSecond: isSecond) }
        }
        .background(TouchWatcher { if isSecondInUse != isSecond { useList(isSecond: isSecond) } })
    }

    private func choose(_ selection: Selection, isSecond: Bool) {
        guard isSecond else { return self.selection = selection }
        guard selection != state.selection(in: state.secondaryPane) else { return }
        secondTaskID = nil
        Task { await state.show(selection, in: state.secondaryPane) }
    }

    /// The first IDs of the tasks on screen.
    private var openTaskIDs: Set<String> {
        Set([selectedTaskID, showsTwoLists ? secondTaskID : nil].compactMap { $0.map(state.firstID(ofTask:)) })
    }

    /// The keys go there from now on.
    private func useList(isSecond: Bool) {
        let left = isSecond ? picks : secondPicks
        if !left.isSelecting { left.clear() }
        isSecondInUse = isSecond
    }

    private func perform(_ command: KeyCommand) {
        switch command {
        case .settings: showsSettings = true
        case .leftList, .rightList:
            let isSecond = command == .rightList
            guard showsTwoLists, isSecond != isSecondInUse else { return }
            useList(isSecond: isSecond)
            // Shows which list has the keys now.
            let entered = isSecond ? secondPicks : picks
            if (isSecond ? secondTaskID : selectedTaskID) == nil { entered.wantsCursor = true }
        default: break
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
    private func tasks(
        isSecond: Bool = false, showLists: (() -> Void)? = nil, bottomGap: CGFloat = 0
    ) -> some View {
        let pane = isSecond ? state.secondaryPane : state.primaryPane
        if state.selection(in: pane) != nil {
            TaskListScreen(
                state: state, pane: pane, openTask: openTask, picks: isSecond ? secondPicks : picks,
                selectedTaskID: isSecond ? $secondTaskID : $selectedTaskID,
                showLists: showLists, bottomGap: bottomGap,
                takesKeys: !showsTwoLists || isSecond == isSecondInUse,
                showsTwoLists: twoListsSwitch,
                choose: showsTwoLists ? { choose($0, isSecond: isSecond) } : nil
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
    private func detail(isSecond: Bool = false, isBelow: Binding<Bool>? = nil) -> some View {
        let pane = isSecond ? state.secondaryPane : state.primaryPane
        let taskID = isSecond ? $secondTaskID : $selectedTaskID
        if let openID = taskID.wrappedValue, let (task, listID) = state.openTask(openID, in: pane) {
            let id = state.firstID(ofTask: openID)
            TaskDetailScreen(
                state: state, pane: pane, task: task, listID: listID, selectedTaskID: taskID,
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
        if showsTwoLists { return (isSecondInUse ? secondTaskID : selectedTaskID) == nil }
        return state.selection != nil && (layout != .stack || (selection != nil && selectedTaskID == nil))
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
        compactColumn = .content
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
        if let id = requestedSecondListID, state.taskLists.contains(where: { $0.id == id }) {
            requestedSecondListID = nil
            choose(.list(id), isSecond: true)
        }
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
    let showsTwoLists: Bool
    let perform: (KeyCommand) -> Void

    func body(content: Content) -> some View {
        content
            .background { if let keys { KeyCatcher(keys: keys) } }
            .onChange(of: isActive, initial: true) { keys?.isActive = isActive }
            .onChange(of: showsList, initial: true) { keys?.showsList = showsList }
            .onChange(of: showsTwoLists, initial: true) { keys?.showsTwoLists = showsTwoLists }
            .onDisappear { keys?.isActive = false }
            .onChange(of: keys?.pressCount) { keys?.take(where: \.isForMainScreen).forEach(perform) }
    }
}

/// The open task of the second list got its real ID from Google, or is gone.
private struct FollowsOpenTask: ViewModifier {
    let state: AppState
    let pane: TaskListPane
    @Binding var taskID: String?
    let picks: TaskPicks

    func body(content: Content) -> some View {
        content
            .onChange(of: pane.tasks) { follow() }
            .onChange(of: taskID.flatMap { state.openTask($0, in: pane)?.task.id }) { follow() }
            .onChange(of: state.syncedTaskIDs) { picks.follow(state.syncedTaskIDs) }
            .onChange(of: state.selection(in: pane)) { picks.clear() }
    }

    private func follow() {
        guard let id = taskID else { return }
        let currentID = state.openTask(id, in: pane)?.task.id
        if currentID != id { taskID = currentID }
    }
}
