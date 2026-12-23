import SwiftUI

/// Sign-in, or the lists and tasks. Refreshes on launch and each time the app
/// comes back from the background.
struct RootView: View {
    let state: AppState
    let options: LaunchOptions
    let reminderTaps: ReminderTaps
    /// Runs each time the app comes on screen signed out.
    let checkSignIn: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var needsRefresh = true

    var body: some View {
        Group {
            if state.isSignedIn {
                MainView(state: state, options: options, reminderTaps: reminderTaps)
            } else {
                SignInView(state: state)
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .background {
                needsRefresh = true
                BackgroundRefresh.finishRecentWork()
                BackgroundRefresh.schedule(for: state)
            }
            if phase == .active, !state.isSignedIn { checkSignIn() }
            refreshIfNeeded()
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
    func refreshShownList() async {
        errorMessage = nil
        await Task { await refreshTasks() }.value
    }
}
