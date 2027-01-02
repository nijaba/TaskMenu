import AppIntents
import SwiftUI

/// "Text Size" in Edit Widget on the Mac, where widgets have no text size of
/// the system's to follow. iOS has its own, in
/// `TaskMenuiOSWidget/WidgetTextSize.swift`, with the same four sizes.
enum WidgetTextSize: String, AppEnum {
    case small
    case medium
    case large
    case extraLarge

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Text Size"
    static let caseDisplayRepresentations: [WidgetTextSize: DisplayRepresentation] = [
        .small: "Small",
        .medium: "Medium",
        .large: "Large",
        .extraLarge: "Extra Large",
    ]

    /// The setting's default, also in `TaskListWidgetConfigurationIntent`.
    static let standard = WidgetTextSize.medium

    /// In proportion to Medium, as iOS has them: body text of 15, 17, 21 and
    /// 28 points.
    var scale: Double {
        switch self {
        case .small: 15.0 / 17
        case .medium: 1
        case .large: 21.0 / 17
        case .extraLarge: 28.0 / 17
        }
    }
}

extension View {
    func textSize(_ size: WidgetTextSize) -> some View {
        environment(\.widgetTextScale, size.scale)
    }
}
