#if os(iOS)
import SwiftUI
import WidgetKit

/// The Lock Screen sizes, to read only: the next task above the clock, the
/// number of open tasks in the circle, the next tasks in the rectangle.
struct LockScreenWidgetView: View {
    let content: TaskWidgetEntryContent
    let family: WidgetFamily

    private var rows: [TaskWidgetProjectedRow] { content.projection?.rows ?? [] }

    var body: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryCircular: circular
        default: rectangular
        }
    }

    /// iOS shows one line of text here, whatever the view says.
    private var inline: some View {
        Label(rows.first.map(Self.line) ?? message, systemImage: "checklist")
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "checklist").font(.caption)
                if let count = content.openTaskCount {
                    Text("\(count)").font(.title2.weight(.semibold)).minimumScaleFactor(0.5)
                } else {
                    Image(systemName: "exclamationmark").font(.headline)
                }
            }
            .padding(4)
        }
        .accessibilityElement()
        .accessibilityLabel(circularLabel)
    }

    private var circularLabel: String {
        guard let count = content.openTaskCount else { return message }
        let tasks = count == 1 ? "1 open task" : "\(count) open tasks"
        return content.listTitle.map { "\($0), \(tasks)" } ?? tasks
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(content.listTitle ?? "TaskMenu").font(.headline).widgetAccentable()
            if rows.isEmpty {
                Text(message).lineLimit(2)
            } else {
                ForEach(rows) { Text(Self.line($0)) }
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private static func line(_ row: TaskWidgetProjectedRow) -> String {
        row.dueTreatment.text.map { "\(row.task.title) · \($0)" } ?? row.task.title
    }

    /// Instead of tasks.
    private var message: String {
        switch content.status {
        case .live, .stale: content.projection == nil ? "Open TaskMenu" : "No open tasks"
        case .signedOut: "Sign in to TaskMenu"
        case .listUnavailable, .noCache: "Open TaskMenu"
        case .accountRemoved, .viewDeleted: "Edit this widget"
        }
    }
}
#endif
