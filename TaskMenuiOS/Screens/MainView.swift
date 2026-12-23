import SwiftUI

/// Lists, tasks and the open task side by side on iPad; on iPhone the same
/// split view collapses to the lists screen, which pushes the other two.
struct MainView: View {
    let state: AppState
    let options: LaunchOptions
    let reminderTaps: ReminderTaps
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The highlighted list or view. Nil on iPhone while the lists screen shows.
    @State private var selection: Selection?
    @State private var selectedTaskID: String?
    @State private var showsSettings = false
    @State private var requested: Selection?
    @State private var openTask = OpenTask()

    init(state: AppState, options: LaunchOptions, reminderTaps: ReminderTaps) {
        self.state = state
        self.options = options
        self.reminderTaps = reminderTaps
        _showsSettings = State(initialValue: options.opensSettings)
        _requested = State(initialValue: options.showsView
            ? .view(TestingWindowAccountProvider.seededView.id)
            : options.listID.map(Selection.list))
    }

    var body: some View {
        NavigationSplitView {
            ListsScreen(
                state: state,
                selection: $selection,
                showsSettings: $showsSettings,
                // With no list to show, the task side has no status line.
                showsStatus: sizeClass != .regular || state.selection == nil
            )
        } content: {
            if state.selection != nil {
                TaskListScreen(state: state, openTask: openTask, selectedTaskID: $selectedTaskID)
            } else if !state.isOffline, state.isLoading || state.isShowingInitialTaskLoad {
                ProgressView()
            } else if state.taskLists.isEmpty, state.isOffline || state.errorMessage != nil {
                // The sidebar, which says it too, is hidden in portrait.
                CantLoadView(title: "Can't Load Your Lists") { await state.refreshEverything() }
            } else {
                ContentUnavailableView("No List Selected", systemImage: "list.bullet")
            }
        } detail: {
            if let selectedTaskID, let (task, listID) = state.openTask(selectedTaskID) {
                TaskDetailScreen(
                    state: state, task: task, listID: listID, openTask: openTask, selectedTaskID: $selectedTaskID
                )
                .id(state.firstID(ofTask: selectedTaskID))
            } else {
                ContentUnavailableView("No Task Selected", systemImage: "checkmark.circle")
            }
        }
        .sheet(isPresented: $showsSettings) { SettingsScreen(state: state) }
        // Signing out there counts what is not saved yet.
        .onChange(of: showsSettings) { _, isShown in if isShown { openTask.save?() } }
        .onChange(of: selection) { previous, selection in
            guard let selection else { return }
            guard selection != state.selection else {
                if previous == nil { state.resetSearch() }
                return
            }
            selectedTaskID = nil
            Task { await state.show(selection) }
        }
        // The list on screen can go away (deleted elsewhere, account removed);
        // `AppState` then moves to another one.
        .onChange(of: state.selection, initial: true) { followSelection() }
        .onChange(of: state.tasks) { followSelectedTask() }
        // A view can hide the open task, so `tasks` alone is not enough.
        .onChange(of: selectedTaskID.flatMap { state.openTask($0)?.task.id }) { followSelectedTask() }
        .onChange(of: sizeClass) { followSelection() }
        .onChange(of: state.taskLists, initial: true) {
            openRequested()
            openTappedReminder()
        }
        .onChange(of: reminderTaps.target) { openTappedReminder() }
    }

    private func followSelection() {
        guard sizeClass == .regular || selection != nil else { return }
        selection = state.selection
    }

    /// The open task got its real ID from Google, or is gone.
    private func followSelectedTask() {
        guard let id = selectedTaskID, state.selection != nil else { return }
        let currentID = state.openTask(id)?.task.id
        if currentID != id { selectedTaskID = currentID }
    }

    /// The task, in its own list. One that is done or gone by now opens just
    /// the list.
    private func openTappedReminder() {
        guard let target = reminderTaps.target, !state.taskLists.isEmpty else { return }
        reminderTaps.target = nil
        guard state.taskLists.contains(where: { $0.id == target.listID }) else { return }
        openTask.save?()
        showsSettings = false
        let list = Selection.list(target.listID)
        // At once from the saved tasks. `AppState` goes first, so that
        // following `selection` finds nothing to change.
        state.searchText = ""
        state.selectListWithoutRefresh(target.listID)
        selection = list
        selectedTaskID = state.openTask(target.taskID)?.task.id
        Task {
            await state.refreshTasks()
            // Not known until now, unless the user went elsewhere meanwhile.
            if selection == list, selectedTaskID == nil { selectedTaskID = state.openTask(target.taskID)?.task.id }
        }
    }

    private func openRequested() {
        guard let requested, !state.taskLists.isEmpty else { return }
        if case .list(let id) = requested, !state.taskLists.contains(where: { $0.id == id }) { return }
        self.requested = nil
        selection = requested
    }
}
