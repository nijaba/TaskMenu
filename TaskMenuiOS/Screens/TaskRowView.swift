import SwiftUI

/// The Mac's task row (`TaskListRowLayout`), at the size of iOS text.
enum TaskRowMetrics {
    static let foldSlot: CGFloat = 18
    /// Puts a subtask's circle under the start of its parent's title.
    static let indent: CGFloat = 26
    static let insets = EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 16)
}

/// Ticks a task without opening it.
struct TaskCheckbox: View {
    let task: TaskItem
    var isSubtask = false
    let toggle: () -> Void
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 23
    @ScaledMetric(relativeTo: .body) private var subtaskSize: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 28

    // Not a button: after one, the list takes a quick second tap for a tap on
    // the row, and the system styles fade the new circle in.
    var body: some View {
        Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
            .font(.system(size: isSubtask ? subtaskSize : size))
            .foregroundStyle(task.isCompleted ? Color.accentColor : .secondary)
            .frame(width: width)
            // The row is lower than a finger: the space around counts too.
            .padding(.vertical, 8)
            .contentShape(.rect)
            .onTapGesture(perform: toggle)
            .padding(.vertical, -8)
            // On the middle of the title's first line, as on the Mac.
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 6 }
            .accessibilityElement()
            .accessibilityLabel(task.isCompleted ? "Mark \(task.title) not done" : "Mark \(task.title) done")
            .accessibilityAddTraits(.isButton)
            // VoiceOver takes the filled checkmark for a selection.
            .accessibilityRemoveTraits([.isSelected, .isImage])
            .accessibilityAction(.default, toggle)
    }
}

/// In place of the circle while several tasks are selected.
struct SelectionMark: View {
    let isSelected: Bool
    var isSubtask = false
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 23
    @ScaledMetric(relativeTo: .body) private var subtaskSize: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 28

    var body: some View {
        // Filled in blue only when selected, also for a completed task.
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle.dotted")
            .font(.system(size: isSubtask ? subtaskSize : size))
            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
            .frame(width: width)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 6 }
            .accessibilityHidden(true)
    }
}

/// The arrow that folds the subtasks of a task; an empty slot of the same
/// width, with `isFolded` nil, before a task without any.
struct FoldButton: View {
    let isFolded: Bool?
    let title: String
    let toggle: () -> Void

    var body: some View {
        if let isFolded {
            FoldChevron(isFolded: isFolded)
                .foregroundStyle(.secondary)
                .padding(.vertical, 12)
                .contentShape(.rect)
                .onTapGesture(perform: toggle)
                .padding(.vertical, -12)
                .accessibilityElement()
                .accessibilityLabel(isFolded ? "Expand subtasks of \(title)" : "Collapse subtasks of \(title)")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, toggle)
        } else {
            Color.clear.frame(width: TaskRowMetrics.foldSlot, height: 1).accessibilityHidden(true)
        }
    }
}

struct FoldChevron: View {
    let isFolded: Bool

    var body: some View {
        Image(systemName: isFolded ? "chevron.right" : "chevron.down")
            .font(.caption.weight(.semibold))
            .frame(width: TaskRowMetrics.foldSlot)
            .accessibilityHidden(true)
    }
}

/// The title with the list and the date at its right, then the notes preview.
struct TaskRowText: View {
    let task: TaskItem
    let showsNotes: Bool
    var formatsNotes = false
    /// Whether a tap on an address in the title opens it. Not inside a button,
    /// which takes every tap.
    var linksTitle = false
    let isPending: Bool
    /// In a saved view: the task's list, and its account when several mix.
    var listTag: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var widthClass

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            // Very large text needs the whole width for the title.
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            layout {
                (linksTitle ? Text(TaskLinks.linked(task.title)) : Text(task.title))
                    .strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if listTag != nil || dates != nil || isPending {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { details }
                        .font(.footnote)
                        .layoutPriority(1)
                }
            }
            if showsNotes, let notes = notesPreview {
                Text(notes)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(task.isCompleted ? "Completed" : "")
    }

    private var dates: TaskRowDateLabel? { TaskRowDateLabel(row: task) }

    private var notesPreview: AttributedString? {
        formatsNotes
            ? task.notes.flatMap(MarkdownText.preview)
            : taskNotesPreview(for: task).map { AttributedString($0) }
    }

    @ViewBuilder
    private var details: some View {
        if let listTag {
            WidthLimit(width: typeSize.isAccessibilitySize ? .infinity : widthClass == .regular ? 160 : 72) {
                Text(listTag).foregroundStyle(.secondary).lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("List: \(listTag)")
        }
        if let dates {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let flagTone = dates.flagTone {
                    Image(systemName: "flag.fill").imageScale(.small).foregroundStyle(flagTone.color)
                }
                Text(dates.text).foregroundStyle(dates.tone.color)
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(dates.spoken)
        }
        if isPending {
            Image(systemName: PendingEditPresentation.pendingMarkerSymbol)
                .foregroundStyle(.tertiary)
                .accessibilityLabel(PendingEditPresentation.pendingMarkerLabel)
        }
    }
}

/// As wide as its content, up to `width`. A frame would always take it all.
private struct WidthLimit: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let ideal = content.sizeThatFits(.unspecified).width
        return content.sizeThatFits(ProposedViewSize(width: min(ideal, width, proposal.width ?? .infinity), height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// An account's icon in its color.
struct AccountIconImage: View {
    let account: AccountSummary

    var body: some View {
        Image(systemName: AccountIcon.resolved(account.iconName))
            .foregroundStyle(account.colorHex.flatMap(Color.init(hex:)) ?? .secondary)
            .accessibilityHidden(true)
    }
}

extension TaskRowDateLabel {
    /// As on the Mac, but a completed task is not overdue.
    init?(row task: TaskItem, now: Date = Date()) {
        self.init(task: task, now: now)
        if task.isCompleted { tone = .normal }
    }

    /// For VoiceOver: both dates in full when there is a deadline.
    var spoken: String {
        if let fullDescription { return fullDescription.replacingOccurrences(of: "\n", with: ", ") }
        return tone == .overdue ? "Overdue, \(text)" : "Scheduled \(text)"
    }
}

private extension TaskRowDateLabel.Tone {
    var color: Color {
        switch self {
        case .normal: .secondary
        case .dueToday: .accentColor
        // System orange is too pale for small text on a light background.
        case .deadlineSoon: Color(uiColor: UIColor {
            $0.userInterfaceStyle == .dark ? .systemOrange : UIColor(red: 0.72, green: 0.35, blue: 0, alpha: 1)
        })
        case .overdue: .red
        }
    }
}

extension View {
    /// A second line under the title in the bar, where iOS has one.
    @ViewBuilder
    func barSubtitle(_ subtitle: String?) -> some View {
        if #available(iOS 26, *) { navigationSubtitle(subtitle ?? "") } else { self }
    }
}
