import SwiftUI

extension EnvironmentValues {
    /// The start of today. What names days reads it, so that it is drawn again
    /// when the day changes, even if no task did.
    @Entry var today = Calendar.current.startOfDay(for: Date())
}

/// Sign-in, or the lists and tasks. Refreshes on launch and each time the app
/// comes back from the background.
struct RootView: View {
    let state: AppState
    let options: LaunchOptions
    let openRequests: OpenRequests
    /// Runs each time the app comes on screen signed out.
    let checkSignIn: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var needsRefresh = true
    @State private var widgetChanges = 0

    var body: some View {
        Group {
            if state.isSignedIn {
                MainView(state: state, options: options, openRequests: openRequests)
            } else {
                SignInView(state: state)
            }
        }
        .environment(\.today, state.shownDay)
        .onOpenURL { openRequests.open($0) }
        // A task ticked in a widget, also under Notification Center, where the
        // app is only inactive. Counted, because a long task like this one
        // doesn't see `scenePhase` change.
        .task { for await _ in TaskWidgetChangeSignal().changes() { widgetChanges += 1 } }
        .onChange(of: widgetChanges) {
            needsRefresh = true
            if scenePhase == .active { state.importWidgetCompletions() }
            refreshIfNeeded()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .background {
                needsRefresh = true
                BackgroundRefresh.finishRecentWork()
                BackgroundRefresh.schedule(for: state)
            }
            if phase == .active {
                state.updateViewsForNewDay()
                if !state.isSignedIn { checkSignIn() }
                // Ticked in a widget without a connection: done here at once,
                // and the refresh sends it.
                if state.importWidgetCompletions() { needsRefresh = true }
            }
            refreshIfNeeded()
        }
        // Midnight, or another time zone: Today has other tasks now.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            state.updateViewsForNewDay()
        }
        // A load the background interrupted may still be ending on return.
        .onChange(of: state.isLoading) { refreshIfNeeded() }
    }

    private func refreshIfNeeded() {
        guard needsRefresh, scenePhase == .active, !state.isLoading else { return }
        needsRefresh = false
        Task { await state.refreshEverything() }
    }
}

extension AppState {
    /// The lists, the list on screen and the counts. Runs in a task of its
    /// own: SwiftUI cancels a pull to refresh when the view redraws, and the
    /// canceled request would show up as an error.
    func refreshEverything() async {
        guard isSignedIn, !isLoading else { return }
        errorMessage = nil
        await Task {
            await loadTaskLists()
            // The email lookup can fail at sign-in. Add Account waits for it.
            await refreshGoogleAccountProfileIfNeeded()
        }.value
    }

    /// Only the list on screen.
    func refreshShownList(in pane: TaskListPane) async {
        errorMessage = nil
        await Task { await refreshTasks(in: pane) }.value
    }
}
