import SwiftUI

/// The line at the bottom of the screens: an error, changes waiting to sync,
/// being offline, or when the tasks last came from Google.
struct StatusFooter: View {
    let state: AppState
    @State private var conflict: PendingEditConflict?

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
                HStack {
                    Text(line.text).foregroundStyle(.secondary)
                    switch line.action {
                    case .review: Button("Review") { conflict = state.pendingEditConflicts.first }
                    case .cancelSignOut: Button("Cancel") { state.cancelPendingSignOut() }
                    case nil: EmptyView()
                    }
                }
            } else if !state.isDemoMode, let date = state.tasksUpdatedDate {
                TimelineView(.everyMinute) { _ in
                    // The timeline's own date is the last whole minute, which
                    // can be before `date`.
                    Text(updatedText(date, now: Date())).foregroundStyle(.secondary)
                }
            }
        }
        .font(.footnote)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .holdsLayout(while: conflict != nil)
        .modifier(ConflictReview(state: state, conflict: $conflict))
    }
}

/// Asks what to do with a change that clashes with one made elsewhere, then
/// goes on to the next.
private struct ConflictReview: ViewModifier {
    let state: AppState
    @Binding var conflict: PendingEditConflict?

    func body(content: Content) -> some View {
        let alert = conflict.map {
            PendingEditPresentation.conflictAlert(for: $0, accountEmail: state.accountEmail(for: $0))
        }
        content.alert(
            alert?.messageText ?? "",
            isPresented: Binding { conflict != nil } set: { if !$0 { conflict = nil } },
            presenting: conflict
        ) { conflict in
            if let keepMine = alert?.keepMineTitle {
                Button(keepMine) { resolve(conflict, keepingMine: true) }
            }
            Button(alert?.keepGooglesTitle ?? "") { resolve(conflict, keepingMine: false) }
            Button(alert?.laterTitle ?? "", role: .cancel) {}
        } message: { _ in
            Text(alert?.informativeText ?? "")
        }
    }

    private func resolve(_ resolved: PendingEditConflict, keepingMine: Bool) {
        Task {
            await state.resolveConflict(resolved.id, keepingMine: keepingMine)
            // Still first when keeping it failed: don't ask the same again.
            if let next = state.pendingEditConflicts.first, next.id != resolved.id { conflict = next }
        }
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
