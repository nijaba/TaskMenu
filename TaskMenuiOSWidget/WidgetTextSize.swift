import AppIntents
import SwiftUI

/// "Text Size" in Edit Widget. The first choice follows the device's own
/// setting, the others leave it aside. The Mac has its own, in
/// `TaskMenuWidget/MacWidgetTextSize.swift`.
enum WidgetTextSize: String, AppEnum {
    case device
    case small
    case medium
    case large
    case extraLarge

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Text Size"
    static let caseDisplayRepresentations: [WidgetTextSize: DisplayRepresentation] = [
        .device: "Same as Device",
        .small: "Small",
        .medium: "Medium",
        .large: "Large",
        .extraLarge: "Extra Large",
    ]

    /// The setting's default, also in `TaskListWidgetConfigurationIntent`.
    static let standard = WidgetTextSize.device

    /// Nil: the device's.
    var dynamicTypeSize: DynamicTypeSize? {
        switch self {
        case .device: nil
        case .small: .small
        case .medium: .large
        case .large: .xxLarge
        case .extraLarge: .accessibility1
        }
    }

    /// Above this the small widget has no room left for a task.
    static let largest = DynamicTypeSize.accessibility1
}

extension View {
    func textSize(_ size: WidgetTextSize) -> some View {
        modifier(TextSizeModifier(size: size))
    }
}

private struct TextSizeModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var deviceSize
    let size: WidgetTextSize

    func body(content: Content) -> some View {
        content
            .modifier(TextScaleModifier())
            .dynamicTypeSize(min(size.dynamicTypeSize ?? deviceSize, WidgetTextSize.largest))
    }
}

/// Turns the text size around it into `widgetTextScale`.
private struct TextScaleModifier: ViewModifier {
    /// Of 100 and not of 1, because the system rounds it to whole pixels.
    @ScaledMetric(relativeTo: .body) private var percent = 100.0

    func body(content: Content) -> some View {
        content.environment(\.widgetTextScale, percent / 100)
    }
}
