import SwiftUI
import WidgetKit

/// Pure rendering of one `TaskListWidgetEntry`: it reads only `entry` and
/// builds `Link`s (from `TaskWidgetDeepLink.url(forListID:)`) and
/// `Toggle(isOn:intent:)`s (backed by `CompleteTaskIntent`) — no file, Keychain,
/// or network access anywhere in this file. In a saved view's widget each
/// circle completes the task in its own list, and a tap anywhere else opens
/// TaskMenu on the view (`TaskWidgetDeepLink.url(forViewID:)`). On iOS each
/// task opens itself, and the Lock Screen sizes are `LockScreenWidgetView`.
/// The wide Extra Large shows one list in two columns, or two lists or views
/// side by side (`TaskListWidgetEntry.secondContent`), where a tap on empty
/// space opens the list or view on that side. Every font is a `scaledFont`,
/// which follows Text Size; the Lock Screen sizes don't have that setting.
struct TaskListWidgetView: View {
    let entry: TaskListWidgetEntry

    /// Where a tap outside every link goes.
    private var widgetURL: URL? {
        let viewURL = entry.content.viewID.flatMap(TaskWidgetDeepLink.url(forViewID:))
        #if os(macOS)
        return viewURL
        #else
        // The small and the Lock Screen sizes have no links inside.
        return viewURL ?? entry.content.listID.flatMap(TaskWidgetDeepLink.url(forListID:))
        #endif
    }

    var body: some View {
        #if os(iOS)
        // Hidden on a locked device when the user turned off showing data there.
        Group {
            switch entry.family {
            case .accessoryInline, .accessoryCircular, .accessoryRectangular:
                LockScreenWidgetView(content: entry.content, family: entry.family)
                    .widgetURL(widgetURL)
                    .containerBackground(for: .widget) {}
            default:
                homeScreen
            }
        }
        .privacySensitive()
        #else
        homeScreen
        #endif
    }

    /// None in the medium size on iOS, where it would cost the third task.
    private var verticalPadding: CGFloat {
        #if os(iOS)
        entry.family == .systemMedium ? 0 : 2
        #else
        2
        #endif
    }

    private var homeScreen: some View {
        HStack(alignment: .top, spacing: TaskListPane.columnSpacing) {
            TaskListPane(content: entry.content, family: entry.family, isPaired: entry.secondContent != nil)
            if let second = entry.secondContent {
                TaskListPane(content: second, family: entry.family, isPaired: true)
            }
        }
        .padding(.vertical, verticalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .textSize(entry.textSize)
        .widgetURL(widgetURL)
        .containerBackground(for: .widget) {
            #if os(macOS)
            Color(nsColor: .windowBackgroundColor)
            #else
            Color(uiColor: .systemBackground)
            #endif
        }
    }
}

/// One list or saved view: its header, its tasks and what is left out. It
/// fills the widget, or half of the wide Extra Large when `isPaired`.
private struct TaskListPane: View {
    static let columnSpacing: CGFloat = 24

    let content: TaskWidgetEntryContent
    let family: WidgetFamily
    let isPaired: Bool
    @Environment(\.widgetTextScale) private var textScale

    private var isView: Bool { content.viewID != nil }

    /// A list's link, for its header, rows and footer. Nil for a view that
    /// has the widget to itself: there the widget around the circles is one
    /// tap target instead.
    private var deepLinkURL: URL? {
        if isView {
            return isPaired ? content.viewID.flatMap(TaskWidgetDeepLink.url(forViewID:)) : nil
        }
        return content.listID.flatMap(TaskWidgetDeepLink.url(forListID:))
    }

    /// Room for a finger, where the size has it.
    private var rowSpacing: CGFloat {
        #if os(macOS)
        4
        #else
        switch family {
        case .systemSmall: 4
        // Three tasks with their lists just fit on an iPhone 18 Pro, with
        // `verticalPadding`.
        case .systemMedium: 2
        default: 8
        }
        #endif
    }

    /// "+N more". The medium size on iOS has the count in its header, and
    /// the line would take the place of a task.
    private var showsRemainder: Bool {
        #if os(macOS)
        true
        #else
        family != .systemMedium
        #endif
    }

    private var headerCount: Int? {
        #if os(macOS)
        content.taskCount
        #else
        content.openTaskCount
        #endif
    }

    /// Whether a row has a second line: its date on the Mac, its list on iOS.
    private func isTall(_ row: TaskWidgetProjectedRow) -> Bool {
        #if os(macOS)
        row.dueTreatment != .undated
        #else
        family != .systemSmall && row.listName != nil
        #endif
    }

    private func rowURL(_ row: TaskWidgetProjectedRow) -> URL? {
        #if os(macOS)
        return deepLinkURL
        #else
        let source = content.viewID.map(TaskWidgetSource.view) ?? content.listID.map(TaskWidgetSource.list)
        return source.flatMap { TaskWidgetDeepLink.url(forTaskID: row.task.id, in: $0) }
        #endif
    }

    /// iOS ends the extension above about 30 MB.
    private var isMemoryLimited: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }

    /// The layouts to measure in `height`, from the most rows to none.
    private func arrangements(height: CGFloat) -> [TaskWidgetArrangement] {
        TaskWidgetArrangements.candidates(
            rows: shownRows,
            remainderCount: content.projection?.remainderCount ?? 0,
            showsLastUpdated: showsLastUpdated,
            allowsTwoColumns: family == .systemExtraLarge && !isPaired,
            rowSpacing: rowSpacing,
            height: height,
            showsRemainder: showsRemainder,
            textScale: textScale,
            isMemoryLimited: isMemoryLimited,
            isTall: isTall
        )
    }

    var body: some View {
        GeometryReader { geometry in
            ViewThatFits(in: .vertical) {
                // Complete layouts, with due dates and the remainder footer: the
                // heights they were picked by are only estimates. Keep them few,
                // see `TaskWidgetArrangements`.
                ForEach(arrangements(height: geometry.size.height), id: \.self) { arrangement in
                    VStack(alignment: .leading, spacing: 6) {
                        header
                        if let firstCount = arrangement.firstColumnCount, let projection = content.projection {
                            HStack(alignment: .top, spacing: Self.columnSpacing) {
                                rows(projection.rows.prefix(firstCount))
                                    .frame(maxWidth: .infinity, alignment: .topLeading)
                                VStack(alignment: .leading, spacing: 6) {
                                    rows(projection.rows.prefix(arrangement.visibleCount).dropFirst(firstCount))
                                    footer(hiddenRows: rowCount - arrangement.visibleCount)
                                }
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                            }
                        } else {
                            statusContent(visibleCount: arrangement.visibleCount)
                            #if os(iOS)
                            // One view, and none without a footer: the space
                            // around the spacer would cost a task.
                            if !arrangement.hidesFooter, hasFooter(hiddenRows: rowCount - arrangement.visibleCount) {
                                VStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    footer(hiddenRows: rowCount - arrangement.visibleCount)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            #else
                            if !arrangement.hidesFooter {
                                footer(hiddenRows: rowCount - arrangement.visibleCount)
                            }
                            #endif
                        }
                    }
                    #if os(macOS)
                    .fixedSize(horizontal: false, vertical: true)
                    #endif
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            // The widget has one link for a tap outside every other, so
            // beside another list the empty space needs its own.
            if isPaired, let deepLinkURL {
                Link(destination: deepLinkURL) { Color.clear.contentShape(.rect) }
                    .accessibilityHidden(true)
            }
        }
    }

    private var shownRows: [TaskWidgetProjectedRow] {
        switch content.status {
        case .live, .stale: content.projection?.rows ?? []
        default: []
        }
    }

    private var rowCount: Int { shownRows.count }

    private var showsLastUpdated: Bool {
        if case .stale = content.status { return family != .systemSmall }
        return false
    }

    // MARK: Header — always a Link to the configured list when known.

    @ViewBuilder
    private var header: some View {
        let title = content.listTitle ?? "TaskMenu"
        if let deepLinkURL {
            Link(destination: deepLinkURL) {
                headerLabel(title)
            }
            .accessibilityLabel("Open \(title) in TaskMenu")
        } else {
            headerLabel(title)
        }
    }

    #if os(iOS)
    /// A view's name has the color of its tile in the app.
    private func headerLabel(_ title: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            // With two or more accounts, whose list this is.
            if !isView, let look = content.accountLook, let rgb = look.rgb {
                Image(systemName: look.iconName)
                    .foregroundStyle(Color(red: rgb.red, green: rgb.green, blue: rgb.blue))
                    .accessibilityHidden(true)
            }
            Text(title)
                .foregroundStyle(content.fixedView?.color ?? .primary)
                .widgetAccentable()
            Spacer(minLength: 0)
            if let count = headerCount {
                Text("\(count)")
                    .foregroundStyle(.primary)
                    .accessibilityLabel(count == 1 ? "1 task" : "\(count) tasks")
            }
        }
        .scaledFont(16, weight: .bold)
        .lineLimit(1)
    }
    #else
    /// With two or more accounts, the list's account icon in its color
    /// takes the checklist icon's place.
    private func headerLabel(_ title: String) -> some View {
        Label {
            HStack(spacing: 6) {
                Text(title)
                    .lineLimit(1)
                if let count = headerCount {
                    Text("\(count)")
                        .scaledFont(13, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(count == 1 ? "1 task" : "\(count) tasks")
                }
            }
        } icon: {
            if isView {
                Image(systemName: content.fixedView?.symbolName ?? "rectangle.stack")
            } else if let look = content.accountLook, let rgb = look.rgb {
                Image(systemName: look.iconName)
                    .foregroundStyle(Color(red: rgb.red, green: rgb.green, blue: rgb.blue))
            } else {
                Image(systemName: "checklist")
            }
        }
        .scaledFont(16, weight: .bold)
        .lineLimit(1)
    }
    #endif

    // MARK: Body by status

    @ViewBuilder
    private func statusContent(visibleCount: Int) -> some View {
        switch content.status {
        case .signedOut:
            messageBody(systemImage: "person.crop.circle.badge.exclamationmark", text: "Open TaskMenu to sign in")
        case .viewDeleted:
            VStack(alignment: .leading, spacing: 2) {
                messageBody(systemImage: "rectangle.stack", text: "This view was deleted")
                Text("Edit the widget to choose what it shows.")
                    .scaledFont(12)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .environment(\.widgetTextScale, messageScale)
        case .accountRemoved:
            messageBody(systemImage: "person.crop.circle.badge.xmark", text: "Account removed — edit widget")
        case .listUnavailable:
            messageBody(systemImage: "exclamationmark.triangle", text: "List unavailable — open TaskMenu")
        case .noCache:
            messageBody(systemImage: "tray", text: "Open TaskMenu to load this list")
        case .live, .stale:
            if let projection = content.projection {
                if projection.rows.isEmpty {
                    messageBody(systemImage: "checkmark.circle", text: content.fixedView == nil ? "No open tasks — nice work" : content.emptyMessage)
                } else {
                    rows(projection.rows.prefix(visibleCount))
                }
            } else {
                messageBody(systemImage: "tray", text: "Open TaskMenu to load this list")
            }
        }
    }

    /// The small size has no room for a whole sentence in Extra Large: Large there.
    private var messageScale: Double {
        family == .systemSmall ? min(textScale, 21.0 / 17) : textScale
    }

    private func messageBody(systemImage: String, text: String) -> some View {
        Group {
            if let deepLinkURL {
                Link(destination: deepLinkURL) {
                    Label(text, systemImage: systemImage)
                        .scaledFont(14)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .accessibilityLabel(text)
            } else {
                Label(text, systemImage: systemImage)
                    .scaledFont(14)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .environment(\.widgetTextScale, messageScale)
    }

    private func rows(_ rows: ArraySlice<TaskWidgetProjectedRow>) -> some View {
        VStack(alignment: .leading, spacing: rowSpacing) {
            ForEach(rows) { row in
                #if os(macOS)
                TaskListWidgetRowView(
                    row: row, completion: content.completionTarget(for: row), deepLinkURL: rowURL(row)
                )
                #else
                TaskListWidgetRowView(
                    row: row, completion: content.completionTarget(for: row), deepLinkURL: rowURL(row),
                    showsDetails: family != .systemSmall, isInToday: content.fixedView == .today
                )
                #endif
            }
        }
    }

    // MARK: Footer — "Last updated" (medium/large only) and "+N more".

    private func hasFooter(hiddenRows: Int) -> Bool {
        showsLastUpdated || (showsRemainder && (content.projection?.remainderCount ?? 0) + hiddenRows > 0)
    }

    @ViewBuilder
    private func footer(hiddenRows: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if family != .systemSmall, case .stale(let lastUpdated) = content.status {
                lastUpdatedText(lastUpdated)
            }
            let remainder = (content.projection?.remainderCount ?? 0) + hiddenRows
            if showsRemainder, remainder > 0 {
                if let deepLinkURL {
                    Link(destination: deepLinkURL) {
                        Text("+\(remainder) more")
                            .scaledFont(12)
                    }
                    #if os(iOS)
                    .foregroundStyle(.secondary)
                    #endif
                    .accessibilityLabel("View \(remainder) more tasks in \(content.listTitle ?? "this list") in TaskMenu")
                } else {
                    Text("+\(remainder) more")
                        .scaledFont(12)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func lastUpdatedText(_ date: Date?) -> some View {
        Group {
            if let date {
                #if os(macOS)
                Text("Last updated ") + Text(date, style: .relative)
                #else
                Text("Updated \(Text(date, style: .relative)) ago")
                #endif
            } else {
                Text("Offline")
            }
        }
        .scaledFont(12)
        .foregroundStyle(.secondary)
    }
}

/// The completion control of a row: owns only its own hit region.
private struct CompletionToggle: View {
    let task: TaskWidgetTaskSnapshot
    let completion: (listID: String, accountID: String?)

    var body: some View {
        // A toggle, not a button: the system draws it on as soon as
        // it is tapped, while the intent still runs. Always off here,
        // since the next entry no longer has the task.
        Toggle(isOn: false, intent: CompleteTaskIntent(
            listID: completion.listID, taskID: task.id, taskTitle: task.title, accountID: completion.accountID
        )) {
            Text("Complete \(task.title)")
        }
        .toggleStyle(CompletionCircleStyle())
        .accessibilityLabel("Complete \(task.title)")
    }
}

#if os(iOS)
/// One task row: the completion circle, the title with its list beneath in a
/// view, and its date at the end. The small size has the title alone.
private struct TaskListWidgetRowView: View {
    let row: TaskWidgetProjectedRow
    let completion: (listID: String, accountID: String?)?
    let deepLinkURL: URL?
    let showsDetails: Bool
    /// Today says so itself: only a day that has passed is worth a word.
    let isInToday: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if let completion { CompletionToggle(task: row.task, completion: completion) }
            if let deepLinkURL {
                Link(destination: deepLinkURL) { text }
                    .foregroundStyle(.primary)
                    .accessibilityLabel([row.task.title, dateText, row.listName].compactMap { $0 }.joined(separator: ", "))
            } else {
                text
            }
        }
        .padding(.leading, row.isSubtask ? 24 : 0)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.task.title).scaledFont(14)
                Spacer(minLength: 0)
                if showsDetails, let dateText {
                    Text(dateText)
                        .scaledFont(12)
                        .foregroundStyle(dateColor)
                        .layoutPriority(1)
                }
            }
            if showsDetails, let listName = row.listName {
                Text(listName).scaledFont(12).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .contentShape(.rect)
    }

    private var dateText: String? {
        isInToday && row.dueTreatment == .dueToday ? nil : row.shortDateText()
    }

    private var dateColor: Color {
        switch row.dueTreatment {
        case .overdue: .red
        case .dueToday: .blue
        case .dueTomorrow, .dated, .undated: .secondary
        }
    }
}
#else
/// One task row: a leading `Toggle(isOn:intent:)` completion control that owns
/// only its own hit region (never the whole row), and a `Link` over the task
/// text/due badge. In a saved view's widget on the Mac the text has no link of its own,
/// and the row ends with the task's account icon when the view spans accounts.
private struct TaskListWidgetRowView: View {
    let row: TaskWidgetProjectedRow
    let completion: (listID: String, accountID: String?)?
    let deepLinkURL: URL?

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            if let completion {
                CompletionToggle(task: row.task, completion: completion)
            }

            textContent

            if let look = row.accountLook, let rgb = look.rgb {
                Spacer(minLength: 4)
                Image(systemName: look.iconName)
                    .scaledFont(12)
                    .foregroundStyle(Color(red: rgb.red, green: rgb.green, blue: rgb.blue))
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, row.isSubtask ? 14 : 0)
    }

    @ViewBuilder
    private var textContent: some View {
        let rowText = VStack(alignment: .leading, spacing: 1) {
            Text(row.task.title)
                .scaledFont(14)
                .lineLimit(1)
                .truncationMode(.tail)
            if let dueText {
                Text(dueText)
                    .scaledFont(12)
                    .foregroundStyle(dueColor)
                    .lineLimit(1)
            }
        }

        if let deepLinkURL {
            Link(destination: deepLinkURL) { rowText }
                .accessibilityLabel(dueText.map { "\(row.task.title), \($0)" } ?? row.task.title)
        } else {
            rowText
        }
    }

    private var dueText: String? { row.dueTreatment.text }

    private var dueColor: Color {
        switch row.dueTreatment {
        case .overdue: .red
        case .dueToday: .orange
        case .dueTomorrow: .yellow
        case .dated, .undated: .secondary
        }
    }
}
#endif

extension TaskWidgetDueTreatment {
    var text: String? {
        switch self {
        case .undated: nil
        case .overdue: "Overdue"
        case .dueToday: "Today"
        case .dueTomorrow: "Tomorrow"
        case .dated(let date): DateFormatting.displayString(date)
        }
    }
}

/// The completion circle, filled with a tick when on, as in TaskMenu's lists.
private struct CompletionCircleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Image(systemName: configuration.isOn ? "checkmark.circle.fill" : "circle")
            .scaledFont(18)
            .foregroundStyle(configuration.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            #if os(macOS)
            .contentShape(Circle())
            #else
            // A bigger target for a finger, in the same place.
            .padding(7)
            .contentShape(.rect)
            .padding(-7)
            #endif
    }
}

// MARK: - Previews

#if DEBUG
/// Fixture builders for previews only — never used by production code.
/// Required states per `implementation-spec.md`: signed-out, empty,
/// offline-cache, overdue, subtasks, and truncated, across all three
/// families, plus list-unavailable and no-cache for completeness.
private enum WidgetPreviewFixture {
    static let listID = "preview-list"
    static let listTitle = "Personal"

    private static func rowBudget(for family: WidgetFamily) -> Int {
        TaskListWidgetProvider.rowBudget(for: family)
    }

    static func signedOut(_ family: WidgetFamily) -> TaskListWidgetEntry {
        TaskListWidgetEntry(date: .now, family: family, content: TaskWidgetEntryContent(
            status: .signedOut, listID: listID, listTitle: listTitle, sortOrder: .myOrder, projection: nil
        ))
    }

    static func listUnavailable(_ family: WidgetFamily) -> TaskListWidgetEntry {
        TaskListWidgetEntry(date: .now, family: family, content: TaskWidgetEntryContent(
            status: .listUnavailable, listID: listID, listTitle: listTitle, sortOrder: .myOrder, projection: nil
        ))
    }

    static func noCache(_ family: WidgetFamily) -> TaskListWidgetEntry {
        TaskListWidgetEntry(date: .now, family: family, content: TaskWidgetEntryContent(
            status: .noCache, listID: listID, listTitle: listTitle, sortOrder: .myOrder, projection: nil
        ))
    }

    static func empty(_ family: WidgetFamily) -> TaskListWidgetEntry {
        TaskListWidgetEntry(date: .now, family: family, content: TaskWidgetEntryContent(
            status: .live, listID: listID, listTitle: listTitle, sortOrder: .myOrder,
            projection: TaskWidgetProjectedList(rows: [], remainderCount: 0)
        ))
    }

    static func offlineCache(_ family: WidgetFamily) -> TaskListWidgetEntry {
        let tasks = [
            TaskWidgetTaskSnapshot(id: "1", title: "Renew passport", position: "1"),
            TaskWidgetTaskSnapshot(id: "2", title: "Email the landlord", position: "2"),
        ]
        let projection = TaskWidgetProjection.project(tasks: tasks, sortOrder: .myOrder, rowBudget: rowBudget(for: family))
        return TaskListWidgetEntry(date: .now, family: family, content: TaskWidgetEntryContent(
            status: .stale(lastUpdated: Date().addingTimeInterval(-3 * 3600)),
            listID: listID, listTitle: listTitle, sortOrder: .myOrder, projection: projection
        ))
    }

    static func overdue(_ family: WidgetFamily) -> TaskListWidgetEntry {
        let now = Date()
        let calendar = Calendar.current
        func due(_ dayOffset: Int) -> String {
            DateFormatting.formatGoogleTaskDueDate(calendar.date(byAdding: .day, value: dayOffset, to: now)!, calendar: calendar)
        }
        let tasks = [
            TaskWidgetTaskSnapshot(id: "1", title: "Submit expense report", due: due(-3), position: "1"),
            TaskWidgetTaskSnapshot(id: "2", title: "Call the plumber", due: due(0), position: "2"),
            TaskWidgetTaskSnapshot(id: "3", title: "Plan weekend trip", due: due(1), position: "3"),
        ]
        let projection = TaskWidgetProjection.project(tasks: tasks, sortOrder: .dueDate, rowBudget: rowBudget(for: family), now: now, calendar: calendar)
        return TaskListWidgetEntry(date: .now, family: family, content: TaskWidgetEntryContent(
            status: .live, listID: listID, listTitle: listTitle, sortOrder: .dueDate, projection: projection
        ))
    }

    static func subtasks(_ family: WidgetFamily) -> TaskListWidgetEntry {
        let tasks = [
            TaskWidgetTaskSnapshot(id: "1", title: "Plan the offsite", position: "1"),
            TaskWidgetTaskSnapshot(id: "1a", title: "Book the venue", parent: "1", position: "1"),
            TaskWidgetTaskSnapshot(id: "1b", title: "Send calendar invites", parent: "1", position: "2"),
            TaskWidgetTaskSnapshot(id: "2", title: "Review Q3 budget", position: "2"),
        ]
        let projection = TaskWidgetProjection.project(tasks: tasks, sortOrder: .myOrder, rowBudget: rowBudget(for: family))
        return TaskListWidgetEntry(date: .now, family: family, content: TaskWidgetEntryContent(
            status: .live, listID: listID, listTitle: listTitle, sortOrder: .myOrder, projection: projection
        ))
    }

    static func paired() -> TaskListWidgetEntry {
        var entry = truncated(.systemExtraLarge)
        entry.secondContent = overdue(.systemExtraLarge).content
        return entry
    }

    static func sized(_ family: WidgetFamily, _ textSize: WidgetTextSize) -> TaskListWidgetEntry {
        var entry = overdue(family)
        entry.textSize = textSize
        return entry
    }

    static func truncated(_ family: WidgetFamily) -> TaskListWidgetEntry {
        let tasks = (1...30).map { index in
            TaskWidgetTaskSnapshot(
                id: "\(index)",
                title: "Follow up on item number \(index) from the planning meeting",
                position: String(format: "%05d", index)
            )
        }
        let projection = TaskWidgetProjection.project(tasks: tasks, sortOrder: .myOrder, rowBudget: rowBudget(for: family))
        return TaskListWidgetEntry(date: .now, family: family, content: TaskWidgetEntryContent(
            status: .live, listID: listID, listTitle: "Long-Running Project With A Very Long Name", sortOrder: .myOrder, projection: projection
        ))
    }
}

#Preview("Signed Out — Small", as: .systemSmall) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.signedOut(.systemSmall)
}

#Preview("Signed Out — Medium", as: .systemMedium) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.signedOut(.systemMedium)
}

#Preview("Signed Out — Large", as: .systemLarge) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.signedOut(.systemLarge)
}

#Preview("Empty — Small", as: .systemSmall) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.empty(.systemSmall)
}

#Preview("Empty — Medium", as: .systemMedium) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.empty(.systemMedium)
}

#Preview("Empty — Large", as: .systemLarge) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.empty(.systemLarge)
}

#Preview("Offline Cache — Small", as: .systemSmall) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.offlineCache(.systemSmall)
}

#Preview("Offline Cache — Medium", as: .systemMedium) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.offlineCache(.systemMedium)
}

#Preview("Offline Cache — Large", as: .systemLarge) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.offlineCache(.systemLarge)
}

#Preview("Overdue — Small", as: .systemSmall) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.overdue(.systemSmall)
}

#Preview("Overdue — Medium", as: .systemMedium) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.overdue(.systemMedium)
}

#Preview("Overdue — Large", as: .systemLarge) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.overdue(.systemLarge)
}

#Preview("Subtasks — Small", as: .systemSmall) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.subtasks(.systemSmall)
}

#Preview("Subtasks — Medium", as: .systemMedium) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.subtasks(.systemMedium)
}

#Preview("Subtasks — Large", as: .systemLarge) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.subtasks(.systemLarge)
}

#Preview("Truncated — Small", as: .systemSmall) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.truncated(.systemSmall)
}

#Preview("Truncated — Medium", as: .systemMedium) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.truncated(.systemMedium)
}

#Preview("Truncated — Large", as: .systemLarge) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.truncated(.systemLarge)
}

#Preview("List Unavailable — Medium", as: .systemMedium) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.listUnavailable(.systemMedium)
}

#Preview("No Cache — Medium", as: .systemMedium) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.noCache(.systemMedium)
}

#Preview("Subtasks — Extra Large", as: .systemExtraLarge) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.subtasks(.systemExtraLarge)
}

#Preview("Truncated — Extra Large", as: .systemExtraLarge) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.truncated(.systemExtraLarge)
}

#Preview("Two Lists — Extra Large", as: .systemExtraLarge) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.paired()
}

#Preview("Extra Large Text — Medium", as: .systemMedium) {
    TaskListWidget()
} timeline: {
    WidgetPreviewFixture.sized(.systemMedium, .extraLarge)
}
#endif
