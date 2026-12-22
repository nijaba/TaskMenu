import SwiftUI

/// The line at the bottom of both screens: an error, being offline, or when
/// the tasks last came from Google.
struct StatusFooter: View {
    let state: AppState

    var body: some View {
        Group {
            if let error = state.errorMessage {
                HStack(alignment: .firstTextBaseline) {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Spacer(minLength: 8)
                    Button("Dismiss", systemImage: "xmark") { state.errorMessage = nil }
                        .labelStyle(.iconOnly)
                }
            } else if let line = state.statusLine() {
                Text(line.text).foregroundStyle(.secondary)
            } else if !state.isDemoMode, let date = state.tasksUpdatedDate {
                TimelineView(.everyMinute) { _ in
                    // The timeline's own date is the last whole minute, which
                    // can be before `date`.
                    Text(updatedText(date, now: Date())).foregroundStyle(.secondary)
                }
            }
        }
        .font(.footnote)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}

/// Nothing to show because Google could not be reached.
struct CantLoadView: View {
    let title: LocalizedStringKey
    let retry: @MainActor () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.icloud")
        } description: {
            Text("Check your connection, then try again.")
        } actions: {
            Button("Try Again") { Task { await retry() } }
        }
    }
}
