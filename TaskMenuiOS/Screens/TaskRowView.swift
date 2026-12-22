import SwiftUI

/// Ticks a task without opening it.
struct TaskCheckbox: View {
    let state: AppState
    let task: TaskItem

    var body: some View {
        Button {
            Task { await state.toggleTask(task) }
        } label: {
            Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                .imageScale(.large)
                .foregroundStyle(task.isCompleted ? Color.accentColor : .secondary)
                .contentShape(.rect)
        }
        // Without a style of its own, a tap anywhere in the row would press it.
        .buttonStyle(.borderless)
        .accessibilityLabel(task.isCompleted ? "Mark \(task.title) not done" : "Mark \(task.title) done")
        // VoiceOver takes the filled checkmark for a selection.
        .accessibilityRemoveTraits(.isSelected)
    }
}

/// Title, notes preview, due date and whether the change still has to sync.
struct TaskRowText: View {
    let task: TaskItem
    let showsNotes: Bool
    let isPending: Bool

    var body: some View {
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
            if isPending {
                Label(PendingEditPresentation.pendingMarkerLabel, systemImage: PendingEditPresentation.pendingMarkerSymbol)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(task.isCompleted ? "Completed" : "")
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
