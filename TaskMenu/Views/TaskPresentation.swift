import AppKit

/// Sizes of the notes preview under a task row's title.
enum TaskRowNotesPreviewLayout {
    /// A row without a preview, unchanged from before previews existed.
    static let baseRowHeight: CGFloat = 34
    /// One line of the 11.5 pt preview text.
    static let lineHeight: CGFloat = 14
    /// The preview tucks this far up under the title's line box so the two
    /// read as one block.
    static let titleOverlap: CGFloat = 3
    static let fontSize: CGFloat = 11.5

    static var font: NSFont { font(scale: 1) }

    /// The preview font at the window's text size.
    static func font(scale: CGFloat) -> NSFont { .systemFont(ofSize: fontSize * scale) }

    /// Preview lines the row shows: none without notes (or when `maxLines` is
    /// 0, previews off), otherwise as many as the text needs at
    /// `availableWidth`, capped at `maxLines`. Without a width it is
    /// `maxLines`. Completed tasks keep theirs, dimmed.
    @MainActor
    static func lineCount(
        for task: TaskItem,
        maxLines: Int,
        availableWidth: CGFloat? = nil,
        scale: CGFloat = 1,
        markdown: Bool = false
    ) -> Int {
        guard maxLines > 0, taskHasNotesPreview(task) else { return 0 }
        // With Markdown on, the preview is the marker-free text (#42), and
        // notes made only of markers (a rule, an empty code block) have none.
        let markdownPreview = markdown
            ? task.notes.flatMap { MarkdownNotesRenderer.preview($0, font: font(scale: scale), color: .secondaryLabelColor)?.string }
            : nil
        if markdown, markdownPreview == nil { return 0 }
        guard maxLines > 1, let availableWidth, availableWidth > 0,
              let preview = markdownPreview ?? taskNotesPreview(for: task)
        else { return maxLines }
        let font = font(scale: scale)
        let bounds = (preview as NSString).boundingRect(
            with: NSSize(width: availableWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let fontLineHeight = NSLayoutManager().defaultLineHeight(for: font)
        guard fontLineHeight > 0 else { return maxLines }
        let needed = Int((bounds.height / fontLineHeight).rounded(.up))
        return min(max(needed, 1), maxLines)
    }

    /// Width the preview text gets in a row at `indentLevel` of a list
    /// `rowWidth` wide: everything right of the completion circle.
    static func textWidth(
        rowWidth: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        scale: CGFloat = 1
    ) -> CGFloat {
        // Only the completion circle's slot grows with the text size.
        let leadingOffset = textLeadingOffset + completionSlotWidth * (scale - 1)
        return rowWidth - leadingInset - leadingOffset - trailingInset - textFieldPadding
    }

    /// The completion circle's slot inside `textLeadingOffset`.
    static let completionSlotWidth: CGFloat = 26

    /// The label's own inset on both sides of its text.
    static let textFieldPadding: CGFloat = 4

    /// Disclosure slot, its spacing, the completion circle and its spacing.
    static let textLeadingOffset: CGFloat = 18 + 4 + 26 + 9

    static func rowHeight(previewLines: Int, scale: CGFloat = 1) -> CGFloat {
        let base = (baseRowHeight * scale).rounded()
        guard previewLines > 0 else { return base }
        return (base + (CGFloat(previewLines) * lineHeight - titleOverlap) * scale).rounded()
    }
}

struct TaskDetailDueDateState {
    var isEnabled: Bool
    var selection: Date

    init(task: TaskItem, defaultDate: @autoclosure () -> Date = Date()) {
        self.init(date: task.dueDate, defaultDate: defaultDate())
    }

    init(date: Date?, defaultDate: @autoclosure () -> Date = Date()) {
        if let date {
            isEnabled = true
            selection = date
        } else {
            isEnabled = false
            selection = defaultDate()
        }
    }

    mutating func enable(defaultDate: @autoclosure () -> Date = Date()) {
        guard !isEnabled else { return }
        isEnabled = true
        selection = defaultDate()
    }

    mutating func clear() {
        isEnabled = false
    }

    func applying(to task: TaskItem) -> TaskItem {
        var updatedTask = task
        if isEnabled {
            updatedTask.dueDate = selection
        } else {
            updatedTask.clearDueDate()
        }
        return updatedTask
    }
}
