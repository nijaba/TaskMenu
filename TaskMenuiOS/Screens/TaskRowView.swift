import SwiftUI

/// Ticks a task without opening it.
struct TaskCheckbox: View {
    let task: TaskItem
    let toggle: () -> Void

    // Not a button: after one, the list takes a quick second tap for a tap on
    // the row, and the system styles fade the new circle in.
    var body: some View {
        Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
            .imageScale(.large)
            .foregroundStyle(task.isCompleted ? Color.accentColor : .secondary)
            .contentShape(.rect)
            .onTapGesture(perform: toggle)
            .accessibilityElement()
            .accessibilityLabel(task.isCompleted ? "Mark \(task.title) not done" : "Mark \(task.title) done")
            .accessibilityAddTraits(.isButton)
            // VoiceOver takes the filled checkmark for a selection.
            .accessibilityRemoveTraits([.isSelected, .isImage])
            .accessibilityAction(.default, toggle)
    }
}

/// Title, notes preview, due date and whether the change still has to sync.
struct TaskRowText: View {
    let task: TaskItem
    let showsNotes: Bool
    var formatsNotes = false
    let isPending: Bool
    /// In a saved view: the task's list, and its account when several mix.
    var listTag: String?
    var account: GoogleAccount?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(task.title)
                .strikethrough(task.isCompleted)
                .foregroundStyle(task.isCompleted ? .secondary : .primary)
            if showsNotes, let notes = notesPreview {
                Text(notes)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            // Side by side, or stacked where that is too wide.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { details }
                VStack(alignment: .leading, spacing: 3) { details }
            }
            .font(.footnote)
            if isPending {
                Label(PendingEditPresentation.pendingMarkerLabel, systemImage: PendingEditPresentation.pendingMarkerSymbol)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(task.isCompleted ? "Completed" : "")
    }

    private var notesPreview: AttributedString? {
        formatsNotes
            ? task.notes.flatMap(MarkdownText.preview)
            : taskNotesPreview(for: task).map { AttributedString($0) }
    }

    @ViewBuilder
    private var details: some View {
        if let due = DueLabel(task: task) {
            HStack(spacing: 4) {
                Image(systemName: "calendar").accessibilityHidden(true)
                Text(due.text)
            }
            .foregroundStyle(due.tone.color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(due.tone == .overdue ? "Overdue, \(due.text)" : "Due \(due.text)")
        }
        if let listTag {
            HStack(spacing: 4) {
                if let account { AccountIconImage(account: account) }
                Text(listTag).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("List: \(listTag)")
        }
    }
}

/// An account's icon in its color.
struct AccountIconImage: View {
    let account: GoogleAccount

    var body: some View {
        Image(systemName: AccountIcon.resolved(account.iconName))
            .foregroundStyle(account.colorHex.flatMap(Color.init(hex:)) ?? .secondary)
            .accessibilityHidden(true)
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
