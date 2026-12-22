import SwiftUI

/// Lists beside tasks on iPad; on iPhone the same split view collapses to the
/// lists screen, which pushes the tasks.
struct MainView: View {
    let state: AppState
    let options: LaunchOptions
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The highlighted list. Nil on iPhone while the lists screen shows.
    @State private var selection: String?
    @State private var showsSettings = false
    @State private var requestedListID: String?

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
        } detail: {
            if state.selectedList != nil {
                TaskListScreen(state: state)
            } else if state.isLoading || state.isShowingInitialTaskLoad {
                ProgressView()
            } else {
                ContentUnavailableView("No List Selected", systemImage: "list.bullet")
            }
        }
        .sheet(isPresented: $showsSettings) { SettingsScreen(state: state) }
        .onChange(of: selection) { _, listID in
            guard let listID, listID != state.selectedListId else { return }
            state.searchText = ""
            Task { await state.selectList(listID) }
        }
        // The list on screen can go away (deleted elsewhere, account removed);
        // `AppState` then moves to another one.
        .onChange(of: state.selectedListId, initial: true) { followSelectedList() }
        .onChange(of: sizeClass) { followSelectedList() }
        .onChange(of: state.taskLists, initial: true) { openRequestedList() }
    }

    private func followSelectedList() {
        guard sizeClass == .regular || selection != nil else { return }
        selection = state.selectedListId
    }

    private func openRequestedList() {
        guard let listID = requestedListID, state.taskLists.contains(where: { $0.id == listID }) else { return }
        requestedListID = nil
        selection = listID
    }
}
