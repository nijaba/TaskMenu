import SwiftUI

/// Lists, tasks and the open task side by side on iPad; on iPhone the same
/// split view collapses to the lists screen, which pushes the other two.
struct MainView: View {
    let state: AppState
    let options: LaunchOptions
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The highlighted list. Nil on iPhone while the lists screen shows.
    @State private var selection: String?
    @State private var selectedTaskID: String?
    @State private var showsSettings = false
    @State private var requestedListID: String?
    @State private var openTask = OpenTask()

    init(state: AppState, options: LaunchOptions) {
        self.state = state
        self.options = options
        _showsSettings = State(initialValue: options.opensSettings)
        _requestedListID = State(initialValue: options.listID)
    }

    var body: some View {
        NavigationSplitView {
            ListsScreen(
                state: state,
                selection: $selection,
                showsSettings: $showsSettings,
                // With no list to show, the task side has no status line.
                showsStatus: sizeClass != .regular || state.selectedList == nil
            )
        } content: {
            if state.selectedList != nil {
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
            if let listID = state.selectedListId, let selectedTaskID,
               let task = state.currentTask(selectedTaskID, inList: listID) {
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
        .onChange(of: selection) { _, listID in
            guard let listID, listID != state.selectedListId else { return }
            selectedTaskID = nil
            state.searchText = ""
            Task { await state.selectList(listID) }
        }
        // The list on screen can go away (deleted elsewhere, account removed);
        // `AppState` then moves to another one.
        .onChange(of: state.selectedListId, initial: true) { followSelectedList() }
        .onChange(of: state.tasks) { followSelectedTask() }
        .onChange(of: sizeClass) { followSelectedList() }
        .onChange(of: state.taskLists, initial: true) { openRequestedList() }
    }

    private func followSelectedList() {
        guard sizeClass == .regular || selection != nil else { return }
        selection = state.selectedListId
    }

    /// The open task got its real ID from Google, or is gone.
    private func followSelectedTask() {
        guard let id = selectedTaskID, let listID = state.selectedListId else { return }
        let currentID = state.currentTask(id, inList: listID)?.id
        if currentID != id { selectedTaskID = currentID }
    }

    private func openRequestedList() {
        guard let listID = requestedListID, state.taskLists.contains(where: { $0.id == listID }) else { return }
        requestedListID = nil
        selection = listID
    }
}
