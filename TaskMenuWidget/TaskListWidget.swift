import SwiftUI
import WidgetKit

/// The single tasks widget: `AppIntentConfiguration`-backed list/sort-order
/// selection (`TaskListWidgetConfigurationIntent`), a live/cache-fallback
/// provider (`TaskListWidgetProvider`), and a pure SwiftUI view
/// (`TaskListWidgetView`). See `TaskMenuWidget/README.md`.
struct TaskListWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: TaskWidgetConstants.widgetKind,
            intent: TaskListWidgetConfigurationIntent.self,
            provider: TaskListWidgetProvider()
        ) { entry in
            TaskListWidgetView(entry: entry)
        }
        .configurationDisplayName("TaskMenu")
        #if os(macOS)
        .description("View and complete a Google Tasks list from your desktop.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge] + WidgetFamily.extraLargeFamilies)
        #else
        .description("See and complete what is due today, or the tasks of any view or list.")
        .supportedFamilies(
            [.systemSmall, .systemMedium, .systemLarge] + WidgetFamily.extraLargeFamilies
                + [.accessoryInline, .accessoryCircular, .accessoryRectangular]
        )
        #endif
    }
}

extension WidgetFamily {
    /// The Extra Large sizes this system has: the wide one on iPad and Mac,
    /// and from iOS 27 and macOS 27 the tall one on iPhone and Mac.
    static var extraLargeFamilies: [WidgetFamily] {
        #if compiler(>=6.4)
        if #available(iOS 27.0, macOS 27.0, *) {
            return [.systemExtraLarge, .systemExtraLargePortrait]
        }
        #endif
        return [.systemExtraLarge]
    }

    /// The tall Extra Large, which older SDKs do not have on iOS and macOS.
    var isExtraLargePortrait: Bool {
        #if compiler(>=6.4)
        if #available(iOS 27.0, macOS 27.0, *) {
            return self == .systemExtraLargePortrait
        }
        #endif
        return false
    }
}
