import AppKit
import os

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
        if let dueDate = task.dueDate {
            isEnabled = true
            selection = dueDate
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

/// Built once (lazily, like every global) instead of per call: links are
/// detected twice per task-row render and on every keystroke in the notes
/// editor. `NSDataDetector` is immutable once created and safe to match with
/// from several threads at once (the SDK marks it `Sendable`), so one shared
/// instance needs no isolation.
private let taskLinkDetector = try? NSDataDetector(
    types: NSTextCheckingResult.CheckingType.link.rawValue
)

/// A web, mail or app link found in a task's title or notes. `range` is in
/// UTF-16 units, ready for `NSAttributedString`. `appName` names the app that
/// opens an app link (`claude://…` opens in Claude); nil for web and mail.
struct TaskTextLink: Equatable, Sendable {
    let range: NSRange
    let url: URL
    var appName: String? = nil
}

/// Which app links are clickable, and the app on this Mac that opens one.
/// Only the schemes in `allowedSchemes` are considered, because some apps act
/// on a link at once (join a call, run something) and macOS does not ask
/// first; one with no app to open it stays plain text, so a click never ends
/// in an error. Tests inject their own `appName`.
struct TaskAppLinkResolver: Sendable {
    static let allowedSchemes = [
        "claude", "slack", "zoommtg", "msteams", "notion", "obsidian",
        "things", "linear", "figma", "vscode", "message"
    ]

    /// The display name of the app that opens `url`, or nil when none does.
    let appName: @Sendable (URL) -> String?

    init(appName: @escaping @Sendable (URL) -> String?) {
        self.appName = appName
    }

    /// Asks Launch Services, once per scheme per launch: links are detected
    /// on every row render and every keystroke in the notes.
    static let system = TaskAppLinkResolver { url in
        guard let scheme = url.scheme?.lowercased() else { return nil }
        return systemAppNames.withLock { cache in
            if let cached = cache[scheme] { return cached }
            let name = NSWorkspace.shared.urlForApplication(toOpen: url).map {
                FileManager.default.displayName(atPath: $0.path)
                    .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
            }
            cache[scheme] = .some(name)
            return name
        }
    }

    private static let systemAppNames = OSAllocatedUnfairLock<[String: String?]>(initialState: [:])
}

/// Finds the links in task text that TaskMenu makes clickable: `http(s)://` and
/// `www.` addresses, email addresses (as `mailto:`), and app links whose scheme
/// is in `TaskAppLinkResolver.allowedSchemes` and that an app on this Mac
/// opens. `NSDataDetector` also reports bare domains, but titles such as
/// "Update README.md" would then turn into links, so a web match has to start
/// with a scheme or `www.`, and an app link with its own scheme. The text
/// itself is never changed.
func taskTextLinks(in text: String, appResolver: TaskAppLinkResolver = .system) -> [TaskTextLink] {
    guard text.contains(where: { $0 == "." || $0 == ":" || $0 == "@" }),
          let detector = taskLinkDetector
    else {
        return []
    }

    let nsText = text as NSString
    let matches = detector.matches(in: text, options: [], range: NSRange(location: 0, length: nsText.length))
    return matches.compactMap { match in
        guard let url = match.url, let scheme = url.scheme?.lowercased() else { return nil }
        let matchedText = nsText.substring(with: match.range).lowercased()
        switch scheme {
        case "http", "https":
            let isExplicit = matchedText.hasPrefix("http://")
                || matchedText.hasPrefix("https://")
                || matchedText.hasPrefix("www.")
            return isExplicit ? TaskTextLink(range: match.range, url: url) : nil
        case "mailto":
            return TaskTextLink(range: match.range, url: url)
        case _ where TaskAppLinkResolver.allowedSchemes.contains(scheme):
            guard matchedText.hasPrefix(scheme + ":"), let appName = appResolver.appName(url) else { return nil }
            return TaskTextLink(range: match.range, url: url, appName: appName)
        default:
            return nil
        }
    }
}
