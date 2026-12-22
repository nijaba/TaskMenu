import SwiftUI

/// One list's tasks, read-only.
struct TaskListScreen: View {
    @Bindable var state: AppState

    var body: some View {
        let rows = TaskRows(state: state)
        List {
            Section {
                ForEach(rows.active, id: \.task.id) { row($0) }
            } header: {
                if let account = accountName { Text(account).textCase(nil) }
            }
            if !rows.completed.isEmpty {
                Section("Completed · \(rows.completed.count)") {
                    ForEach(rows.completed, id: \.task.id) { row($0) }
                }
            }
        }
        .overlay { if rows.isEmpty { emptyState } }
        .refreshable { await state.refreshShownList() }
        .searchable(text: $state.searchText, prompt: "Search this list")
        .navigationTitle(state.selectedList?.title ?? "")
        .safeAreaInset(edge: .bottom) { StatusFooter(state: state) }
    }

    private var accountName: String? {
        state.paneAccount(state.primaryPane)?.displayName ?? state.accounts.first?.displayName
    }

    private func row(_ entry: TaskListTaskEntry) -> some View {
        TaskRowView(task: entry.task, showsNotes: state.notesPreviewEnabled)
            .padding(.leading, CGFloat(entry.indentLevel) * 28)
    }

    @ViewBuilder
    private var emptyState: some View {
        switch EmptyTaskList.reason(in: state) {
        case .loading:
            ProgressView()
        case .noSearchResults:
            ContentUnavailableView.search(text: state.searchText)
        case .noTasks:
            ContentUnavailableView("No Tasks", systemImage: "checkmark.circle")
        case .notLoaded:
            CantLoadView(title: "Can't Load This List") { await state.refreshShownList() }
        }
    }
}

struct TaskRowView: View {
    let task: TaskItem
    let showsNotes: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                .imageScale(.large)
                .foregroundStyle(task.isCompleted ? Color.accentColor : .secondary)
                .accessibilityLabel(task.isCompleted ? "Completed" : "Open")
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title)
                    .strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                if showsNotes, let notes = taskNotesPreview(for: task) {
                    Text(notes)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let due = DueLabel(task: task) {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar").accessibilityHidden(true)
                        Text(due.text)
                    }
                    .font(.footnote)
                    .foregroundStyle(due.tone.color)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(due.tone == .overdue ? "Overdue, \(due.text)" : "Due \(due.text)")
                }
            }
        }
        .accessibilityElement(children: .combine)
        // VoiceOver takes the filled checkmark for a selection.
        .accessibilityRemoveTraits(.isSelected)
    }
}

private extension DueLabel.Tone {
    var color: Color {
        switch self {
        case .overdue: .red
        case .today: .accentColor
        case .normal: .secondary
        }
    }
}
