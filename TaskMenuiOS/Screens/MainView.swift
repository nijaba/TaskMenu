import SwiftUI

/// The lists and the tasks of one of them: side by side on iPad, one after the
/// other on iPhone.
struct MainView: View {
    let state: AppState
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The highlighted list or view. Nil on iPhone while the lists screen shows.
    @State private var selection: Selection?
    @State private var showsSettings: Bool
    /// New Task on the lists screen: the list starts with a row to type in.
    @State private var wantsNewTask = false
    /// A search result to scroll to in its list.
    @State private var revealedTaskID: String?
    /// `--list` or `--view` of the testing mode, until the lists are there.
    @State private var requested: Selection?
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    /// `selection` when the app was last used, for the next launch.
    @AppStorage("lastShownList") private var lastShown: String?
    /// Until the lists are there for the first time.
    @State private var isLaunching = true

    init(state: AppState, options: LaunchOptions) {
        self.state = state
        _showsSettings = State(initialValue: options.opensSettings)
        _requested = State(initialValue: options.view.map { .view($0.id) } ?? options.listID.map(Selection.list))
    }

    private var pane: TaskListPane { state.primaryPane }

    /// One screen at a time: iPhone, and a narrow iPad window.
    private var isStack: Bool { sizeClass != .regular }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            HomeScreen(
                state: state, selection: $selection, showsSettings: $showsSettings, isSidebar: !isStack,
                addTask: addTask, open: open
            )
        } detail: {
            tasks
        }
        .sheet(isPresented: $showsSettings) { SettingsScreen(state: state) }
        .onChange(of: selection) { previous, selection in
            lastShown = selection?.stored
            guard let selection else { return }
            compactColumn = .detail
            if selection != state.selection(in: pane) {
                Task { await state.show(selection, in: pane) }
            } else if previous == nil {
                // Coming back to the same list: a search typed there is over.
                pane.searchText = ""
            }
        }
        .onChange(of: compactColumn) { _, column in
            if isStack, column == .sidebar { selection = nil }
        }
        .onChange(of: sizeClass) {
            // The new stack opens on the screen that was in use.
            compactColumn = selection != nil ? .detail : .sidebar
            followSelection()
        }
        // The list on screen can go away (deleted elsewhere, account removed);
        // `AppState` then moves to another one.
        .onChange(of: state.selection(in: pane), initial: true) { followSelection() }
        .onChange(of: state.taskLists, initial: true) { openRequested() }
    }

    @ViewBuilder
    private var tasks: some View {
        if state.selection(in: pane) != nil {
            TaskListScreen(state: state, pane: pane, wantsNewTask: $wantsNewTask, revealedTaskID: $revealedTaskID)
        } else if !state.isOffline, state.isLoading || state.isShowingInitialTaskLoad {
            ProgressView()
        } else if state.taskLists.isEmpty, state.isOffline || state.errorMessage != nil {
            // The sidebar, which says it too, is hidden on an upright iPad.
            CantLoadView(title: "Can't Load Your Lists") { await state.refreshEverything() }
        } else {
            ContentUnavailableView("No List Selected", systemImage: "list.bullet")
        }
    }

    private func followSelection() {
        let shown = state.selection(in: pane)
        if isLaunching, let shown {
            isLaunching = false
            // Back to where the last launch ended, unless that was the lists
            // screen, or that list is gone and another one took its place.
            if isStack, requested == nil, lastShown == shown.stored { selection = shown }
        }
        // On iPhone the lists screen stays until a list is picked.
        guard !isStack || selection != nil else { return }
        selection = shown
    }

    /// Into the list for new tasks, ready to type.
    private func addTask() {
        guard let list = state.newTaskList else { return }
        go(to: .list(list.id))
        wantsNewTask = true
    }

    /// A search result, in its list.
    private func open(_ found: FoundTask) {
        revealedTaskID = found.task.id
        go(to: .list(found.list.id))
    }

    /// At once from the saved tasks. `AppState` goes first, so that following
    /// `selection` finds nothing to change, and a new row opens in this list
    /// and not in the last one.
    private func go(to target: Selection) {
        state.showSaved(target, in: pane)
        selection = target
        Task { await state.refreshTasks(in: pane) }
    }

    private func openRequested() {
        guard let requested, !state.taskLists.isEmpty else { return }
        if case .list(let id) = requested, !state.taskLists.contains(where: { $0.id == id }) { return }
        self.requested = nil
        selection = requested
    }
}
